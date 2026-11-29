#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# 只加载函数，不执行脚本末尾的 main。
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
need_root() { :; }
confirm() { return 0; }
account_present=1
group_present=1
stop_fails=0
failed_state=1
agent_active=0
agent_unit_path=''
systemctl() {
    case "$1" in
        stop) (( stop_fails == 0 )) ;;
        is-active) return 1 ;;
        list-units) if (( agent_active == 1 )); then printf 'mmw-agent.service loaded active running MMW Agent\n'; fi ;;
        show) printf '%s\n' "$agent_unit_path" ;;
        is-failed) (( failed_state == 1 )) ;;
        reset-failed) failed_state=0 ;;
        is-enabled) return 0 ;;
        disable|daemon-reload) return 0 ;;
        *) return 1 ;;
    esac
}
getent() {
    case "$1" in
        passwd) (( account_present == 1 )) ;;
        group) (( group_present == 1 )) ;;
        *) return 1 ;;
    esac
}
userdel() { account_present=0; }
groupdel() { group_present=0; }

TEST_DIR="$(mktemp -d)"
ORPHAN_DIR="$(mktemp -d /tmp/vless-reality-update.XXXXXX)"
SNI_ORPHAN_DIR="$(mktemp -d /tmp/vless-reality-sni.XXXXXX)"
CLIENT_ORPHAN_DIR="$(mktemp -d /tmp/vless-reality-client.XXXXXX)"
printf 'vless-reality-setup\n' > "$CLIENT_ORPHAN_DIR/.vless-reality-owned"
printf '999999999 123\n' > "$CLIENT_ORPHAN_DIR/client.pid"
touch "$CLIENT_ORPHAN_DIR/client.json" "$CLIENT_ORPHAN_DIR/client.log" "$CLIENT_ORPHAN_DIR/credentials"
trap 'rm -rf -- "$TEST_DIR" "$ORPHAN_DIR" "$SNI_ORPHAN_DIR" "$CLIENT_ORPHAN_DIR"' EXIT
printf 'vless-reality-setup\n' > "$ORPHAN_DIR/.vless-reality-owned"
touch "$ORPHAN_DIR/xray.zip"
printf 'vless-reality-setup\n' > "$SNI_ORPHAN_DIR/.vless-reality-owned"
printf '42' > "$SNI_ORPHAN_DIR/result.0"
printf '40' > "$SNI_ORPHAN_DIR/result2.0"
CONFIG_DIR="$TEST_DIR/etc/xray"
CONFIG="$CONFIG_DIR/config.json"
MARKER="$CONFIG_DIR/.vless-reality-owned"
SERVICE="$TEST_DIR/xray.service"
XRAY_BIN="$TEST_DIR/xray"
LINK_FILE="$TEST_DIR/link.txt"
MANAGER="$TEST_DIR/manager.sh"
SHORTCUT="$TEST_DIR/shortcut"
CHECKER_BIN="$TEST_DIR/reality-checker"
CHECKER_MARKER="$TEST_DIR/.vless-reality-checker-owned"
TFO_SYSCTL="$TEST_DIR/tfo.conf"
KERNEL_STATE="$TEST_DIR/kernel"
sysctl() {
    if [[ "$1" == -n ]]; then
        cat "$KERNEL_STATE"
    elif [[ "$1" == -q && "$2" == -w && "$3" == net.ipv4.tcp_fastopen=* ]]; then
        printf '%s' "${3#*=}" > "$KERNEL_STATE"
    else
        return 1
    fi
}

