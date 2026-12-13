#!/usr/bin/env bash
# 面板托管：handoff 停用本脚本的 Xray 并阻止与面板冲突的操作；takeback 用已保存的可用配置收回。
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
TEST_DIR="$(mktemp -d)"; trap 'rm -rf -- "$TEST_DIR"' EXIT
CONFIG_DIR="$TEST_DIR/config"; CONFIG="$CONFIG_DIR/config.json"; MARKER="$CONFIG_DIR/.vless-reality-owned"
LINK_FILE="$TEST_DIR/link.txt"; SELF_DIR="$TEST_DIR/no-self"; SHORTCUT="$TEST_DIR/shortcut"
SCRIPT_PATH="$ROOT/install.sh"; JOB_LOG="$TEST_DIR/jobs"; STATE="$TEST_DIR/state"
mkdir -p "$CONFIG_DIR" "$STATE"
need_root() { :; }; chown() { :; }; port_free() { return 0; }; wait_service() { [[ ! -f "$STATE/start-fails" ]]; }
config_mode_problem() { :; }
# 状态存文件：部分被测函数在子 shell 中运行。
flag() { [[ -f "$STATE/$1" ]]; }
systemctl() {
    local unit="${*: -1}"
    case "$1" in
        list-units) if flag agent; then printf 'mmw-agent.service loaded active running MMW Agent\n'; fi ;;
        is-active) [[ "$unit" == xray ]] && flag xray-active ;;
        is-enabled) [[ "$unit" == xray ]] && flag xray-enabled ;;
        disable) rm -f "$STATE/xray-enabled"; [[ "$*" != *--now* ]] || rm -f "$STATE/xray-active" ;;
        enable) touch "$STATE/xray-enabled" ;;
        start|restart)
            if flag start-fails-once; then rm -f "$STATE/start-fails-once"; return 1; fi
            flag start-fails || touch "$STATE/xray-active" ;;
        stop) rm -f "$STATE/xray-active"; touch "$STATE/stopped-$unit" ;;
        show) printf '%s\n' 4242 ;;
        cat) [[ "$unit" == mmw-agent.service ]] && flag agent-unit ;;
        *) return 1 ;;
    esac
}
public_ipv4() { printf '%s' "${TEST_PUBLIC_IP:-203.0.113.1}"; }
ss() {
    if [[ "$*" == *-ltn* ]] && flag agent-port; then printf '%s\n' 'LISTEN 0 8192 *:443 *:* users:(("mmw-agent",pid=266031,fd=6))'; fi
    # 面板外置模式：本脚本 xray.service 的主进程（systemctl show 返回 4242）运行面板的配置。
    if [[ "$*" == *-ltn* ]] && flag own-port; then printf '%s\n' 'LISTEN 0 4096 *:443 *:* users:(("xray",pid=4242,fd=3))'; fi
    return 0
}
test_xray() { case "$1" in uuid) printf '22222222-2222-4222-8222-222222222222\n' ;; run) return 0 ;; esac; }
XRAY_BIN=test_xray
systemd-run() { printf '%s\n' "$*" >> "$JOB_LOG"; return 0; }
fixture() {
    NODE_MODE=external; ADDR_MODE=auto; ADDR_DOMAIN=''; SERVER_IP=203.0.113.1; XHTTP_PATH=''
    PORT=443; SNI=camouflage.example.net; NODE_NAME=Handoff-Test
    PUBLIC_KEY=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB; SHORT_ID=0123456789abcdef
    TFO_ENABLED=0; CLIENT_ENCRYPTION=none; VLESS_DECRYPTION=none
    rm -f -- "$(good_config_file)" "$(handoff_file)" "$STATE"/*
    write_config 00000000-0000-4000-8000-000000000000 AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    write_marker; show_node >/dev/null
    touch "$STATE/xray-active" "$STATE/xray-enabled"
    : > "$JOB_LOG"
}
# 面板接管后的配置：用户被换成面板用户、追加统计（与真实 VPS 观察一致）。
panel_rewrite() {
    jq '.inbounds[0].tag = "vless-443" | .stats = {}
        | .inbounds[0].settings.clients = [{id: "33333333-3333-4333-8333-333333333333", email: "byleslieio__vless-443"}]' \
        "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
}
confirm() { return 0; }

# 1. 没有面板程序时拒绝托管，不做任何改动。
fixture
[[ "$( (handoff_node) 2>&1)" == *'未发现正在运行的面板'* ]]
flag xray-active && flag xray-enabled && ! handoff_active || exit 1

# 2. 托管：停用本脚本的 Xray（含开机自启），写入 600 托管记录，并先保存可用配置。
touch "$STATE/agent"
confirm() { return 1; }
[[ "$(handoff_node 2>&1)" == *'已取消'* ]] && ! handoff_active || exit 1
confirm() { return 0; }
rm -f -- "$(good_config_file)"
output="$(handoff_node 2>&1)"
[[ "$output" == *'已交给面板托管'* && "$output" == *'面板尚未监听 TCP 443'* ]] || { printf '%s\n' "$output"; exit 1; }
handoff_active && ! flag xray-active && ! flag xray-enabled || exit 1
[[ "$(stat -c %a "$(handoff_file)")" == 600 && "$(sed -n 's/^manager=//p' "$(handoff_file)")" == mmw-agent ]]
[[ -f "$(good_config_file)" ]]
[[ "$(handoff_node 2>&1)" == *'已处于面板托管状态'* ]]

# 3. 托管中的 status 与菜单状态：按面板运行显示，不报配置被改动等警告。
touch "$STATE/agent-port"; panel_rewrite
output="$(status_node 2>&1)"
[[ "$output" == *'已交给面板托管（mmw-agent'* && "$output" == *'已停用且不开机自启'* && "$output" == *'由 mmw-agent(266031) 运行（面板节点）'* ]] || { printf '%s\n' "$output"; exit 1; }
[[ "$output" != *'不是本脚本写入的内容'* && "$output" == *'面板的订阅'* ]] || { printf '%s\n' "$output"; exit 1; }
touch "$STATE/xray-enabled"
[[ "$(status_node 2>&1)" == *'可能与面板争抢端口'* ]]
rm -f "$STATE/xray-enabled"
[[ "$(menu_status 2>&1)" == *'已交给面板托管'* ]]

# 4. 托管中：启动、重启、修改节点、链接与恢复配置一律拒绝，配置与链接不变；show 不输出旧链接。
before="$(sha256sum "$CONFIG" "$MARKER" "$LINK_FILE")"
for command in start_node restart_node 'port_node 8443' uuid_node rotate_keys_node 'tfo_node on' 'rename_node 新名称' \
    'address_node ip' 'address_node domain' 'restore_config_node --yes' check_self 'update_node' 'transport_command xhttp' 'sni_node www.example.org'; do
    # shellcheck disable=SC2086
    output="$( (${command}) 2>&1)" && { echo "托管中应拒绝：$command"; exit 1; }
    [[ "$output" == *'节点已交给面板托管'* ]] || { echo "$command：$output"; exit 1; }
done
[[ "$(sha256sum "$CONFIG" "$MARKER" "$LINK_FILE")" == "$before" && ! -s "$JOB_LOG" ]]
! flag xray-active || exit 1
output="$(show_command 2>&1)"
[[ "$output" == *'链接已失效'* && "$output" != *'vless://'* ]] || { printf '%s\n' "$output"; exit 1; }
# 停止仍允许（不会与面板冲突）。
stop_node >/dev/null 2>&1

# 5. 收回：面板仍占用端口时拒绝；没有可用配置时拒绝；两种情况都保持托管且不启动 Xray。
[[ "$( (takeback_node --yes) 2>&1)" == *'仍由 mmw-agent(266031) 占用'* ]]
rm -f "$STATE/agent-port"
cp "$(good_config_file)" "$TEST_DIR/good.keep"; rm -f -- "$(good_config_file)"
[[ "$( (takeback_node --yes) 2>&1)" == *'没有可用的已保存配置'* ]]
handoff_active && ! flag xray-active || exit 1
cp "$TEST_DIR/good.keep" "$(good_config_file)"; chmod 600 "$(good_config_file)"
# 启动失败：恢复收回前的配置，保持托管并停用 Xray。
panel_config="$(sha256sum "$CONFIG")"
touch "$STATE/start-fails"
[[ "$( (takeback_node --yes) 2>&1)" == *'收回失败'* ]]
[[ "$(sha256sum "$CONFIG")" == "$panel_config" ]] && handoff_active && ! flag xray-enabled || exit 1
rm -f "$STATE/start-fails"
# 成功：恢复本脚本的用户（UUID 不变）、启用并启动 Xray、删除托管记录、输出链接。
output="$(takeback_node --yes 2>&1)"
[[ "$output" == *'已收回由本脚本管理'* && "$output" == *'vless://00000000-0000-4000-8000-000000000000@'* ]] || { printf '%s\n' "$output"; exit 1; }
! handoff_active && flag xray-active && flag xray-enabled || exit 1
[[ "$(config_uuid)" == 00000000-0000-4000-8000-000000000000 ]] && ! config_has_foreign "$CONFIG" || exit 1
[[ -z "$(find "$CONFIG_DIR" -name '.change-backup.*' -o -name '.handoff.*')" ]]
[[ "$(takeback_node 2>&1)" == *'无需收回'* ]]
# 收回后恢复正常管理。
[[ "$(show_command 2>&1)" == *'vless://'* ]]

# 6. 没有可用配置时的重建：takeback --rebuild 保留端口、SNI，生成新的 UUID/密钥/Short ID。
TFO_SYSCTL="$TEST_DIR/no-tfo.conf"
generate_reality_keys() { printf '%s\n' EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF; }
touch "$STATE/agent"; handoff_node --yes >/dev/null 2>&1
touch "$STATE/agent-port"; panel_rewrite; rm -f "$STATE/agent-port" -- "$(good_config_file)"
old_sid="$SHORT_ID"
# 托管前开启过 VLESS Encryption：重建后服务端与客户端参数都必须重置为关闭。
CLIENT_ENCRYPTION=mlkem768x25519plus.native.0rtt.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
VLESS_DECRYPTION=mlkem768x25519plus.native.600s.BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB
write_marker
[[ "$( (takeback_node --yes) 2>&1)" == *'takeback --rebuild'* ]] && handoff_active || exit 1
[[ "$( (takeback_node --bad) 2>&1)" == *'用法'* ]]
# 重建后启动失败：配置与安装记录都恢复，保持托管。
state_before="$(sha256sum "$CONFIG" "$MARKER")"
touch "$STATE/start-fails"
[[ "$( (takeback_node --rebuild --yes) 2>&1)" == *'收回失败'* ]]
[[ "$(sha256sum "$CONFIG" "$MARKER")" == "$state_before" ]] && handoff_active && ! flag xray-enabled || exit 1
rm -f "$STATE/start-fails"
# 成功：参数顺序不限；新 UUID 与密钥写入配置和安装记录，端口与 SNI 不变，保存可用配置并删除托管记录。
output="$(takeback_node --yes --rebuild 2>&1)"
[[ "$output" == *'将重建本脚本的节点'* && "$output" == *'旧链接全部失效'* && "$output" == *'vless://22222222-2222-4222-8222-222222222222@'* ]] || { printf '%s\n' "$output"; exit 1; }
load_metadata
[[ "$PUBLIC_KEY" == FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF && "$SHORT_ID" != "$old_sid" && "$CLIENT_ENCRYPTION" == none ]]
[[ "$(config_decryption)" == none ]]
[[ "$PORT" == 443 && "$SNI" == camouflage.example.net && "$(config_uuid)" == 22222222-2222-4222-8222-222222222222 ]]
[[ "$(jq -r '.inbounds[0].streamSettings.realitySettings.privateKey' "$CONFIG")" == EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE ]]
! config_has_foreign "$CONFIG" && ! handoff_active && flag xray-active && flag xray-enabled || exit 1
[[ -f "$(good_config_file)" && -z "$(config_integrity_problems "$CONFIG")" ]]

# 7. 未托管时：面板运行即提前提醒；本脚本用户被面板清理后，status 明确报告、show 不再输出失效链接。
fixture; rm -f "$STATE/agent"
output="$(show_command 2>&1)"
[[ "$output" == *'vless://00000000-0000-4000-8000-000000000000@'* && "$output" != *'面板'* ]] || { printf '%s\n' "$output"; exit 1; }
[[ "$(config_drift_report 2>&1)" != *'handoff'* ]]
touch "$STATE/agent"
output="$(show_command 2>&1)"
[[ "$output" == *'vless://'* && "$output" == *'管理程序正在运行：mmw-agent'* && "$output" == *'会替换节点用户'*'handoff'* ]] || { printf '%s\n' "$output"; exit 1; }
[[ "$(config_drift_report 2>&1)" == *'会替换节点用户'*'handoff'* ]]
# 面板把本脚本的 default 用户换成面板用户（保留 Vision flow，链接仍能“生成”）。
jq '.inbounds[0].settings.clients = [{id: "33333333-3333-4333-8333-333333333333", email: "byleslieio__vless-443", flow: "xtls-rprx-vision"}]' \
    "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
link_before="$(sha256sum "$LINK_FILE")"
output="$(show_command 2>&1)"
[[ "$output" == *'本脚本创建的用户已不在配置中'* && "$output" != *'vless://'* && "$output" == *'handoff'* ]] || { printf '%s\n' "$output"; exit 1; }
[[ "$(sha256sum "$LINK_FILE")" == "$link_before" ]]
[[ "$(config_drift_report 2>&1)" == *'节点用户：本脚本创建的用户已不在配置中'* ]]
rm -f "$STATE/agent"
[[ "$(show_command 2>&1)" == *'restore-config'* ]]
# 旧配置没有 default 标记但仍含链接中的 UUID：不算缺失。
jq '.inbounds[0].settings.clients = [{id: "00000000-0000-4000-8000-000000000000", flow: "xtls-rprx-vision"}]' "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
! script_user_missing || exit 1

# 8. 托管时保存可用配置：面板已替换用户时沿用之前保存的本脚本配置；没有可用配置时提示收回须 --rebuild。
fixture; touch "$STATE/agent"; panel_rewrite
output="$(handoff_node --yes 2>&1)"
[[ "$output" == *'沿用之前保存的可用配置'* ]] || { printf '%s\n' "$output"; exit 1; }
jq -e '.inbounds[0].settings.clients[0].id == "00000000-0000-4000-8000-000000000000"' "$(good_config_file)" >/dev/null
fixture; touch "$STATE/agent"; rm -f -- "$(good_config_file)"
jq '.inbounds[0].streamSettings.realitySettings.shortIds = ["ffffffffffffffff"]' "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
output="$(handoff_node --yes 2>&1)"
[[ "$output" == *'没有可用的已保存配置'*'takeback --rebuild'* ]] || { printf '%s\n' "$output"; exit 1; }
# 托管中拒绝修改时，给出可行的让出方式（面板外置模式同样占用端口）。
output="$( (port_node 8443) 2>&1)" || true
[[ "$output" == *'停止面板程序（如 systemctl stop mmw-agent）'* && "$output" != *'改回外置'* ]] || { printf '%s\n' "$output"; exit 1; }
# 收回被拒绝时说明已保存配置不可用的原因。
rm -f "$STATE/agent"
[[ "$( (takeback_node --yes) 2>&1)" == *'尚未保存可用配置'* ]]
fixture; touch "$STATE/agent"; handoff_node --yes >/dev/null 2>&1; rm -f "$STATE/agent"
jq '.inbounds[0].streamSettings.realitySettings.shortIds = ["ffffffffffffffff"]' "$(good_config_file)" > "$TEST_DIR/bad-good" \
    && mv "$TEST_DIR/bad-good" "$(good_config_file)"
[[ "$( (takeback_node --yes) 2>&1)" == *'与安装记录不一致：REALITY Short ID'* ]]

# 9. 面板外置模式：面板启用并运行本脚本的 xray.service（使用面板的配置）。
fixture; touch "$STATE/agent"; handoff_node --yes >/dev/null 2>&1
panel_rewrite; touch "$STATE/xray-active" "$STATE/xray-enabled" "$STATE/own-port"
output="$(status_node 2>&1)"
[[ "$output" == *'由面板的外置模式使用'* && "$output" != *'可能与面板争抢端口'* && "$output" != *'不是面板程序'* ]] || { printf '%s\n' "$output"; exit 1; }
# 面板程序仍在运行：拒绝，配置与服务不变。
panel_config="$(sha256sum "$CONFIG")"
output="$( (takeback_node --yes) 2>&1)" && exit 1
[[ "$output" == *'面板外置模式'*'systemctl stop mmw-agent'* ]] || { printf '%s\n' "$output"; exit 1; }
[[ "$(sha256sum "$CONFIG")" == "$panel_config" ]] && flag xray-active && flag xray-enabled && handoff_active && ! flag stopped-xray || exit 1
# 其他程序占用端口：同样给出可行的让出方式。
rm -f "$STATE/own-port"; touch "$STATE/agent-port"
output="$( (takeback_node --yes) 2>&1)" && exit 1
[[ "$output" == *'仍由 mmw-agent(266031) 占用'*'停止面板程序'* && "$output" != *'改回外置'* ]] || { printf '%s\n' "$output"; exit 1; }
rm -f "$STATE/agent-port"; touch "$STATE/own-port"
# 面板程序已停止、收回启动失败：恢复面板配置，原服务重新运行且保持开机自启。
rm -f "$STATE/agent"; touch "$STATE/start-fails-once"
output="$( (takeback_node --yes) 2>&1)" && exit 1
[[ "$output" == *'先停止它'* && "$output" == *'收回失败'* ]] || { printf '%s\n' "$output"; exit 1; }
[[ "$(sha256sum "$CONFIG")" == "$panel_config" ]] && handoff_active && flag stopped-xray && flag xray-active && flag xray-enabled || exit 1
# 成功：先停止原服务，换成本脚本的配置（UUID 不变）并启动。
rm -f "$STATE/stopped-xray"
output="$(takeback_node --yes 2>&1)"
[[ "$output" == *'已收回由本脚本管理'* && "$output" == *'vless://00000000-0000-4000-8000-000000000000@'* ]] || { printf '%s\n' "$output"; exit 1; }
flag stopped-xray && ! handoff_active && flag xray-active && flag xray-enabled && ! config_has_foreign "$CONFIG" || exit 1
[[ -z "$(find "$CONFIG_DIR" -name '.change-backup.*')" ]]

# 10. 托管中 VPS 换 IP：addr refresh 只更新安装记录中的公网 IPv4，不改配置、不生成链接；其他地址修改仍拒绝。
fixture; touch "$STATE/agent"; handoff_node --yes >/dev/null 2>&1; touch "$STATE/agent-port"
# 面板保留 Vision flow 的用户：此时若误生成链接会改写链接文件，测试可据此发现。
jq '.inbounds[0].settings.clients = [{id: "33333333-3333-4333-8333-333333333333", email: "panel", flow: "xtls-rprx-vision"}]' \
    "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
before="$(sha256sum "$CONFIG" "$LINK_FILE")"
[[ "$(address_node refresh 2>&1)" == *'公网 IPv4 未变化：203.0.113.1'* ]]
output="$( (address_node) 2>&1)" && exit 1
[[ "$output" == *'只允许 '*' addr refresh 更新记录的公网 IPv4'* ]] || { printf '%s\n' "$output"; exit 1; }
export TEST_PUBLIC_IP=198.51.100.7
output="$(status_node 2>&1)"
[[ "$output" == *'公网 IPv4 已变化：当前 198.51.100.7，记录为 203.0.113.1'*'addr refresh'* ]] || { printf '%s\n' "$output"; exit 1; }
output="$(address_node refresh 2>&1)"
[[ "$output" == *'203.0.113.1 → 198.51.100.7（托管中不生成链接）'* && "$output" == *'面板中把这台服务器与节点的连接地址改为 198.51.100.7'* && "$output" != *'vless://'* ]] || { printf '%s\n' "$output"; exit 1; }
load_metadata
[[ "$SERVER_IP" == 198.51.100.7 && "$(sha256sum "$CONFIG" "$LINK_FILE")" == "$before" ]] && handoff_active || exit 1
[[ "$(status_node 2>&1)" != *'公网 IPv4 已变化'* ]]
[[ -z "$(find "$CONFIG_DIR" -name '.marker.*')" ]]
unset TEST_PUBLIC_IP

# 11. 未托管但面板程序在运行：修改节点的命令一律拒绝（不启动后台任务、不改配置）；面板程序停止后照常执行。
fixture; touch "$STATE/agent"
before="$(sha256sum "$CONFIG" "$MARKER" "$LINK_FILE")"
for command in 'port_node 8443' uuid_node rotate_keys_node 'tfo_node on' 'vlessenc_node on' 'sni_node www.example.org' \
    'transport_command xhttp' 'restore_config_node --yes' 'update_node' 'update_menu'; do
    # shellcheck disable=SC2086
    output="$( (${command}) 2>&1 </dev/null)" && { echo "面板运行时应拒绝：$command"; exit 1; }
    [[ "$output" == *'面板等 Xray 管理程序正在运行：mmw-agent'*'handoff'*'systemctl stop mmw-agent'* ]] || { echo "$command：$output"; exit 1; }
done
[[ "$(sha256sum "$CONFIG" "$MARKER" "$LINK_FILE")" == "$before" && ! -s "$JOB_LOG" ]]
# 只读查看与只改链接/名称的操作不受影响。
[[ "$(transport_command status 2>&1)" == *'当前传输'* ]]
rename_node 新名称 >/dev/null 2>&1
rm -f "$STATE/agent"
( uuid_node ) >/dev/null 2>&1 || true
grep -q '__uuid-apply' "$JOB_LOG"

# 12. 托管中面板程序没在运行：区分已停止（服务仍在）与已卸载（服务文件不存在）。
fixture; touch "$STATE/agent"; handoff_node --yes >/dev/null 2>&1; rm -f "$STATE/agent"
touch "$STATE/agent-unit"
output="$(status_node 2>&1)"
[[ "$output" == *'面板程序已停止：mmw-agent'*'systemctl start mmw-agent'*'takeback'* ]] || { printf '%s\n' "$output"; exit 1; }
rm -f "$STATE/agent-unit"
output="$(status_node 2>&1)"
[[ "$output" == *'面板程序已从这台 VPS 卸载（mmw-agent 的服务文件不存在）'*'takeback'*'--rebuild'* && "$output" != *'已停止'* ]] || { printf '%s\n' "$output"; exit 1; }
printf '面板托管：拒绝条件、停用与记录、托管状态显示、冲突操作拦截、收回的拒绝/回滚/成功、无可用配置时重建，托管前提醒与本脚本用户缺失检测、可用配置保留、面板外置模式收回、托管中换 IP、面板运行时拒绝修改与面板停止/卸载提示测试通过\n'
