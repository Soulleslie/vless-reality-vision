#!/usr/bin/env bash
# 传输切换已移除：已有 XHTTP 节点的链接/状态/UUID 管理兼容，以及旧版本中断切换的恢复。
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
TEST_DIR="$(mktemp -d)"
trap 'rm -rf -- "$TEST_DIR"' EXIT
CONFIG_DIR="$TEST_DIR/xray"; CONFIG="$CONFIG_DIR/config.json"; MARKER="$CONFIG_DIR/.vless-reality-owned"
SELF_DIR="$TEST_DIR/self"; LINK_FILE="$TEST_DIR/link.txt"
mkdir -p "$CONFIG_DIR"
need_root() { :; }
chown() { :; }
XRAY_BIN="$TEST_DIR/xray-bin"
cat > "$XRAY_BIN" <<'XRAY'
#!/bin/sh
[ "$1" = uuid ] || exit 1
printf '11111111-1111-4111-8111-111111111111\n'
XRAY
chmod 700 "$XRAY_BIN"
PORT=24443; SNI=www.example.com; SERVER_IP=203.0.113.1; NODE_NAME=Legacy
SHORT_ID=0123456789abcdef; PUBLIC_KEY=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB; TFO_ENABLED=1
uuid=22222222-2222-4222-8222-222222222222
write_config "$uuid" AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
write_marker; sed -i '7,$d' "$MARKER"  # Release 1.x marker.
show_node >/dev/null
hash_before="$(sha256sum "$CONFIG" "$MARKER" "$LINK_FILE")"
snapshot="$(jq -S . "$CONFIG" | sha256sum)"
link_before="$(< "$LINK_FILE")"
FAIL_STAGE=none; ACTIVE=1
config_ok() { [[ "$FAIL_STAGE" != config || "$#" == 0 ]]; }
systemctl() {
    case "$1" in
        is-active) [[ "$ACTIVE" == 1 ]] ;;
        restart)
            printf '%s\n' "$(config_transport)" >> "$TEST_DIR/restarts"
            [[ "$FAIL_STAGE" != restart ]] || [[ "$(config_transport)" != xhttp ]] ;;
        *) return 1 ;;
    esac
}
wait_service() { [[ "$FAIL_STAGE" != listen || "$(config_transport)" != xhttp ]]; }
# transport_record 已从脚本移除（不再产生新的传输切换）；测试用它构造旧版本留下的恢复记录。
transport_record() {
    local dir="$1" active="$2" next_marker="$3" old_cfg new_cfg old_marker new_marker
    old_cfg="$(transport_digest "$dir/config.json")" && new_cfg="$(transport_digest "$dir/transport.json")" \
        && old_marker="$(transport_digest "$dir/.vless-reality-owned")" && new_marker="$(transport_digest "$next_marker")" || return 1
    jq -n --arg old_cfg "$old_cfg" --arg new_cfg "$new_cfg" --arg old_marker "$old_marker" --arg new_marker "$new_marker" --argjson active "$active" \
        '{schema:"vless-reality-transport-1",old_cfg:$old_cfg,new_cfg:$new_cfg,old_marker:$old_marker,new_marker:$new_marker,active:$active}' \
        > "$dir/transport-state.json"
}
# 模拟旧版本把已有节点切换为 XHTTP 后的配置（本版本不再提供切换）。
to_xhttp() {
    jq --arg path "$1" '.inbounds[0] |= (.streamSettings.network="xhttp" | .streamSettings.xhttpSettings={path:$path,mode:"auto"} | del(.settings.clients[].flow))' \
        "$CONFIG" > "$2"
}
# 模拟旧版本的传输切换在发布新配置后被强制中断（SIGKILL）：留下恢复记录。
make_pending() {
    local dir="$TEST_DIR/pending-src" marker_next
    rm -rf -- "$dir"; mkdir -m 700 "$dir"
    cp -a "$CONFIG" "$dir/config.json"; cp -a "$MARKER" "$dir/.vless-reality-owned"; cp -a "$LINK_FILE" "$dir/link.txt"
    to_xhttp /0123456789abcdef01234567 "$dir/transport.json"
    # 旧版本把下一份安装记录写到暂存位置：先写入后移走，再放回原记录。
    marker_next="$dir/marker.next"; cp -a "$MARKER" "$dir/marker.keep"
    XHTTP_PATH=/0123456789abcdef01234567; write_marker; XHTTP_PATH=''
    command mv -f "$MARKER" "$marker_next"; command mv -f "$dir/marker.keep" "$MARKER"
    transport_record "$dir" "$ACTIVE" "$marker_next"
    cp -a "$dir/transport.json" "$CONFIG"
    # 第二种中断点：新的安装记录与链接也已写入。
    if [[ "$1" == link ]]; then cp -a "$marker_next" "$MARKER"; show_node >/dev/null; fi
    command mv -T -- "$dir" "$CONFIG_DIR/.transport-pending"
}
for stage in config link; do
    make_pending "$stage"
    [[ "$(config_transport)" == xhttp ]] && transport_pending
    if [[ "$stage" == config ]]; then [[ "$(< "$LINK_FILE")" == "$link_before" ]]; else [[ "$(< "$LINK_FILE")" == *'&type=xhttp&'* ]]; fi
    rc=0; transport_command status >/dev/null 2>&1 || rc=$?; [[ "$rc" == 3 ]]
    rc=0; show_node >/dev/null 2>&1 || rc=$?; [[ "$rc" == 3 ]]
    rc=0; (change_uuid >/dev/null 2>&1) || rc=$?; [[ "$rc" == 3 ]]
    # 不覆盖中断后管理员手工写入的配置。
    cp "$CONFIG" "$TEST_DIR/interrupted.json"
    printf '\n' >> "$CONFIG"
    if transport_recover >/dev/null 2>&1; then echo '不应覆盖手改配置'; exit 1; fi
    transport_pending
    cp "$TEST_DIR/interrupted.json" "$CONFIG"
    transport_recover >/dev/null
    [[ "$(sha256sum "$CONFIG" "$MARKER" "$LINK_FILE")" == "$hash_before" ]]
    if transport_pending; then echo '恢复后不应还有挂起记录'; exit 1; fi
    [[ -z "$(find "$CONFIG_DIR" -mindepth 1 -name '.change-backup.*')" ]]
