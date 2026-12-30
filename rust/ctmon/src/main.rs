//! ctmon — 逐设备流量计量（conntrack 字节计数）的 Rust 版，逐字段对齐 device/root/ctmon.sh。
//!
//! 为什么存在：shell 版每 3 秒 fork 一个 awk 遍历 /proc/net/nf_conntrack，实测 21.6 小时里
//! 子进程累计消耗 ~3584 秒 CPU（平均 ~4.6% 单核）。本程序常驻循环，同逻辑在进程内完成。
//!
//! 输出格式（与 shell 版一致，供 acct.sh / rate.sh / clients / flow / live 消费）：
//!   /tmp/ctmon/tot.tsv   ip<TAB>up<TAB>down        累计字节
//!   /tmp/ctmon/prev.tsv  key<TAB>up<TAB>down       上一轮每条连接的字节
//!   /tmp/ctmon/mac2ip.tsv  MAC大写<space>IPv4
//!   /tmp/ctmon/v6mac.tsv   ipv6<space>mac
//!   /data/monitor/acct/ct_tot.tsv  每 20 轮检查点
//!
//! 单实例：以 O_EXCL 原子创建 /tmp/ctmon/ctmon.pid；已存在时看 /proc/<pid> 是否还活着，
//! 活着就退出，死了就删掉重试（旧写法「先读后写」不是原子的，开机时两个实例会同时通过检查）。

use std::collections::HashMap;
use std::fs;
use std::process::Command;
use std::thread;
use std::time::Duration;

const ACC: &str = "/data/monitor/acct";
const T: &str = "/tmp/ctmon";

struct PidGuard(String);
impl Drop for PidGuard {
    fn drop(&mut self) {
        // 只在 pid 文件仍指向自己时才删，避免误删后来者的锁
        if let Ok(s) = fs::read_to_string(&self.0) {
            if s.trim().parse::<u32>().ok() == Some(std::process::id()) {
                let _ = fs::remove_file(&self.0);
            }
        }
    }
}

fn nonempty(p: &str) -> bool {
    fs::metadata(p).map(|m| m.len() > 0).unwrap_or(false)
}

/// 环境变量覆盖：默认值即生产路径；仅供离线对拍测试用（CTMON_DIR / CTMON_ACC / CTMON_CT / CTMON_NOREFRESH）。
fn env_or(name: &str, def: &str) -> String {
    std::env::var(name)
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| def.to_string())
}

fn pad4(s: &str) -> String {
    if s.len() >= 4 {
        return s.to_string();
    }
    let mut out = String::with_capacity(4);
    for _ in s.len()..4 {
        out.push('0');
    }
    out.push_str(s);
    out
}

/// 与 shell 版 awk norm6 一致：去 %zone、转小写、补全 8 组 4 位十六进制。
fn norm6(a: &str) -> String {
    let mut a = a.split('%').next().unwrap_or("").to_ascii_lowercase();
    if a.is_empty() {
        return a;
    }
    let mut g: Vec<String> = Vec::new();
    if let Some(pos) = a.find("::") {
        let head = &a[..pos];
        let tail = &a[pos + 2..];
        let hc = if head.is_empty() { 0 } else { head.split(':').count() };
        let tc = if tail.is_empty() { 0 } else { tail.split(':').count() };
        if hc > 0 {
            for p in head.split(':') {
                g.push(pad4(p));
            }
        }
        let zeros = 8usize.saturating_sub(hc + tc);
        for _ in 0..zeros {
            g.push("0000".to_string());
        }
        if tc > 0 {
            for p in tail.split(':') {
                g.push(pad4(p));
            }
        }
    } else {
        for p in a.split(':') {
            g.push(pad4(p));
        }
    }
    a = g.join(":");
    a
}

fn is_client_v4(src: &str) -> bool {
    if let Some(rest) = src.strip_prefix("192.168.31.") {
        !rest.is_empty() && rest.bytes().all(|b| b.is_ascii_digit())
    } else {
        false
    }
}

