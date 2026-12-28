#!/bin/sh
# recat.sh — 特征库分类核对：按包名拉商店官方分类（应用宝 cate_name_new + tags / Google Play 分类），
# 并对头部已知品牌用人工核定表兜底；lib_overrides.tsv 里的人工指定分类永不覆盖。
# 用法: recat.sh [all|custom] [max_fetch]   max_fetch 本次最多在线查询多少个包（默认 200，防止单次跑太久）
# 日志: /data/monitor/recat.log （保留最近 300 行）

MON=/data/monitor
APPS=$MON/apps.tsv
CUSTOM=$MON/custom-apps.tsv
OVR=$MON/lib_overrides.tsv
LOG=$MON/recat.log
LUA=$MON/libmeta.lua
touch "$CUSTOM" "$OVR" "$LOG" 2>/dev/null

SCOPE=${1:-all}
case "$SCOPE" in all|custom) ;; *) SCOPE=all ;; esac
MAXF=${2:-200}
case "$MAXF" in ''|*[!0-9]*) MAXF=200 ;; esac

# 人工核定分类（常见且商店分类容易误导/促销化的品牌；键为 id 或 pkg 小写）
curated_cat() {
  case "$1" in
    # AI 助手类
    deepseek|chatgpt|claude|gemini|kimi|doubao|tongyi|yuanbao|wenxin|com.deepseek.chat|com.openai.chatgpt|com.anthropic.claude|com.larus.nova|com.moonshot.kimichat|ai.perplexity.android|com.baidu.newapp)
      printf 'AI'; return 0 ;;
    # 纯 IM 通讯
    wechat|qq|telegram|whatsapp|dingtalk|feishu|lark|wecom|momo|soul|tantan)
      printf '聊天'; return 0 ;;
    # 社区/内容平台，不是聊天软件
    weibo|zhihu|douban|tieba|xiaohongshu|xhs|toutiao|hupu|tianya|reddit|sina|sina_news|ifeng|thepaper|qqnews|netease_news|com.xingin.xhs|com.sina.weibo|com.zhihu.android|com.douban.frodo|com.ss.android.article.news)
      printf '常用网站'; return 0 ;;
    # 智能家居
    com.xiaomi.smarthome|com.huawei.smarthome)
      printf '生活'; return 0 ;;
    # 教育学习
    xuexitong|zuoyebang|xueersi|yuanfudao|zuoyebang|abctime|duolingo|com.chaoxing.mobile|com.baidu.homework|com.able.wisdomtree)
      printf '教育'; return 0 ;;
    # 阅读
    qidian|fanqie|kindle|weread|qqreader|qimao|duokan|com.tencent.weread|com.dragon.read|com.qidian.QDReader|com.amazon.kindle)
      printf '阅读'; return 0 ;;
    # 下载/网盘
    baidupan|alipan|quark|xunlei|cloud115|alist|115|xunlei_android|com.xunlei.downloadprovider|com.baidu.netdisk)
      printf '下载'; return 0 ;;
    # 团队协作/视频会议（商店常归「办公/工具」）
    slack|zoom|teams|com.slack|us.zoom.videomeetings|com.microsoft.teams)
      printf '聊天'; return 0 ;;
    # 应用商店（小米市场包名易与小米服务混淆）
    com.xiaomi.market|com.huawei.appmarket)
      printf '下载'; return 0 ;;
    # 金融工具不混进银行以外的泛工具
  esac
  return 1
}

nfix=0; nfetched=0; nskip=0

