use std::collections::BTreeMap;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};

fn root_path(path: &str) -> PathBuf {
    match env::var_os("BE7000_ROOT") {
        Some(root) => PathBuf::from(root).join(path.trim_start_matches('/')),
        None => PathBuf::from(path),
    }
}

fn read(path: &str) -> String {
    fs::read_to_string(root_path(path)).unwrap_or_default()
}

fn read_at(path: &Path) -> String {
    fs::read_to_string(path).unwrap_or_default()
}

fn number(value: &str) -> u64 {
    value.trim().parse().unwrap_or(0)
}

fn json_string(value: &str) -> String {
    let mut out = String::with_capacity(value.len() + 2);
    out.push('"');
    for ch in value.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if c <= '\u{1f}' => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

#[derive(Default)]
struct Cpu {
    total: u64,
    idle: u64,
}

fn parse_cpu(line: &str) -> Cpu {
    let mut fields = line.split_whitespace();
    let _name = fields.next();
    let values: Vec<u64> = fields.take(8).map(number).collect();
    Cpu {
        total: values.iter().sum(),
        idle: values.get(3).copied().unwrap_or(0),
    }
}

fn metrics_json() -> String {
    let mut aggregate = Cpu::default();
    let mut cores = Vec::new();
    for line in read("/proc/stat").lines() {
        let name = line.split_whitespace().next().unwrap_or("");
        if name == "cpu" {
            aggregate = parse_cpu(line);
        } else if name
            .strip_prefix("cpu")
            .map(|suffix| !suffix.is_empty() && suffix.chars().all(|c| c.is_ascii_digit()))
            .unwrap_or(false)
        {
            let core = parse_cpu(line);
            cores.push(format!("{{\"total\":{},\"idle\":{}}}", core.total, core.idle));
        }
    }

    let mut mem = BTreeMap::new();
    for line in read("/proc/meminfo").lines() {
        let mut parts = line.split_whitespace();
        if let (Some(key), Some(value)) = (parts.next(), parts.next()) {
            mem.insert(key.trim_end_matches(':').to_owned(), number(value));
        }
    }

    let load_text = read("/proc/loadavg");
    let load: Vec<&str> = load_text.split_whitespace().collect();
    // /proc/loadavg 固定两位小数；与 shell 版 awk 原样输出保持字节一致（"2.70" 不能变 "2.7"）
    let load_value = |index: usize| -> String {
        load.get(index)
            .and_then(|v| v.parse::<f64>().ok())
            .map(|v| format!("{:.2}", v))
            .unwrap_or_else(|| "0.00".to_owned())
    };
    let (running, processes) = load
        .get(3)
        .and_then(|v| v.split_once('/'))
        .unwrap_or(("0", "0"));
    let uptime = read("/proc/uptime")
        .split_whitespace()
        .next()
        .and_then(|v| v.parse::<f64>().ok())
        .map(|v| v as u64)
        .unwrap_or(0);

    let mut disk_read = 0;
    let mut disk_write = 0;
    for line in read("/proc/diskstats").lines() {
        let fields: Vec<&str> = line.split_whitespace().collect();
        if fields.get(2) == Some(&"sda") {
            disk_read = fields.get(5).map(|v| number(v)).unwrap_or(0);
            disk_write = fields.get(9).map(|v| number(v)).unwrap_or(0);
        }
    }

    let mut network = Vec::new();
    for line in read("/proc/net/dev").lines().skip(2) {
        let Some((name, counters)) = line.split_once(':') else {
            continue;
        };
        let name = name.trim();
        if !matches!(name, "eth0" | "eth1" | "eth2" | "eth3") {
            continue;
        }
        let fields: Vec<&str> = counters.split_whitespace().collect();
        if fields.len() >= 9 {
            network.push(format!(
                ",{}:{{\"rx\":{},\"tx\":{}}}",
                json_string(name),
                number(fields[0]),
                number(fields[8])
            ));
        }
    }

    let mut temperatures = Vec::new();
    let mut max_temperature = 0;
    if let Ok(entries) = fs::read_dir(root_path("/sys/class/thermal")) {
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            if !name.starts_with("thermal_zone") {
                continue;
            }
            let zone: String = name
                .chars()
                .filter(|c| c.is_ascii_digit())
                .collect();
            let zone = number(&zone);
            let raw = read_at(&entry.path().join("temp"));
            let mut temperature = number(&raw);
            if temperature > 1000 {
                temperature /= 1000;
            }
            max_temperature = max_temperature.max(temperature);
            temperatures.push((name, zone, temperature));
        }
    }
    // 与 shell 版 glob（/sys/class/thermal/thermal_zone*/temp）的字典序一致：
    // thermal_zone0,1,10,11,12,2,...，而不是按 zone 数值排序
    temperatures.sort_by(|a, b| a.0.cmp(&b.0));
    let temperatures_json = temperatures
        .iter()
        .map(|(_, zone, temp)| format!("{{\"zone\":{},\"t\":{}}}", zone, temp))
        .collect::<Vec<_>>()
        .join(",");

    let mut containers = BTreeMap::new();
    if let Ok(entries) = fs::read_dir(root_path("/sys/fs/cgroup/docker")) {
        for entry in entries.flatten() {
            let Ok(kind) = entry.file_type() else {
                continue;
            };
            if !kind.is_dir() {
                continue;
            }
            let name = entry.file_name().to_string_lossy().into_owned();
            let short: String = name.chars().take(12).collect();
            let cpu_path = entry.path().join("cpuacct.usage");
            let mem_path = entry.path().join("memory.usage_in_bytes");
            if cpu_path.exists() || mem_path.exists() {
                containers.insert(
                    short,
                    (number(&read_at(&cpu_path)), number(&read_at(&mem_path))),
                );
            }
        }
    }
    let containers_json = containers
        .iter()
        .map(|(name, (cpu, mem))| {
            format!(
                "{}:{{\"cpu\":{},\"mem\":{}}}",
                json_string(name),
                cpu,
                mem
            )
        })
        .collect::<Vec<_>>()
        .join(",");

    format!(
        "{{\"cpu\":{{\"total\":{},\"idle\":{}}},\
         \"mem\":{{\"total\":{},\"available\":{},\"free\":{},\"buffers\":{},\"cached\":{},\"swap_total\":{},\"swap_free\":{}}},\
         \"load\":{{\"l1\":{},\"l5\":{},\"l15\":{},\"run\":{},\"procs\":{}}},\
         \"uptime\":{},\"disk\":{{\"r\":{},\"w\":{}}},\"temp\":{}{},\
         \"cores\":[{}],\"temps\":[{}],\"ctr\":{{{}}}}}",
        aggregate.total,
        aggregate.idle,
        mem.get("MemTotal").copied().unwrap_or(0),
        mem.get("MemAvailable").copied().unwrap_or(0),
        mem.get("MemFree").copied().unwrap_or(0),
        mem.get("Buffers").copied().unwrap_or(0),
        mem.get("Cached").copied().unwrap_or(0),
        mem.get("SwapTotal").copied().unwrap_or(0),
        mem.get("SwapFree").copied().unwrap_or(0),
        load_value(0),
        load_value(1),
        load_value(2),
        number(running),
        number(processes),
        uptime,
        disk_read,
        disk_write,
        max_temperature,
        network.join(""),
        cores.join(","),
        temperatures_json,
        containers_json,
    )
}

fn main() {
    println!("{}", metrics_json());
}
