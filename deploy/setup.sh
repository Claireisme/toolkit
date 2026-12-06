#!/bin/sh
# 部署工具箱网站（一次性，root 运行）：
#   sh setup.sh --domain tools.example.com
# 两种方式，自动选择：
#   - 本机已安装 frp-auth：复用其 Caddy，站点配置放进 <frp-auth>/caddy/sites/，网站文件放进 <frp-auth>/caddy/srv/toolkit/
#   - 未安装 frp-auth：用系统软件源安装 Caddy（systemd 服务），站点配置放进 /etc/caddy/sites/，网站文件放进 /var/www/toolkit/
# 已有自己的网站服务器（如宝塔面板的 nginx）时用 --www <目录>：只同步文件到该目录，并打印 nginx 配置，不装 Caddy：
#   sh setup.sh --domain tools.example.com --www /www/wwwroot/tools.example.com
# 之后由 systemd 定时器每 10 分钟同步一次（网站内容 + 各工具 Release 镜像）。
set -eu

DOMAIN="" WWW_DIR="" FRPAUTH_DIR="/opt/frp-auth" TOOLKIT_DIR="/opt/toolkit"
REPO_URL="https://github.com/Claireisme/toolkit.git"
while [ $# -gt 0 ]; do
	case "$1" in
	--domain) DOMAIN="$2"; shift ;;
	--frpauth-dir) FRPAUTH_DIR="$2"; shift ;;
	--www) WWW_DIR="$2"; shift ;;
	--repo) REPO_URL="$2"; shift ;;
	*) echo "未知参数：$1" >&2; exit 1 ;;
	esac
	shift
