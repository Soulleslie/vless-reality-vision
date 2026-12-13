#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
TEST_DIR="$(mktemp -d)"
trap 'rm -rf -- "$TEST_DIR"' EXIT
CONFIG_DIR="$TEST_DIR/xray"
CONFIG="$CONFIG_DIR/config.json"
MARKER="$CONFIG_DIR/.vless-reality-owned"
SERVICE="$TEST_DIR/xray.service"
XRAY_BIN="$TEST_DIR/xray"
LINK_FILE="$TEST_DIR/link.txt"

systemctl() { return 1; }
getent() { return 2; }
check_install_eligibility

getent() { [[ "$1" == group && "$2" == xray ]]; }
if (check_install_eligibility >/dev/null 2>&1); then
    printf '已有 xray 用户组时应拒绝安装\n' >&2
    exit 1
fi
getent() { return 2; }
# 面板先写入了配置目录：说明来源（含节点协议与端口）和处理步骤，不做任何修改。
mkdir -p "$CONFIG_DIR/certs"
printf '{"inbounds":[{"protocol":"anytls","port":12001}]}\n' > "$CONFIG"
before="$(find "$CONFIG_DIR" -exec stat -c '%n %s %Y' {} + | sort)"
systemctl() {
    case "$1" in
        list-units) [[ -n "${PANEL_RUNNING:-}" ]] && printf 'mmw-agent.service loaded active running MMW Agent\n' ;;
        list-unit-files) printf 'mmw-agent.service enabled enabled\nssh.service enabled enabled\n' ;;
        *) return 1 ;;
    esac
}
for PANEL_RUNNING in 1 ''; do
    output="$( (check_install_eligibility) 2>&1)" && { echo '面板目录存在时应拒绝安装'; exit 1; }
    [[ "$output" == *'不是本脚本创建的（其中的节点：anytls:12001）'*'未做任何修改'* ]] || { printf '%s\n' "$output"; exit 1; }
    [[ "$output" == *'已安装：mmw-agent'*'systemctl stop mmw-agent'*'mv '"$CONFIG_DIR"' /root/xray-backup-'*'handoff'* ]] || { printf '%s\n' "$output"; exit 1; }
done
[[ "$output" != *'正在运行'* ]]
PANEL_RUNNING=1; [[ "$( (check_install_eligibility) 2>&1)" == *'正在运行：mmw-agent；已安装：mmw-agent'* ]]
[[ "$(find "$CONFIG_DIR" -exec stat -c '%n %s %Y' {} + | sort)" == "$before" ]]
# 没有面板程序时同样说明处理步骤，但不建议停止不存在的程序。
systemctl() { return 1; }
output="$( (check_install_eligibility) 2>&1)" && exit 1
[[ "$output" == *'确认没有其他程序在使用这个目录'* && "$output" != *'systemctl stop'* && "$output" != *'面板等 Xray 管理程序'* ]] || { printf '%s\n' "$output"; exit 1; }
printf '安装前检查验证通过\n'