/// 等价 awk local4()：私网 / 回环 / 链路本地 / 组播保留地址。
fn local4(d: &str) -> bool {
    if d.starts_with("10.")
        || d.starts_with("192.168.")
        || d.starts_with("127.")
        || d.starts_with("0.")
        || d.starts_with("169.254.")
    {
        return true;
    }
    let mut it = d.split('.');
    let first = match it.next() {
        Some(v) => v,
        None => return false,
    };
    let first_n: u16 = match first.parse() {
        Ok(v) => v,
        Err(_) => return false,
    };
    if first_n == 172 {
        if let Some(second) = it.next() {
            if let Ok(s) = second.parse::<u16>() {
                if (16..=31).contains(&s) {
                    return true;
                }
            }
        }
    }
    (224..=255).contains(&first_n)
}

/// 等价 awk 正则 /^[23][0-9a-f]/（输入为 ip 命令输出的小写地址）。
fn is_gua_prefix(a: &str) -> bool {
    let b = a.as_bytes();
    if b.len() < 2 {
        return false;
    }
    let ok1 = b[0] == b'2' || b[0] == b'3';
    let ok2 = b[1].is_ascii_digit() || (b'a'..=b'f').contains(&b[1]);
    ok1 && ok2
}

fn write_renamed(path: &str, content: &str) {
    let tmp = format!("{}.tmp", path);
    if fs::write(&tmp, content).is_ok() {
        let _ = fs::rename(&tmp, path);
    }
}

fn refresh_maps(m2if: &str, v6f: &str) {
    // mac2ip：/proc/net/arp 优先，再 /tmp/dhcp.leases；按 MAC 去重取先出现者（awk !seen[$1]++）
    let mut order: Vec<(String, String)> = Vec::new();
    let mut seen: HashMap<String, ()> = HashMap::new();
    if let Ok(s) = fs::read_to_string("/proc/net/arp") {
        for line in s.lines().skip(1) {
            let f: Vec<&str> = line.split_whitespace().collect();
            if f.len() >= 6 && f[2] == "0x2" && f[3] != "00:00:00:00:00:00" {
                let mac = f[3].to_ascii_uppercase();
                if !seen.contains_key(&mac) {
                    seen.insert(mac.clone(), ());
                    order.push((mac, f[0].to_string()));
                }
            }
        }
    }
    if let Ok(s) = fs::read_to_string("/tmp/dhcp.leases") {
        for line in s.lines() {
            let f: Vec<&str> = line.split_whitespace().collect();
            if f.len() >= 4 {
                let mac = f[1].to_ascii_uppercase();
                if !seen.contains_key(&mac) {
                    seen.insert(mac.clone(), ());
                    order.push((mac, f[2].to_string()));
                }
            }
        }
    }
    let mut out = String::new();
    for (m, ip) in &order {
        out.push_str(m);
        out.push(' ');
        out.push_str(ip);
        out.push('\n');
    }
    write_renamed(m2if, &out);

    // v6mac：ip -6 neigh show dev br-lan → 地址 + lladdr 后的 MAC（只收 GUA 2xxx/3xxx）
    let mut vout = String::new();
    if let Ok(o) = Command::new("ip")
        .args(["-6", "neigh", "show", "dev", "br-lan"])
        .output()
    {
        let s = String::from_utf8_lossy(&o.stdout);
        for line in s.lines() {
            let f: Vec<&str> = line.split_whitespace().collect();
            if f.is_empty() {
                continue;
            }
            let a = f[0];
            let mut mac = "";
            let mut i = 1;
            while i + 1 < f.len() {
                if f[i] == "lladdr" {
                    mac = f[i + 1];
                    break;
                }
                i += 1;
            }
            if mac.is_empty() || !is_gua_prefix(a) {
                continue;
            }
            vout.push_str(a);
            vout.push(' ');
            vout.push_str(mac);
            vout.push('\n');
        }
    }
    write_renamed(v6f, &vout);
}

