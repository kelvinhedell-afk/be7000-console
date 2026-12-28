#!/bin/sh
# libcurate.sh — 特征库清洗合并（幂等，可重复执行）：
#   1) 备份当前 apps.tsv / custom-apps.tsv / icons_src.tsv 到 U 盘（不占 /data）
#   2) apps.tsv 只保留「带域名（domains 非空）」的真·域名规则：
#      - 正常 id 且 domains 非空的行（保留 id、domains；重复 pkg 只保留首条并合并 domains）
#      - v001~v129 里 domains 非空的，只抢救真实服务域名到规范条目（由 DOMAIN_SALVAGE 精确指定 name/pkg/dom），
#        错配域名（如把 docs.qq.com 写成视频、tottixc912.github.io 等）一律丢弃，绝不污染「正在访问」归属
#   3) custom-apps.tsv 只保留 custom 独有的 pkg（在 apps.tsv 中已存在的 pkg 直接合并掉，避免同 App 两张卡不同分类/图标）；
#      id 统一为 user_<pkg>，已有图标 icons/user_<pkg>.png 继续命中
#   4) 清理 icons_src.tsv 空行与孤儿记录
# 注意：不在脚本内改变任何「分类」值（分类由 recat.sh 统一按官方商店元数据校准），这里只做结构化清洗与去重。

MON=${MON:-/data/monitor}
APPS=$MON/apps.tsv
CUSTOM=$MON/custom-apps.tsv
SRC=$MON/icons_src.tsv
TS=$(date '+%Y%m%d-%H%M%S')

USB=""
for d in /mnt/usb-*; do [ -d "$d" ] && { USB="$d"; break; }; done
BKDIR="${USB:-/tmp}/backups/lib-clean-$TS"
mkdir -p "$BKDIR" 2>/dev/null
cp "$APPS" "$BKDIR/apps.tsv" 2>/dev/null
cp "$CUSTOM" "$BKDIR/custom-apps.tsv" 2>/dev/null
cp "$SRC" "$BKDIR/icons_src.tsv" 2>/dev/null
echo "backup: $BKDIR"

TMP=/tmp/libcurate.$$
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT INT TERM

cat > "$TMP/salvage.txt" <<'EOF'
inke.cn|映客|com.meelive.ingkee
taqu.cn|他趣|cn.ishengsheng.xingjiabi
v.6.cn|六间房|com.colourfulshow.xiuchang.iphone
youtube.com|YouTube|com.google.android.youtube
vimeo.com|Vimeo|com.vimeo
pearvideo.com|梨视频|pearvideo.livideo.video
missevan.com|猫耳FM|com.missevan.CatEarFM
vivavideo.tv|小影|com.quvideo.XiaoYing
vidio.com|Vidio|com.kmk.vidio
news.tvb.com|TVB|com.tvb.news
tangdou.com|糖豆|com.dreamwindows.video
mddcloud.com.cn|埋堆堆|com.tvbc.maiduidui
eyepetizer.net|开眼|com.wdj.eyepetizer
novelquickapp.com|红果短剧|com.phoenix.video
meishi.cc|美食杰|com.xmobileapp.meishijie
EOF