make_fixture() {
    mkdir -p "$CONFIG_DIR/.change-backup.abcdef"
    touch "$CONFIG" "$MARKER" "$XRAY_BIN" "$LINK_FILE" "$MANAGER"
    touch "${LINK_FILE}.abcdef" "$TEST_DIR/.xray-update.abcdef"
    touch "$CONFIG_DIR/.change-backup.abcdef/config.json" "$CONFIG_DIR/.change-backup.abcdef/transport.json"
    touch "$CONFIG_DIR/.change-backup.abcdef/.vless-reality-owned"
    touch "$CONFIG_DIR/.change-backup.abcdef/link.txt" "$CONFIG_DIR/.change-backup.abcdef/link-output.txt"
    touch "$CONFIG_DIR/.private.abcdef"
    touch "$CONFIG_DIR/foreign-file"
    printf '%s\n' 'ExecStart=/usr/local/bin/xray run -config /usr/local/etc/xray/config.json' > "$SERVICE"
    printf '%s\n' "$SHORTCUT_TAG" > "$SHORTCUT"
    printf '2' > "$KERNEL_STATE"
    printf '%s\n# original=0\n# applied=2\nnet.ipv4.tcp_fastopen = 2\n' "$TFO_TAG" > "$TFO_SYSCTL"
}
make_checker_fixture() {
    printf 'checker program\n' > "$CHECKER_BIN"
    printf '%s\nversion=v2.2.3\nsha256=%s\n' "$CHECKER_TAG" \
        "$(sha256sum "$CHECKER_BIN" | awk '{print $1}')" > "$CHECKER_MARKER"
}

make_fixture
make_checker_fixture
pending="$CONFIG_DIR/.transport-pending"
mkdir -m 700 "$pending"
cp "$CONFIG" "$MARKER" "$pending/"
printf '{"schema":"vless-reality-transport-1"}\n' > "$pending/transport-state.json"
touch "$pending/foreign-file"
if (uninstall_node >/dev/null 2>&1); then echo '未知恢复目录内容应受保护'; exit 1; fi
[[ -f "$CONFIG" && -f "$pending/foreign-file" ]]
rm -- "$pending/foreign-file"
stop_fails=1
if (uninstall_node >/dev/null 2>&1); then
    printf '卸载应在停止服务失败时中止\n' >&2
    exit 1
fi
[[ -f "$SERVICE" && -f "$CONFIG" && -f "$MARKER" ]]
[[ -f "$CHECKER_BIN" && -f "$CHECKER_MARKER" ]]
[[ -f "$TFO_SYSCTL" && "$(kernel_tfo_value)" == 2 ]]

stop_fails=0
uninstall_node >/dev/null
[[ ! -e "$SERVICE" && ! -e "$CONFIG" && ! -e "$MARKER" ]]
[[ ! -e "$XRAY_BIN" && ! -e "$LINK_FILE" && ! -e "$MANAGER" && ! -e "$SHORTCUT" ]]
[[ ! -e "$CHECKER_BIN" && ! -e "$CHECKER_MARKER" ]]
[[ ! -e "${LINK_FILE}.abcdef" && ! -e "$TEST_DIR/.xray-update.abcdef" ]]
[[ ! -e "$ORPHAN_DIR" ]]
[[ ! -e "$SNI_ORPHAN_DIR" && ! -e "$CLIENT_ORPHAN_DIR" ]]
[[ ! -e "$TFO_SYSCTL" && "$(kernel_tfo_value)" == 0 ]]
[[ ! -e "$CONFIG_DIR/.change-backup.abcdef" && -f "$CONFIG_DIR/foreign-file" ]]
[[ ! -e "$pending" ]]
[[ ! -e "$CONFIG_DIR/.private.abcdef" ]]
(( account_present == 0 && group_present == 0 ))
(( failed_state == 0 ))

rm -f -- "$CONFIG_DIR/foreign-file"
account_present=1
group_present=1
make_fixture
make_checker_fixture
printf 'modified\n' >> "$CHECKER_BIN"
if (uninstall_node >/dev/null 2>&1); then
    printf '程序被修改时卸载应在停止节点前中止\n' >&2
    exit 1
fi
[[ -f "$SERVICE" && -f "$CONFIG" && -f "$MARKER" \
    && -f "$CHECKER_BIN" && -f "$CHECKER_MARKER" ]]
