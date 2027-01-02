#!/bin/sh
# ============================================================================
#  构建前端并同步到 device/v2
#
#  用法：  sh tools/build.sh
#  产物：  webui/dist/  →  device/v2/
#
#  需要 Node 18+ 与 pnpm。若只是部署，不需要跑这个 —— 仓库里已带预构建产物。
# ============================================================================
set -eu

BASE=$(cd "$(dirname "$0")/.." && pwd)
cd "$BASE/webui"

if ! command -v pnpm >/dev/null 2>&1; then
	if command -v corepack >/dev/null 2>&1; then
		corepack pnpm install --frozen-lockfile
		PNPM="corepack pnpm"
	else
		echo "[错误] 没找到 pnpm。装一个：npm i -g pnpm" >&2
		exit 1
	fi
else
	PNPM=pnpm
	[ -d node_modules ] || $PNPM install --frozen-lockfile
fi

echo "构建中 ..."
$PNPM build

echo "同步到 device/v2 ..."
rm -rf "$BASE/device/v2"
mkdir -p "$BASE/device/v2"
cp -r dist/. "$BASE/device/v2/"

echo "同步到 fnos/app/docker/html ..."
rm -rf "$BASE/fnos/app/docker/html"
mkdir -p "$BASE/fnos/app/docker/html"
cp -r dist/. "$BASE/fnos/app/docker/html/"
rm -f "$BASE/fnos/app/docker/html/config.js"

echo ""
echo "完成。产物："
ls -l "$BASE/device/v2" "$BASE/device/v2/assets" 2>/dev/null
echo ""
echo "部署到路由器：把 device/v2/ 拷到 /data/monitor/v2/，然后"
echo "  docker exec simple-docker sh -c 'S=/app/SimpleDocker/static; rm -rf \$S/assets \$S/v2; mkdir -p \$S/v2'"
echo "  docker cp /data/monitor/v2/. simple-docker:/app/SimpleDocker/static/v2/"
echo "  docker exec simple-docker sh -c 'S=/app/SimpleDocker/static; cp -r \$S/v2/assets \$S/assets; cp \$S/v2/index.html \$S/index.html'"
