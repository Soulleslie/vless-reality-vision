#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
TEST_DIR="$(mktemp -d)"
trap 'rm -rf -- "$TEST_DIR"' EXIT
CONFIG_DIR="$TEST_DIR/xray"
CONFIG="$CONFIG_DIR/config.json"
MARKER="$CONFIG_DIR/.vless-reality-owned"
TFO_SYSCTL="$TEST_DIR/tfo.conf"
KERNEL_STATE="$TEST_DIR/kernel"
mkdir -p "$CONFIG_DIR"
printf '%s\n' '{"inbounds":[{"protocol":"vless","streamSettings":{"sockopt":{"tcpFastOpen":false}}}]}' > "$CONFIG"
printf 'vless-reality-setup\n' > "$MARKER"
printf '0' > "$KERNEL_STATE"

need_root() { :; }
need_command() { :; }
load_metadata() { :; }
systemctl() { return 1; }
chown() { :; }
chmod() { :; }
sysctl() {
    if [[ "$1" == -n ]]; then
        cat "$KERNEL_STATE"
    elif [[ "$1" == -q && "$2" == -w && "$3" == net.ipv4.tcp_fastopen=* ]]; then
        printf '%s' "${3#*=}" > "$KERNEL_STATE"
    else
        return 1
    fi
}

# TFO 开关已移除：旧版本开启过的节点，卸载时仍须恢复内核原值并删除本脚本的持久化文件。
legacy_tfo() {
    printf '%s\n# original=%s\n# applied=%s\nnet.ipv4.tcp_fastopen = %s\n' "$TFO_TAG" "$1" "$2" "$2" > "$TFO_SYSCTL"
    printf '%s' "$2" > "$KERNEL_STATE"
}
legacy_tfo 0 2
tfo_sysctl_is_ours && kernel_tfo_server
[[ "$(tfo_sysctl_field original)" == 0 && "$(tfo_sysctl_field applied)" == 2 ]]
disable_kernel_tfo
[[ "$(kernel_tfo_value)" == 0 && ! -e "$TFO_SYSCTL" ]]
# 内核值已被其他程序改动：保留当前值，只删除本脚本的文件。
legacy_tfo 1 3
printf '7' > "$KERNEL_STATE"
disable_kernel_tfo 2>/dev/null
[[ "$(kernel_tfo_value)" == 7 && ! -e "$TFO_SYSCTL" ]]
# 不属于本脚本的设置文件：不改动。
printf '由其他程序创建\n' > "$TFO_SYSCTL"; printf '2' > "$KERNEL_STATE"
disable_kernel_tfo
[[ "$(< "$TFO_SYSCTL")" == '由其他程序创建' && "$(kernel_tfo_value)" == 2 ]]
rm -f -- "$TFO_SYSCTL"
# 不再提供开关命令。
# 状态：未开启时不显示；旧版本开启且生效时显示已开启；只剩一半设置时提示不一致。
[[ -z "$(tfo_status_report 2>&1)" ]]
printf '%s\n' '{"inbounds":[{"protocol":"vless","streamSettings":{"sockopt":{"tcpFastOpen":true}}}]}' > "$CONFIG"
legacy_tfo 0 3
[[ "$(tfo_status_report 2>&1)" == *'已开启（旧版本设置'* ]]
printf '0' > "$KERNEL_STATE"
[[ "$(tfo_status_report 2>&1)" == *'设置不一致'* ]]
rm -f -- "$TFO_SYSCTL"
printf '%s\n' '{"inbounds":[{"protocol":"vless","streamSettings":{"sockopt":{"tcpFastOpen":false}}}]}' > "$CONFIG"
for removed in tfo_node tfo_apply enable_kernel_tfo; do if declare -F "$removed" >/dev/null; then exit 1; fi; done
SNI=www.amazon.com
PORT=443
SHORT_ID=0123456789abcdef
TFO_ENABLED=0
write_config 00000000-0000-0000-0000-000000000000 AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
if config_tfo_enabled; then exit 1; fi
TFO_ENABLED=1
write_config 00000000-0000-0000-0000-000000000000 AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
config_tfo_enabled
# status 显示旧版本留下的 TFO 状态（网络相关检查用替身）。
NODE_MODE=external; ADDR_MODE=auto; ADDR_DOMAIN=''; SERVER_IP=203.0.113.1; NODE_NAME=TFO-Test; XHTTP_PATH=''
PUBLIC_KEY=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB; CLIENT_ENCRYPTION=none
public_ipv4() { printf '203.0.113.1'; }; target_tls_ok() { return 0; }; installed_version() { printf '26.0.0'; }
config_ok() { return 0; }; other_xray_managers() { :; }; ss() { :; }; LINK_FILE="$TEST_DIR/link.txt"
legacy_tfo 0 2
output="$(status_node 2>&1)" || true
[[ "$output" == *'TCP Fast Open：已开启（旧版本设置'* ]] || { printf '%s\n' "$output"; exit 1; }
rm -f -- "$TFO_SYSCTL"; printf '0' > "$KERNEL_STATE"; TFO_ENABLED=0
write_config 00000000-0000-0000-0000-000000000000 AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
output="$(status_node 2>&1)" || true
[[ "$output" == *'REALITY SNI'* && "$output" != *'TCP Fast Open'* ]] || { printf '%s\n' "$output"; exit 1; }
printf '旧版本 TFO 设置的读取与卸载清理验证通过\n'