sed -i '$d' "$CHECKER_BIN"
uninstall_node >/dev/null
[[ ! -e "$CHECKER_BIN" && ! -e "$CHECKER_MARKER" ]]

rm -f -- "$CONFIG_DIR/foreign-file"
account_present=1
group_present=1
make_fixture
rm -f -- "$CONFIG_DIR/foreign-file"
# 软件包记录：卸载前读取、随节点目录删除，并在所有文件清理完成后最后卸载软件包。
printf '%s\ninstalled jq\nrequested jq\n' "$PACKAGE_RECORD_HEADER" > "$(package_record_file)"
(
    remove_recorded_packages() {
        [[ ! -e "$CONFIG_DIR" && ! -e "$MANAGER" && ! -e "$XRAY_BIN" ]] || return 1
        printf '%s\n' "$1" > "$TEST_DIR/package-call"
    }
    uninstall_node >/dev/null
)
[[ ! -e "$CONFIG_DIR" && "$(< "$TEST_DIR/package-call")" == $'installed jq\nrequested jq' ]]
account_present=0; group_present=0

make_fixture
rm() {
    for arg in "$@"; do [[ "$arg" != "$MANAGER" ]] || return 1; done
    command rm "$@"
}
if (uninstall_node >/dev/null 2>&1); then
    printf '管理脚本删除失败时应报告失败\n' >&2
    exit 1
fi
unset -f rm
[[ -f "$MARKER" && -f "$MANAGER" ]]
uninstall_node >/dev/null
[[ ! -e "$MARKER" && ! -e "$MANAGER" ]]

printf 'VLESS + REALITY + Vision 节点管理脚本\n' > "$MANAGER"
printf '%s\n' "$SHORTCUT_TAG" > "$SHORTCUT"
uninstall_node >/dev/null
[[ ! -e "$SHORTCUT" && ! -e "$MANAGER" ]]

printf 'VLESS + REALITY + Vision 节点管理脚本\n' > "$MANAGER"
uninstall_node >/dev/null
[[ ! -e "$MANAGER" ]]
printf '%s\n' "$SHORTCUT_TAG" > "$SHORTCUT"
uninstall_node >/dev/null
[[ ! -e "$SHORTCUT" ]]

make_checker_fixture
uninstall_node >/dev/null
[[ ! -e "$CHECKER_BIN" && ! -e "$CHECKER_MARKER" ]]

printf 'foreign checker\n' > "$CHECKER_BIN"
printf 'VLESS + REALITY + Vision 节点管理脚本\n' > "$MANAGER"
uninstall_node >/dev/null
[[ -f "$CHECKER_BIN" && ! -e "$CHECKER_MARKER" ]]
rm -f -- "$CHECKER_BIN"

account_present=1
group_present=1
make_fixture
rm -f -- "$CONFIG"
[[ "$(menu_status)" == *'节点文件不完整'* ]]
uninstall_node >/dev/null
[[ ! -e "$MARKER" && ! -e "$MANAGER" && ! -e "$SHORTCUT" ]]
printf '2' > "$KERNEL_STATE"
printf '%s\n# original=0\n# applied=2\nnet.ipv4.tcp_fastopen = 2\n' "$TFO_TAG" > "$TFO_SYSCTL"
uninstall_node >/dev/null
[[ ! -e "$TFO_SYSCTL" && "$(kernel_tfo_value)" == 0 ]]

