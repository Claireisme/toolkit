#!/bin/sh
# 清理阿里云服务器预装探针：云监控（CloudMonitor）与云盾 / 安骑士（Aegis）。
# 仅用于你自己拥有的服务器。移除后将失去阿里云控制台的主机监控与云盾主机防护。
# 不动云助手（aliyun-service，控制台发送命令要用）。可重复执行。
#   用法：clean-aliyun.sh [all|cms|aegis]（默认 all）
set -u

WHAT="${1:-all}"
case "$WHAT" in all | cms | aegis) ;; *) echo "用法：clean-aliyun.sh [all|cms|aegis]" >&2; exit 1 ;; esac
[ "$(id -u)" = 0 ] || { echo "请用 root 运行" >&2; exit 1; }

say() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }

disable_svc() {
	for s in "$@"; do
		systemctl stop "$s" 2>/dev/null
		systemctl disable "$s" 2>/dev/null
		service "$s" stop 2>/dev/null
		chkconfig "$s" off 2>/dev/null
		rm -f "/etc/systemd/system/$s.service" "/etc/init.d/$s"
	done
}

kill_proc() {
	for p in "$@"; do
		pkill -9 -x "$p" 2>/dev/null
		pkill -9 -f "$p" 2>/dev/null
	done
}

clean_cms() {
	say "清理云监控 CloudMonitor"
	if [ -d /usr/local/cloudmonitor ]; then
		# 新版 Go 版探针
		for a in /usr/local/cloudmonitor/CmsGoAgent.linux-*; do
			[ -x "$a" ] && { "$a" stop 2>/dev/null; "$a" uninstall 2>/dev/null; }
		done
		# 旧版 Java 版探针
		[ -x /usr/local/cloudmonitor/wrapper/bin/cloudmonitor.sh ] &&
			/usr/local/cloudmonitor/wrapper/bin/cloudmonitor.sh remove 2>/dev/null
	fi
	disable_svc cloudmonitor
	kill_proc CmsGoAgent argusagent
	rm -rf /usr/local/cloudmonitor
	say "  云监控已清理"
}

clean_aegis() {
	say "清理云盾 / 安骑士 Aegis"
	# 阿里云官方卸载脚本（best-effort：下不到也不影响后面的手工清理）
	for u in http://update.aegis.aliyun.com/download/uninstall.sh \
		http://update.aegis.aliyun.com/download/quartz_uninstall.sh; do
		curl -fsSL --max-time 20 "$u" 2>/dev/null | bash 2>/dev/null || true
	done
	disable_svc aegis AliYunDun AliYunDunUpdate
	kill_proc AliYunDun AliYunDunUpdate aegis_cli aegis_update aegis_quartz aegisctl
	rm -rf /usr/local/aegis
	say "  云盾 / 安骑士已清理"
}

[ "$WHAT" = aegis ] || clean_cms
[ "$WHAT" = cms ] || clean_aegis
systemctl daemon-reload 2>/dev/null || true
say "完成。请到阿里云控制台确认对应插件已显示为「未安装 / 离线」。"