done
say() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m错误：\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "请用 root 运行"
[ -n "$DOMAIN" ] || die "用法：sh setup.sh --domain tools.example.com"
echo "$DOMAIN" | grep -Eq '^[a-z0-9.-]+\.[a-z]{2,}$' || die "域名格式不对：$DOMAIN"
if [ -n "$WWW_DIR" ]; then
	case "$WWW_DIR" in /*) ;; *) die "--www 需要绝对路径" ;; esac
	MODE=external
elif [ -f "$FRPAUTH_DIR/.env" ]; then MODE=frpauth
else MODE=standalone; fi
need_pkgs=""
command -v git >/dev/null 2>&1 || need_pkgs="$need_pkgs git"
command -v curl >/dev/null 2>&1 || need_pkgs="$need_pkgs curl"
[ "$MODE" != standalone ] || command -v caddy >/dev/null 2>&1 || need_pkgs="$need_pkgs caddy"
if [ -n "$need_pkgs" ]; then
	command -v apt-get >/dev/null 2>&1 || die "请先手工安装：$need_pkgs（目前只支持 Debian / Ubuntu 自动安装）"
	if [ "$MODE" = standalone ] && ! command -v caddy >/dev/null 2>&1; then
		# 80/443 被占用时 Caddy 无法申请证书
		busy="$(ss -Hltn 2>/dev/null | awk '{print $4}' | grep -E ':(80|443)$' || true)"
		[ -z "$busy" ] || die "80/443 端口已被占用（$(echo $busy)）。已有网站服务器（如宝塔面板）时，加 --www <网站目录> 只同步文件，由现有服务器提供网站"
	fi
	say "安装：$need_pkgs"
	apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $need_pkgs >/dev/null
fi

# 1. 代码
if [ -d "$TOOLKIT_DIR/repo/.git" ]; then
	git -C "$TOOLKIT_DIR/repo" pull -q --ff-only
else
	mkdir -p "$TOOLKIT_DIR"
	git clone -q "$REPO_URL" "$TOOLKIT_DIR/repo"
fi
say "代码：$TOOLKIT_DIR/repo"

# 2. 网站服务器
if [ "$MODE" = external ]; then
	say "使用现有网站服务器，文件同步到 $WWW_DIR"
	mkdir -p "$WWW_DIR"
	WWW_HOST="$WWW_DIR"
elif [ "$MODE" = frpauth ]; then
	# 接入 frp-auth 的 Caddy：Caddyfile 导入 sites 目录，容器挂载 sites 与 srv（新版 frp-auth 已自带，旧版补上）
	say "检测到 frp-auth（$FRPAUTH_DIR），复用其 Caddy"
	cd "$FRPAUTH_DIR"
	mkdir -p caddy/sites caddy/srv/toolkit
	if ! grep -q '^import /etc/caddy/sites/\*\.caddy' Caddyfile; then
		printf '\n# 同一台服务器上的其他站点（每个站点一个 .caddy 文件）\nimport /etc/caddy/sites/*.caddy\n' >>Caddyfile
		say "Caddyfile 已加入 import /etc/caddy/sites/*.caddy"
	fi
	if ! grep -q 'caddy/sites' docker-compose.yml; then
		if [ -f docker-compose.override.yml ]; then
			grep -q 'caddy/sites' docker-compose.override.yml ||
				die "已有 docker-compose.override.yml：请手工在 caddy 服务下加入卷 ./caddy/sites:/etc/caddy/sites:ro 与 ./caddy/srv:/srv:ro 后重试"
		else
			cat >docker-compose.override.yml <<'EOF'
# 由工具箱 setup.sh 生成：让 frp-auth 套装的 Caddy 同时服务其他站点
services:
  caddy:
    volumes:
      - ./caddy/sites:/etc/caddy/sites:ro
      - ./caddy/srv:/srv:ro
EOF
			say "已生成 docker-compose.override.yml（挂载 caddy/sites 与 caddy/srv）"
		fi
	fi
	SITES_DIR="$FRPAUTH_DIR/caddy/sites" WWW_HOST="$FRPAUTH_DIR/caddy/srv/toolkit" WWW_CADDY=/srv/toolkit
else
	say "未检测到 frp-auth，使用独立的 Caddy（systemd 服务 caddy）"
	mkdir -p /etc/caddy/sites /var/www/toolkit
	CF=/etc/caddy/Caddyfile
	# 软件包自带的示例 Caddyfile（:80 演示页）直接替换；已有自定义配置则只追加 import
	if [ ! -f "$CF" ] || grep -q '/usr/share/caddy' "$CF"; then
		[ ! -f "$CF" ] || cp "$CF" "$CF.orig"
		printf '# 每个站点一个 .caddy 文件放进 /etc/caddy/sites/\nimport /etc/caddy/sites/*.caddy\n' >"$CF"
	elif ! grep -q '^import /etc/caddy/sites/\*\.caddy' "$CF"; then
		printf '\n# 每个站点一个 .caddy 文件放进 /etc/caddy/sites/\nimport /etc/caddy/sites/*.caddy\n' >>"$CF"
	fi
	SITES_DIR=/etc/caddy/sites WWW_HOST=/var/www/toolkit WWW_CADDY=/var/www/toolkit
fi
[ "$MODE" = external ] ||
	sed -e "s|__DOMAIN__|$DOMAIN|g" -e "s|__WWW__|$WWW_CADDY|g" "$TOOLKIT_DIR/repo/deploy/toolkit.caddy.tmpl" >"$SITES_DIR/toolkit.caddy"

# 3. 定时同步
cat >/etc/default/toolkit <<EOF
TOOLKIT_DIR=$TOOLKIT_DIR
TOOLKIT_WWW=$WWW_HOST
EOF
cat >/etc/systemd/system/toolkit-sync.service <<EOF
[Unit]
Description=工具箱：同步网站与工具发布文件
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
EnvironmentFile=/etc/default/toolkit
ExecStart=/bin/sh $TOOLKIT_DIR/repo/deploy/sync.sh
EOF
cat >/etc/systemd/system/toolkit-sync.timer <<'EOF'
[Unit]
Description=工具箱：每 10 分钟同步一次

[Timer]
OnBootSec=2min
OnUnitActiveSec=10min

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now toolkit-sync.timer >/dev/null
say "首次同步（下载各工具的发布文件）"
systemctl start toolkit-sync.service
journalctl -u toolkit-sync.service -n 5 --no-pager -o cat || true

# 4. 让网站服务器加载新站点
if [ "$MODE" = external ]; then
	say "文件已就绪。在网站服务器上为 $DOMAIN 配置：网站根目录 $WWW_DIR/site，并加入下面的 nginx 规则"
	echo "------------------------------------------------------------"
	sed "s|__WWW__|$WWW_DIR|g" "$TOOLKIT_DIR/repo/deploy/nginx.conf.tmpl"
	echo "------------------------------------------------------------"
	say "配置好 HTTPS 后访问：https://$DOMAIN ；检查短链接：curl -fsSL https://$DOMAIN/frp | head"
	exit 0
elif [ "$MODE" = frpauth ]; then
	frpauth start >/dev/null
	docker exec frp-auth-caddy-1 caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1 || true
else
	caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1 || die "Caddy 配置校验失败：caddy validate --config /etc/caddy/Caddyfile"
	systemctl enable caddy >/dev/null 2>&1 || true
	systemctl reload-or-restart caddy
fi
say "完成：https://$DOMAIN （首次访问时自动申请证书，请先把 $DOMAIN 解析到本机）"
