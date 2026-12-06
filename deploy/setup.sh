#!/bin/sh
# 在已安装 frp-auth 的服务器上部署工具箱网站（一次性，root 运行）：
#   sh setup.sh --domain tools.example.com
# 复用 frp-auth 套装里的 Caddy：站点配置放进 <frp-auth>/caddy/sites/，网站文件放进 <frp-auth>/caddy/srv/toolkit/。
# 之后由 systemd 定时器每 10 分钟同步一次（网站内容 + 各工具 Release 镜像）。
set -eu

DOMAIN="" FRPAUTH_DIR="/opt/frp-auth" TOOLKIT_DIR="/opt/toolkit"
REPO_URL="https://github.com/Claireisme/toolkit.git"
while [ $# -gt 0 ]; do
	case "$1" in
	--domain) DOMAIN="$2"; shift ;;
	--frpauth-dir) FRPAUTH_DIR="$2"; shift ;;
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
[ -f "$FRPAUTH_DIR/.env" ] || die "未在 $FRPAUTH_DIR 找到 frp-auth（--frpauth-dir 指定）"
command -v git >/dev/null 2>&1 || { apt-get update -qq && apt-get install -y -qq git >/dev/null; }

# 1. 代码
if [ -d "$TOOLKIT_DIR/repo/.git" ]; then
	git -C "$TOOLKIT_DIR/repo" pull -q --ff-only
else
	mkdir -p "$TOOLKIT_DIR"
	git clone -q "$REPO_URL" "$TOOLKIT_DIR/repo"
fi
say "代码：$TOOLKIT_DIR/repo"

# 2. 接入 frp-auth 的 Caddy：Caddyfile 导入 sites 目录，容器挂载 sites 与 srv（新版 frp-auth 已自带，旧版补上）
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
sed -e "s|__DOMAIN__|$DOMAIN|g" -e "s|__WWW__|/srv/toolkit|g" "$TOOLKIT_DIR/repo/deploy/toolkit.caddy.tmpl" >caddy/sites/toolkit.caddy

# 3. 定时同步
cat >/etc/default/toolkit <<EOF
TOOLKIT_DIR=$TOOLKIT_DIR
TOOLKIT_WWW=$FRPAUTH_DIR/caddy/srv/toolkit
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

# 4. 让 Caddy 加载新挂载与站点
frpauth start >/dev/null
docker exec frp-auth-caddy-1 caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1 || true
say "完成：https://$DOMAIN （首次访问时自动申请证书，请先把 $DOMAIN 解析到本机）"