# 对单个表做分类修正（awk 合并暂存结果，最后原子替换）
# lib_overrides.tsv 格式：id \t pkg \t cat
do_file() {
  t_target="$1"
  [ -f "$t_target" ] || return 0
  t_tmp="/tmp/recat.$$.$(basename "$t_target")"
  t_chg="/tmp/recat_chg.$$"
  : > "$t_chg"
  cp "$t_target" "$t_tmp.src" 2>/dev/null
  t_out="/tmp/recat_out.$$"
  : > "$t_out"
  while IFS='|' read -r id name pkg cat domains rest; do
    [ -z "$id" ] && continue
    if [ -z "$cat" ]; then cat="工具"; fi
    ncat="$cat"
    key1=$(printf '%s' "$id" | tr 'A-Z' 'a-z')
    key2=$(printf '%s' "$pkg" | tr 'A-Z' 'a-z')
    # 1) 人工锁：lib_overrides.tsv（id 或 pkg 匹配）永不改
    ov=""
    if [ -s "$OVR" ]; then
      ov=$(awk -F'\t' -v a="$id" -v b="$pkg" '$1==a || ($2!="" && $2==b) {print $3; exit}' "$OVR" 2>/dev/null)
    fi
    if [ -n "$ov" ]; then
      ncat="$ov"
      if [ "$ncat" != "$cat" ]; then printf '%s\t%s\t%s\t%s (manual)\n' "$id" "$name" "$cat" "$ncat" >> "$t_chg"; fi
      printf '%s|%s|%s|%s|%s\n' "$id" "$name" "$pkg" "$ncat" "$domains" >> "$t_out"
      continue
    fi
    # 2) 人工核定品牌表
    cc=""
    [ -n "$pkg" ] && cc=$(curated_cat "$key2")
    [ -z "$cc" ] && cc=$(curated_cat "$key1")
    if [ -n "$cc" ]; then
      ncat="$cc"
    elif [ -n "$pkg" ] && [ "$nfetched" -lt "$MAXF" ]; then
      case "$pkg" in
        *[!A-Za-z0-9._-]*)
          # 非合法包名，不查商店
          ;;
        *)
          nfetched=$((nfetched + 1))
          m=$("$MON/appmeta.sh" "$pkg" 2>/dev/null)
          if [ -n "$m" ]; then
            mc=$(printf '%s' "$m" | cut -f4)
            case "$mc" in
              游戏|视频|音乐|聊天|金融|购物|下载|招聘|生活|教育|阅读|工具|常用网站|AI) ncat="$mc" ;;
            esac
            # 名字带营销横线/冒号副标题或超长时，统一精简为商店官方短名
            mn=$(printf '%s' "$m" | cut -f2)
            case "$name" in
              *-*|*—*|*：*|*:*)
                if [ -n "$mn" ] && [ ${#mn} -le 36 ]; then name="$mn"; fi
                ;;
              *)
                if [ -n "$mn" ] && [ ${#name} -gt 30 ]; then name="$mn"; fi
                ;;
            esac
          else
            # 商店查不到（如小程序 wx* 标识或非标准包名）：按名字本身做保守分类
            mc=$(lua "$LUA" mapcat '' '' '' "$name" "$pkg" 2>/dev/null)
            case "$mc" in
              游戏|视频|音乐|聊天|金融|购物|下载|招聘|生活|教育|阅读|工具|常用网站|AI) ncat="$mc" ;;
            esac
          fi
          ;;
      esac
    fi
    if [ "$ncat" != "$cat" ]; then
      printf '%s\t%s\t%s\t%s\n' "$id" "$name" "$cat" "$ncat" >> "$t_chg"
      nfix=$((nfix + 1))
    fi
    printf '%s|%s|%s|%s|%s\n' "$id" "$name" "$pkg" "$ncat" "$domains" >> "$t_out"
  done < "$t_tmp.src"
  cat "$t_out" > "$t_target.tmp.$$" 2>/dev/null && mv -f "$t_target.tmp.$$" "$t_target"
  chmod 644 "$t_target" 2>/dev/null
  cat "$t_chg" >> "$LOG"
  rm -f "$t_tmp.src" "$t_out" "$t_chg"
}

TS=$(date '+%Y-%m-%d %H:%M:%S')
echo "=== $TS recat start scope=$SCOPE maxfetch=$MAXF ===" >> "$LOG"
do_file "$CUSTOM"
if [ "$SCOPE" = "all" ]; then do_file "$APPS"; fi
# 日志截断到最近 300 行
if [ "$(wc -l < "$LOG" 2>/dev/null || echo 0)" -gt 320 ]; then
  tail -n 300 "$LOG" > "$LOG.tmp.$$" && cat "$LOG.tmp.$$" > "$LOG" && rm -f "$LOG.tmp.$$"
fi
echo "$TS done: fetched=$nfetched fixed=$nfix" >> "$LOG"
printf 'fetched=%s fixed=%s\n' "$nfetched" "$nfix"