fn read_tuples(path: &str) -> HashMap<String, (u64, u64)> {
    let mut m: HashMap<String, (u64, u64)> = HashMap::new();
    if let Ok(s) = fs::read_to_string(path) {
        for line in s.lines() {
            let a: Vec<&str> = line.split('\t').collect();
            if a.len() >= 3 && !a[0].is_empty() {
                let up = a[1].parse::<u64>().unwrap_or(0);
                let dn = a[2].parse::<u64>().unwrap_or(0);
                m.insert(a[0].to_string(), (up, dn));
            }
        }
    }
    m
}

fn step(totf: &str, prevf: &str, m2if: &str, v6f: &str, ctfile: &str, tdir: &str, base: bool) {
    let mut totals = read_tuples(totf);
    let prev = read_tuples(prevf);

    let mut m2i: HashMap<String, String> = HashMap::new();
    if let Ok(s) = fs::read_to_string(m2if) {
        for line in s.lines() {
            let a: Vec<&str> = line.split_whitespace().collect();
            if a.len() >= 2 && !a[1].is_empty() {
                m2i.insert(a[0].to_string(), a[1].to_string());
            }
        }
    }
    let mut v6m: HashMap<String, String> = HashMap::new();
    if let Ok(s) = fs::read_to_string(v6f) {
        for line in s.lines() {
            let a: Vec<&str> = line.split_whitespace().collect();
            if a.len() >= 2 && !a[1].is_empty() {
                v6m.insert(norm6(a[0]), a[1].to_string());
            }
        }
    }

    let ct = fs::read_to_string(ctfile).unwrap_or_default();
    let mut prev_out = String::new();

    for line in ct.lines() {
        let a: Vec<&str> = line.split_whitespace().collect();
        if a.len() < 4 {
            continue;
        }
        let mut key = format!("{}|{}|", a[0], a[2]);
        let mut src = "";
        let mut dst = "";
        let mut up: u64 = 0;
        let mut dn: u64 = 0;
        let mut b = 0;
        let mut sn = 0;
        let mut dnn = 0;
        for t in &a {
            if t.starts_with("src=")
                || t.starts_with("dst=")
                || t.starts_with("sport=")
                || t.starts_with("dport=")
                || t.starts_with("id=")
            {
                key.push_str(t);
                key.push('|');
                if let Some(v) = t.strip_prefix("src=") {
                    sn += 1;
                    if sn == 1 {
                        src = v;
                    }
                } else if let Some(v) = t.strip_prefix("dst=") {
                    dnn += 1;
                    if dnn == 1 {
                        dst = v;
                    }
                }
            } else if let Some(v) = t.strip_prefix("bytes=") {
                b += 1;
                if b == 1 {
                    up = v.parse().unwrap_or(0);
                } else if b == 2 {
                    dn = v.parse().unwrap_or(0);
                }
            }
        }

        let ip: Option<String> = if a[0] == "ipv4" {
            if is_client_v4(src) && src != "192.168.31.1" && !local4(dst) {
                Some(src.to_string())
            } else {
                None
            }
        } else if a[0] == "ipv6" {
            if is_gua_prefix(src) {
                let ns = norm6(src);
                if let Some(mac) = v6m.get(&ns) {
                    let mac = mac.to_ascii_uppercase();
                    if let Some(ip4) = m2i.get(&mac) {
                        let nd = norm6(dst);
                        let p1: String = ns.chars().take(19).collect();
                        let p2: String = nd.chars().take(19).collect();
                        if p1 != p2 {
                            Some(ip4.clone())
                        } else {
                            None
                        }
                    } else {
                        None
                    }
                } else {
                    None
                }
            } else {
                None
            }
        } else {
            None
        };
        let ip = match ip {
            Some(v) => v,
            None => continue,
        };
        prev_out.push_str(&key);
        prev_out.push('\t');
        prev_out.push_str(&up.to_string());
        prev_out.push('\t');
        prev_out.push_str(&dn.to_string());
        prev_out.push('\n');
        if base {
            continue;
        }
        let pu = prev.get(&key).map(|x| x.0).unwrap_or(up);
        let pd = prev.get(&key).map(|x| x.1).unwrap_or(dn);
        let du = if up >= pu { up - pu } else { up };
        let dd = if dn >= pd { dn - pd } else { dn };
        if du > 0 || dd > 0 {
            let e = totals.entry(ip).or_insert((0, 0));
            e.0 = e.0.wrapping_add(du);
            e.1 = e.1.wrapping_add(dd);
        }
    }

    let pid = std::process::id();
    let prev_new = format!("{}/prev.new.{}", tdir, pid);
    let tot_new = format!("{}/tot.new.{}", tdir, pid);
    if fs::write(&prev_new, &prev_out).is_ok() && !prev_out.is_empty() {
        let _ = fs::rename(&prev_new, prevf);
    } else {
        let _ = fs::remove_file(&prev_new);
    }

    // awk 的 for (k in tU) 是哈希序；这里按 IP 排序输出（消费者只做求和，顺序无关）
    let mut keys: Vec<&String> = totals.keys().collect();
    keys.sort();
    let mut tout = String::new();
    for k in keys {
        let (u, d) = totals[k];
        tout.push_str(k);
        tout.push('\t');
        tout.push_str(&u.to_string());
        tout.push('\t');
        tout.push_str(&d.to_string());
        tout.push('\n');
    }
    if fs::write(&tot_new, &tout).is_ok() && !tout.is_empty() {
        let _ = fs::rename(&tot_new, totf);
    } else {
        let _ = fs::remove_file(&tot_new);
    }
}