# 接入面板 / 未接入面板两种情况。
node_fixture() {
    account_present=1; group_present=1
    make_fixture; rm -f -- "$CONFIG_DIR/foreign-file"
    printf '{"inbounds":[{"protocol":"vless","streamSettings":{"realitySettings":{"privateKey":"NODEKEY"}}}]}\n' > "$CONFIG"
    # 面板 agent 留下的本节点配置副本（含相同私钥）与无关的其他文件。
    printf '{"inbounds":[{"protocol":"vless","streamSettings":{"realitySettings":{"privateKey":"NODEKEY"}}}],"stats":{}}\n' > "$CONFIG_DIR/config.json.backup"
    printf '{"privateKey":"OTHER"}\n' > "$CONFIG_DIR/other.json"
    printf 'geo' > "$TEST_DIR/geoip.dat"; printf 'geo' > "$TEST_DIR/geosite.dat"
}
AGENT_BIN="$TEST_DIR/mmw-agent"; AGENT_LOG_DIR="$TEST_DIR/mmw-agent-log"
# 情况一：已接入面板。默认（回车）退出，什么都不删。
node_fixture; agent_active=1
output="$(printf '\n' | uninstall_node 2>&1)"
[[ "$output" == *'已接入其他 Xray 管理程序'*'mmw-agent'* && "$output" == *'已取消卸载'* ]] || { printf '%s\n' "$output"; exit 1; }
[[ -f "$MARKER" && -f "$CONFIG" && -f "$SERVICE" && -f "$CONFIG_DIR/config.json.backup" ]]
# 选择 2：只卸载节点、保留 agent。含本节点私钥的副本删除；无关文件和 agent 需要的 geo 数据保留。
output="$(printf '2\n' | uninstall_node 2>&1)"
[[ ! -e "$MARKER" && ! -e "$CONFIG" && ! -e "$SERVICE" && ! -e "$CONFIG_DIR/config.json.backup" ]] || { printf '%s\n' "$output"; exit 1; }
[[ -f "$CONFIG_DIR/other.json" && -f "$TEST_DIR/geoip.dat" && -f "$TEST_DIR/geosite.dat" ]]
[[ "$output" == *'本节点配置副本'* && "$output" == *'other.json'* && "$output" == *'仍在运行'* ]] || { printf '%s\n' "$output"; exit 1; }
rm -f -- "$CONFIG_DIR/other.json"; rmdir -- "$CONFIG_DIR"
# 情况二：未接入面板（agent 已停止但文件仍在）。确认后删除 geo 数据和 agent 残留；非标准位置的 unit 路径不删。
node_fixture; agent_active=0
printf 'agent' > "$AGENT_BIN"; mkdir -p "$AGENT_LOG_DIR"; printf 'log' > "$AGENT_LOG_DIR/mmw-agent.log"
printf 'unit' > "$TEST_DIR/evil.service"; agent_unit_path="$TEST_DIR/evil.service"
output="$(uninstall_node 2>&1)"
[[ "$output" != *'已接入其他 Xray 管理程序'* ]] || { printf '%s\n' "$output"; exit 1; }
[[ ! -e "$MARKER" && ! -e "$CONFIG_DIR/config.json.backup" && ! -e "$TEST_DIR/geoip.dat" && ! -e "$TEST_DIR/geosite.dat" ]] || { printf '%s\n' "$output"; exit 1; }
[[ ! -e "$AGENT_BIN" && ! -e "$AGENT_LOG_DIR" && -f "$TEST_DIR/evil.service" && -f "$CONFIG_DIR/other.json" ]] || { printf '%s\n' "$output"; exit 1; }
rm -f -- "$CONFIG_DIR/other.json" "$TEST_DIR/evil.service"; rmdir -- "$CONFIG_DIR"
# 不确认时保留其他程序的文件。
node_fixture; rm -f -- "$CONFIG_DIR/other.json"
printf 'agent' > "$AGENT_BIN"
confirm() { [[ "$1" == *'确定卸载节点'* ]]; }
uninstall_node >/dev/null 2>&1
[[ ! -e "$MARKER" && ! -e "$CONFIG_DIR" && -f "$TEST_DIR/geoip.dat" && -f "$AGENT_BIN" ]]
confirm() { return 0; }
rm -f -- "$TEST_DIR/geoip.dat" "$TEST_DIR/geosite.dat" "$AGENT_BIN"
printf '卸载路径验证通过\n'
