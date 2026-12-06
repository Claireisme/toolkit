#!/bin/sh
# 工具箱同步（在网站服务器上由 systemd 定时器每 10 分钟运行）：
#   1. git pull 本仓库，把 site/ 发布到网站目录（原子替换）
#   2. 按 mirror.list 把各工具 GitHub 最新 Release 的文件镜像到 dl/<短名>/<版本>/，
#      校验 SHA256SUMS 后切换 dl/<短名>/latest，保留最近 3 个版本
# 大陆服务器只访问本站，不需要访问 GitHub。
set -eu

TOOLKIT_DIR="${TOOLKIT_DIR:-/opt/toolkit}"
WWW="${TOOLKIT_WWW:?请设置 TOOLKIT_WWW（网站文件目录）}"
REPO_DIR="$TOOLKIT_DIR/repo"
KEEP=3

log() { printf '%s %s\n' "$(date '+%F %T')" "$*"; }

# ---------- 1. 网站 ----------
# 逐项替换 site/ 下的内容，不整体替换 site 目录：宝塔等面板会在网站运行目录放置不可删除的
# .user.ini（chattr +i）。以 . 开头的文件不来自本仓库，一律不动。
publish_site() {
	git -C "$REPO_DIR" pull -q --ff-only || return 1
	mkdir -p "$WWW/site"
	rm -rf "$WWW/site.new"
	cp -R "$REPO_DIR/site" "$WWW/site.new" || return 1
	for p in "$WWW/site.new"/*; do
		[ -e "$p" ] || continue
		n="$(basename "$p")"
		rm -rf "$WWW/site/$n.old"
		if [ -e "$WWW/site/$n" ]; then mv "$WWW/site/$n" "$WWW/site/$n.old"; fi
		mv "$p" "$WWW/site/$n" || return 1
		rm -rf "$WWW/site/$n.old"
	done
	# 仓库中已删除的条目
	for p in "$WWW/site"/*; do
		[ -e "$p" ] || continue
		[ -e "$REPO_DIR/site/$(basename "$p")" ] || rm -rf "$p"
	done
	rm -rf "$WWW/site.new"
}
mkdir -p "$WWW/dl"
# 网站更新失败不影响下面的发布文件同步
SITE_OK=1
publish_site || { SITE_OK=0; log "网站更新失败"; }

# ---------- 2. 镜像各工具的 Release ----------
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

mirror() { # mirror <短名> <owner/repo>
	_name="$1" _repo="$2"
	_json="$(curl -fsSL "https://api.github.com/repos/$_repo/releases/latest")" || { log "$_name：获取最新版本失败"; return 0; }
	_tag="$(printf '%s' "$_json" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n 1)"
	case "$_tag" in "" | */* | *..*) log "$_name：版本号异常"; return 0 ;; esac
	_dest="$WWW/dl/$_name/$_tag"
	if [ ! -d "$_dest" ]; then
		_tmp="$WWW/dl/$_name/.tmp-$_tag"
		rm -rf "$_tmp" && mkdir -p "$_tmp"
		for url in $(printf '%s' "$_json" | grep -o '"browser_download_url": *"[^"]*"' | sed 's/.*"\(https[^"]*\)"$/\1/'); do
			case "$url" in "https://github.com/$_repo/releases/download/"*) ;; *) continue ;; esac
			curl -fsSL -o "$_tmp/$(basename "$url")" "$url" || { log "$_name：下载 $url 失败"; rm -rf "$_tmp"; return 0; }
		done
		if [ -f "$_tmp/SHA256SUMS" ]; then
			(cd "$_tmp" && sha256 -c SHA256SUMS >/dev/null) || { log "$_name $_tag：SHA256 校验失败，放弃"; rm -rf "$_tmp"; return 0; }
		fi
		chmod -R a+rX "$_tmp"
		mv "$_tmp" "$_dest"
		log "$_name：已镜像 $_tag"
	fi
	ln -sfn "$_tag" "$WWW/dl/$_name/latest.new" && mv -T "$WWW/dl/$_name/latest.new" "$WWW/dl/$_name/latest" 2>/dev/null ||
		{ rm -f "$WWW/dl/$_name/latest"; ln -s "$_tag" "$WWW/dl/$_name/latest"; }
	printf '%s\n' "$_tag" >"$WWW/dl/$_name/latest.txt"
	# 只保留最近 $KEEP 个版本（按修改时间）
	ls -1dt "$WWW/dl/$_name"/v* 2>/dev/null | tail -n +$((KEEP + 1)) | while read -r old; do rm -rf "$old"; done
}

grep -v '^[[:space:]]*\(#\|$\)' "$REPO_DIR/mirror.list" | while read -r name repo; do
	case "$name" in *[!a-z0-9-]* | "") log "mirror.list 中的短名无效：$name"; continue ;; esac
	mirror "$name" "$repo"
done
[ "$SITE_OK" = 1 ]