done

# 已有 XHTTP 节点：链接、状态与 UUID 管理照常；传输切换命令已移除。
path=/0123456789abcdef01234567
to_xhttp "$path" "$TEST_DIR/xhttp.json" && cp "$TEST_DIR/xhttp.json" "$CONFIG"
show_node >/dev/null
[[ "$(< "$LINK_FILE")" == "vless://$uuid@203.0.113.1:24443?"*"&type=xhttp&path=%2F${path#/}&mode=auto&tfo=1#"* ]]
[[ "$(< "$LINK_FILE")" != *'&flow='* && "$(stat -c %a "$LINK_FILE")" == 600 ]]
[[ "$(transport_command status)" == *"XHTTP + REALITY"*"$path"* ]]
[[ "$(transport_command 2>&1)" == *"XHTTP + REALITY"* ]]
for action in xhttp tcp; do
    output="$( (transport_command "$action") 2>&1)" && exit 1
    [[ "$output" == *'不再支持切换'* ]] || { printf '%s\n' "$output"; exit 1; }
done
[[ "$(config_transport)" == xhttp ]]
# v2.5.0 已运行 XHTTP 但记录里尚无 Path：沿用配置中的 Path。
first_xhttp_link="$(< "$LINK_FILE")"
sed -i '11,$d' "$MARKER"
show_node >/dev/null; [[ "$(< "$LINK_FILE")" == "$first_xhttp_link" ]]
ACTIVE=0
(change_uuid >/dev/null)
[[ "$(config_uuid)" == 11111111-1111-4111-8111-111111111111 && "$(< "$LINK_FILE")" == *'&type=xhttp&'* ]]
for removed in transport_apply transport_probe_https; do
    if declare -F "$removed" >/dev/null; then echo "应已移除：$removed"; exit 1; fi
done
printf '旧记录兼容、已有 XHTTP 节点管理、切换命令拒绝与旧版本中断切换的恢复通过\n'