fn main() {
    let tdir = env_or("CTMON_DIR", T);
    let acc = env_or("CTMON_ACC", ACC);
    let ctfile = env_or("CTMON_CT", "/proc/net/nf_conntrack");
    let norefresh = std::env::var("CTMON_NOREFRESH").is_ok();
    let once = std::env::var("CTMON_ONCE").is_ok();
    let _ = fs::create_dir_all(&tdir);
    let _ = fs::create_dir_all(&acc);
    let pidf = format!("{}/ctmon.pid", tdir);
    // 原子单实例：O_EXCL 创建锁文件。已存在则确认持有者是否还活着（死了就删掉重试）。
    let mut acquired = false;
    for _ in 0..5 {
        match fs::OpenOptions::new().write(true).create_new(true).open(&pidf) {
            Ok(mut f) => {
                use std::io::Write;
                let _ = write!(f, "{}\n", std::process::id());
                acquired = true;
                break;
            }
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {
                let alive = fs::read_to_string(&pidf)
                    .ok()
                    .and_then(|s| s.trim().parse::<u32>().ok())
                    .map(|p| p > 0 && std::path::Path::new(&format!("/proc/{}", p)).exists())
                    .unwrap_or(false);
                if alive {
                    return;
                }
                let _ = fs::remove_file(&pidf);
            }
            Err(_) => break,
        }
    }
    if !acquired {
        return;
    }
    let _guard = PidGuard(pidf);

    let totf = format!("{}/tot.tsv", tdir);
    let prevf = format!("{}/prev.tsv", tdir);
    let m2if = format!("{}/mac2ip.tsv", tdir);
    let v6f = format!("{}/v6mac.tsv", tdir);
    let check = format!("{}/ct_tot.tsv", acc);

    if !nonempty(&totf) && nonempty(&check) {
        let _ = fs::copy(&check, &totf);
    }
    if !nonempty(&totf) {
        let _ = fs::write(&totf, "");
    }
    let mut base = !nonempty(&prevf);
    let mut n: u64 = 0;
    loop {
        n += 1;
        if n % 5 == 1 || !nonempty(&m2if) || !nonempty(&v6f) {
            if !norefresh {
                refresh_maps(&m2if, &v6f);
            }
        }
        step(&totf, &prevf, &m2if, &v6f, &ctfile, &tdir, base);
        base = false;
        if once {
            break;
        }
        if n % 20 == 0 {
            let tmp = format!("{}.tmp", check);
            if fs::copy(&totf, &tmp).is_ok() {
                let _ = fs::rename(&tmp, &check);
            }
        }
        thread::sleep(Duration::from_secs(2));
    }
}
