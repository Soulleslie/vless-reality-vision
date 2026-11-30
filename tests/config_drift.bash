#!/usr/bin/env bash
# 配置漂移检测与 restore-config：识别其他程序（如面板 agent）对节点配置的改动，并用已保存的可用配置恢复。
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
TEST_DIR="$(mktemp -d)"; trap 'rm -rf -- "$TEST_DIR"' EXIT
CONFIG_DIR="$TEST_DIR/config"; CONFIG="$CONFIG_DIR/config.json"; MARKER="$CONFIG_DIR/.vless-reality-owned"
LINK_FILE="$TEST_DIR/link.txt"; SELF_DIR="$TEST_DIR/no-self"; SHORTCUT="$TEST_DIR/shortcut"
SCRIPT_PATH="$ROOT/install.sh"; JOB_LOG="$TEST_DIR/jobs"
mkdir -p "$CONFIG_DIR"
need_root() { :; }; chown() { :; }; port_free() { return 0; }
MANAGERS=''
MAIN_PID=0
systemctl() {
    case "$1" in
        list-units) printf '%b' "$MANAGERS" ;;
        show) printf '%s\n' "$MAIN_PID" ;;
        is-active) return 1 ;;
        *) return 1 ;;
    esac
}
test_xray() {
    case "$1" in
        uuid) printf '22222222-2222-4222-8222-222222222222\n' ;;
        run) [[ "$2" == -test ]] && jq -e '(.inbounds | length) >= 0' "$4" >/dev/null ;;
    esac
}
XRAY_BIN=test_xray
# 测试运行者不是 root:xray；权限检查单独验证。
config_mode_problem() { :; }
systemd-run() {
    local args=("$@") index unit=''
    for ((index = 0; index < ${#args[@]}; index++)); do
        [[ "${args[index]}" != --unit=* ]] || unit="${args[index]#--unit=}"
        if [[ "${args[index]}" == /bin/bash ]]; then break; fi
    done
    printf '%s %s\n' "$unit" "${args[*]:index + 2}" >> "$JOB_LOG"
    ( main "${args[@]:index + 2}" )
}
fixture() {
    NODE_MODE=external; ADDR_MODE=auto; ADDR_DOMAIN=''; SERVER_IP=203.0.113.1; XHTTP_PATH=''
    PORT=443; SNI=camouflage.example.net; NODE_NAME=Drift-Test
    PUBLIC_KEY=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB; SHORT_ID=0123456789abcdef
    TFO_ENABLED=0; CLIENT_ENCRYPTION=none; VLESS_DECRYPTION=none
    rm -f -- "$(good_config_file)"
    write_config 00000000-0000-4000-8000-000000000000 AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    write_marker; show_node >/dev/null
    : > "$JOB_LOG"
}
# 模拟面板 agent：追加入站标签、统计、策略、路由和出站（与真实 VPS 上观察到的改动一致）。
agent_modify() {
    jq '.inbounds[0].tag = "vless-443" | .stats = {} | .policy = {system: {statsInboundUplink: true}}
        | .routing = {domainStrategy: "IPIfNonMatch", rules: [{type: "field", protocol: ["bittorrent"], outboundTag: "block"}]}
        | .outbounds += [{protocol: "blackhole", tag: "block"}]' "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
}

# 1. 本脚本保存链接后同时保存可用配置：root 600，内容与本脚本写入的结构一致。
fixture
good="$(good_config_file)"
[[ -f "$good" && "$(stat -c %a "$good")" == 600 ]]
[[ "$(jq -S . "$good")" == "$(jq -S . "$CONFIG")" ]]
! config_has_foreign "$CONFIG" || exit 1
[[ -z "$(config_integrity_problems "$CONFIG")" ]]
[[ "$(config_drift_report 2>&1)" == *'节点配置：与安装记录一致'* ]]

# 2. agent 追加内容：关键项仍一致，但提示含有不是本脚本写入的内容；保存的可用配置不吸收这些内容。
agent_modify
config_has_foreign "$CONFIG"
[[ -z "$(config_integrity_problems "$CONFIG")" ]]
MANAGERS='mmw-agent.service loaded active running MMW Agent\nnginx.service loaded active running nginx\n'
output="$(config_drift_report 2>&1)"
[[ "$output" == *'与安装记录一致'* && "$output" == *'不是本脚本写入的内容'*'mmw-agent'* && "$output" != *'nginx'* ]] || { printf '%s\n' "$output"; exit 1; }
before="$(sha256sum "$good")"
save_good_config
[[ "$(sha256sum "$good")" == "$before" ]]
! jq -e '.stats or .routing or .inbounds[0].tag' "$good" >/dev/null || exit 1
MANAGERS=''

# 3. 入站被删除（面板删除“探测到的节点”）：报告缺失并提示 restore-config；不得用坏配置覆盖可用配置。
jq '.inbounds = []' "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
[[ "$(config_integrity_problems "$CONFIG")" == *'缺少本节点的 VLESS 入站'* ]]
output="$(config_drift_report 2>&1)"
[[ "$output" == *'缺少本节点的 VLESS 入站'* && "$output" == *'restore-config'* ]] || { printf '%s\n' "$output"; exit 1; }
if save_good_config; then echo '坏配置不得保存为可用配置'; exit 1; fi
[[ "$(sha256sum "$good")" == "$before" ]]

# 4. 恢复：取消时不改动；确认后由后台任务恢复，UUID/密钥不变，去掉其他程序的内容。
confirm() { return 1; }
broken="$(sha256sum "$CONFIG")"
[[ "$(restore_config_node 2>&1)" == *'已取消'* && "$(sha256sum "$CONFIG")" == "$broken" && ! -s "$JOB_LOG" ]]
confirm() { return 0; }
output="$(restore_config_node 2>&1)"
[[ "$output" == *'已恢复最近一次确认可用的配置'* && "$(< "$JOB_LOG")" == 'vless-reality-restore __restore-config-apply' ]] || { printf '%s\n' "$output"; exit 1; }
[[ "$(jq -S . "$CONFIG")" == "$(jq -S . "$good")" && "$(config_uuid)" == 00000000-0000-4000-8000-000000000000 ]]
[[ -z "$(find "$CONFIG_DIR" -name '.change-backup.*' -o -name '.good.*' -o -name '.config.json.*')" ]]
# 已一致时无需恢复，也不启动后台任务。
: > "$JOB_LOG"
[[ "$(restore_config_node 2>&1)" == *'无需恢复'* && ! -s "$JOB_LOG" ]]
# 只有 agent 追加的内容（入站完好）时也可以恢复为纯净配置。
agent_modify
restore_config_node --yes >/dev/null 2>&1
! config_has_foreign "$CONFIG" || exit 1

# 5. 关键项不一致：端口、Short ID、UUID/私钥都要报告。
jq '.inbounds[0].port = 8443' "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
[[ "$(config_integrity_problems "$CONFIG")" == *'入站端口 8443 与安装记录的 443 不一致'* ]]
restore_config_node --yes >/dev/null 2>&1
jq '.inbounds[0].streamSettings.realitySettings.shortIds = ["ffffffffffffffff"]' "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
[[ "$(config_integrity_problems "$CONFIG")" == *'Short ID 与安装记录不一致'* ]]
restore_config_node --yes >/dev/null 2>&1
jq '.inbounds[0].settings.clients[0].id = "33333333-3333-4333-8333-333333333333"' "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
[[ "$(config_integrity_problems "$CONFIG")" == *'UUID 或 REALITY 私钥与最近保存的可用配置不一致'* ]]
restore_config_node --yes >/dev/null 2>&1
[[ "$(config_uuid)" == 00000000-0000-4000-8000-000000000000 ]]

# 6. 本脚本自己修改 UUID 后，已保存的可用配置随之更新（不会把新 UUID 当成异常，也不会恢复成旧 UUID）。
change_uuid >/dev/null 2>&1
[[ "$(jq -r '.inbounds[0].settings.clients[0].id' "$good")" == 22222222-2222-4222-8222-222222222222 ]]
[[ -z "$(config_integrity_problems "$CONFIG")" ]]

# 7. 已保存的可用配置与安装记录不一致或缺失时拒绝恢复。
jq '.inbounds = []' "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
cp "$good" "$TEST_DIR/good.keep"
jq '.inbounds[0].port = 9443' "$TEST_DIR/good.keep" > "$good"
[[ "$( (restore_config_node --yes) 2>&1)" == *'已保存的可用配置与安装记录不一致'* ]]
rm -f -- "$good"
[[ "$( (restore_config_node --yes) 2>&1)" == *'尚未保存可用配置'* ]]
[[ "$(config_drift_report 2>&1)" == *'尚未保存可用配置，无法自动恢复'* ]]
cp "$TEST_DIR/good.keep" "$good"; chmod 600 "$good"

# 8. 权限检查与通用管理程序识别。
unset -f config_mode_problem
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh" | sed -n '/^config_mode_problem() {/,/^}/p')
stat() { if [[ "$2" == '%U:%G %a' ]]; then printf '%s\n' "$STAT_RESULT"; else command stat "$@"; fi; }
STAT_RESULT='root:root 644'
[[ "$(config_mode_problem)" == *'权限为 root:root 644'* ]]
STAT_RESULT='root:xray 640'
[[ -z "$(config_mode_problem)" ]]
unset -f stat
MANAGERS='x-ui.service loaded active running x-ui\nXrayR.service loaded active running XrayR\nsshd.service loaded active running OpenSSH\nmarzban-node.service loaded active running m\n'
[[ "$(other_xray_managers)" == 'x-ui XrayR marzban-node ' ]]
MANAGERS=''
[[ -z "$(other_xray_managers)" ]]

# 9. 端口监听核对占用者（数据取自真实 VPS 的 ss 输出）。
LISTENER=''
ss() { [[ "$*" == *-ltn* && -n "$LISTENER" ]] && printf '%s\n' "$LISTENER"; return 0; }
MAIN_PID=253588
LISTENER='LISTEN 0 8192 *:443 *:* users:(("xray",pid=253588,fd=3))'
[[ "$(port_listener_report 2>&1)" == *'端口监听：正常（本脚本的 Xray）'* ]]
# 面板内联 Xray 占用 443：写明占用者并说明交给面板时的预期状态。
MAIN_PID=0
LISTENER='LISTEN 0 8192 *:443 *:* users:(("mmw-agent",pid=266031,fd=6))'
output="$(port_listener_report 2>&1)"
[[ "$output" == *'由 mmw-agent(266031) 占用，不是本脚本的 Xray'* && "$output" == *'handoff'* && "$output" != *'正常'* ]] || { printf '%s\n' "$output"; exit 1; }
# 其他程序占用：只报告占用者，不给面板提示。
LISTENER='LISTEN 0 511 *:443 *:* users:(("nginx",pid=10,fd=5),("nginx",pid=11,fd=5))'
output="$(port_listener_report 2>&1)"
[[ "$output" == *'由 nginx(10) nginx(11) 占用'* && "$output" != *'面板'* ]] || { printf '%s\n' "$output"; exit 1; }
# 另一个 xray 进程（不是 xray.service 的主进程）也不算本脚本的 Xray。
MAIN_PID=999
LISTENER='LISTEN 0 8192 *:443 *:* users:(("xray",pid=253588,fd=3))'
[[ "$(port_listener_report 2>&1)" == *'由 xray(253588) 占用，不是本脚本的 Xray'* ]]
LISTENER=''
[[ "$(port_listener_report 2>&1)" == *'无程序监听'* ]]
unset -f ss

# 10. 只有权限被改（如 agent 改为 644）时仍保存可用配置基线，便于 restore-config 恢复并修正权限。
fixture; rm -f -- "$(good_config_file)"
config_mode_problem() { printf '配置文件权限为 root:root 644（应为 root:xray 640）\n'; }
output="$(config_drift_report 2>&1)"
[[ -f "$(good_config_file)" && "$output" == *'权限为 root:root 644'* && "$output" == *'restore-config'* ]] || { printf '%s\n' "$output"; exit 1; }
# 入站缺失时仍不保存。
rm -f -- "$(good_config_file)"; jq '.inbounds = []' "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
config_drift_report >/dev/null 2>&1
[[ ! -f "$(good_config_file)" ]]
printf '配置漂移检测、可用配置保存、端口占用者核对与 restore-config 恢复测试通过\n'