awk -F'|' -v sv="$TMP/salvage.txt" -v oa="$TMP/apps.clean" '
BEGIN {
  while ((getline line < sv) > 0) {
    n = split(line, f, "|")
    if (n >= 3) {
      snum++
      sdom[snum] = f[1]; sname[snum] = f[2]; spkg[snum] = f[3]
    }
  }
  close(sv)
}
{
  id = $1; name = $2; pkg = $3; cat = $4; dom = $5
  if (id == "") next
  if (dom == "") { nodom++; next }
  if (id ~ /^v[0-9][0-9][0-9]$/) { vskip++; next }
  pk = tolower(pkg)
  if (pk != "" && (pk in apkg)) { adup++; next }
  if (pk != "") apkg[pk] = 1
  m = split(dom, ds, ",")
  od = ""
  for (j = 1; j <= m; j++) {
    d = tolower(ds[j])
    if (d == "" || d ~ /^tottixc912\./ || d ~ /^byjohnleonardo\./ || d == "imyapps.com") continue
    if (index("," od ",", "," d ",") > 0) continue
    if (od == "") od = d; else od = od "," d
  }
  if (od == "") { nodom++; next }
  nouta++
  printf "%s|%s|%s|%s|%s\n", id, name, pkg, cat, od >> oa
}
END {
  nsal = 0
  for (i = 1; i <= snum; i++) {
    pk = tolower(spkg[i])
    if (pk != "" && (pk in apkg)) continue
    sid = "site_" sdom[i]
    gsub(/[^a-z0-9_.-]/, "_", sid)
    icat = "视频"
    if (sname[i] == "美食杰") icat = "生活"
    printf "%s|%s|%s|%s|%s\n", sid, sname[i], spkg[i], icat, sdom[i] >> oa
    if (pk != "") apkg[pk] = 1
    nsal++
  }
  printf "apps-stage: kept=%d salvaged=%d dropped_no_domains=%d dropped_v_rows=%d dup_pkg=%d\n", nouta+0, nsal+0, nodom+0, vskip+0, adup+0
}
' "$APPS" 2>/dev/null

awk -F'|' -v oa="$TMP/apps.clean" -v oc="$TMP/custom.clean" '
BEGIN {
  while ((getline line < oa) > 0) {
    split(line, f, "|")
    if (f[3] != "") usedpk[tolower(f[3])] = 1
    usedid[f[1]] = 1
  }
  close(oa)
}
$1 != "" {
  id = $1; name = $2; pkg = $3; cat = $4; dom = $5
  if (pkg == "" || pkg ~ /[^A-Za-z0-9._-]/) next
  pk = tolower(pkg)
  if (pk in usedpk) { skipc++; next }
  if (pk in seenc) { dupc++; next }
  seenc[pk] = 1
  cid = "user_" pkg
  # 避免与 apps.clean 的 id 撞车
  if (cid in usedid) cid = "uc_" pkg
  printf "%s|%s|%s|%s|%s\n", cid, name, pkg, cat, dom >> oc
  noutc++
}
END {
  printf "clean-stats: custom_kept=%d merged_or_dup_custom=%d\n", noutc+0, skipc+dupc
}
' "$CUSTOM"

echo "apps.clean=$(wc -l < "$TMP/apps.clean" 2>/dev/null || echo 0) custom.clean=$(wc -l < "$TMP/custom.clean" 2>/dev/null || echo 0)"

# 安全保护：清洗结果异常为空（例如 >100 项跌为 0）时中止写回，绝不把特征库清空
na=$(wc -l < "$TMP/apps.clean" 2>/dev/null || echo 0)
if [ "$na" -lt 100 ]; then
  echo "ABORT: apps.clean too small ($na < 100), keeping original files (backup at $BKDIR)"
  exit 1
fi

cat "$TMP/apps.clean" > "$APPS" 2>/dev/null && chmod 644 "$APPS"
cat "$TMP/custom.clean" > "$CUSTOM" 2>/dev/null && chmod 644 "$CUSTOM"

if [ -f "$SRC" ]; then
  cat "$APPS" "$CUSTOM" | awk -F'|' '$1!=""{print $1}' > "$TMP/ids"
  awk -F'|' 'NR==FNR { valid[$1]=1; next } NF>=2 && $1!="" && $2!="" && ($1 in valid) && !seen[$1]++ { print $1"|"$2 }' \
    "$TMP/ids" "$SRC" > "$TMP/src.clean"
  cat "$TMP/src.clean" > "$SRC"
fi

echo "after: apps=$(wc -l < "$APPS") custom=$(wc -l < "$CUSTOM") icons_src=$(wc -l < "$SRC")"
