#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
TEST_DIR="$(mktemp -d)"; trap 'rm -rf -- "$TEST_DIR"' EXIT
CONFIG_DIR="$TEST_DIR/config"; CONFIG="$CONFIG_DIR/config.json"; MARKER="$CONFIG_DIR/.vless-reality-owned"
LINK_FILE="$TEST_DIR/link.txt"; SELF_DIR="$TEST_DIR/no-self-state"
mkdir -p "$CONFIG_DIR"
need_root() { :; }; chown() { :; }
# 老普通节点没有 dig 时只补 dnsutils；安装失败必须在提交地址前退出。
(
    command() { if [[ "$*" == '-v dig' ]]; then return 1; fi; builtin command "$@"; }
    need_command() { :; }
    apt-get() { printf '%s\n' "$*" >> "$TEST_DIR/packages"; }
    ensure_dns_tool >/dev/null
    [[ "$(< "$TEST_DIR/packages")" == $'update\ninstall -y dnsutils' ]]
    apt-get() { return 1; }
    if (ensure_dns_tool >/dev/null 2>&1); then exit 1; fi
)
ensure_dns_tool() { :; } # 以下 DNS 回复由替身提供，无需安装系统工具。
systemctl() { printf '%s\n' "$*" >> "$TEST_DIR/service-calls"; return 1; }
PUBLIC=203.0.113.1; DNS_CASE=valid
public_ipv4() { printf '%s' "$PUBLIC"; }
self_dns_query() {
    printf ';; status: NOERROR\n'
    case "$3" in
        A)
            if [[ "$DNS_CASE" == valid ]]; then printf '%s 60 IN A %s\n' "$2" "$PUBLIC";
            else printf '%s 60 IN A 203.0.113.99\n' "$2"; fi ;;
    esac
}
# 连接地址模式不再支持切换；旧版本选定的模式（auto/ip/domain）继续沿用，addr refresh 在公网 IP 变化后更新记录与链接。
fixture() {
    NODE_MODE="$1"; ADDR_MODE="${2:-auto}"; ADDR_DOMAIN="${3:-}"; SERVER_IP=203.0.113.1; PUBLIC=203.0.113.1; DNS_CASE=valid
    PORT=443; SNI=camouflage.example.net; NODE_NAME=Address-Test
    [[ "$NODE_MODE" != self ]] || SNI=self.example.com
    PUBLIC_KEY=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB; SHORT_ID=0123456789abcdef
    TFO_ENABLED=1; CLIENT_ENCRYPTION=mlkem768x25519plus.native.0rtt.testpub; VLESS_DECRYPTION=mlkem768x25519plus.native.600s.testkey
    write_config 00000000-0000-4000-8000-000000000000 AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    write_marker; show_node >/dev/null
    config_before="$(sha256sum "$CONFIG")"
    identity_before="$(sed -n '1,3p;5,8p' "$MARKER")"
}
assert_identity() {
    [[ "$(sha256sum "$CONFIG")" == "$config_before" ]]
    [[ "$(sed -n '1,3p;5,8p' "$MARKER")" == "$identity_before" ]]
    [[ "$(< "$LINK_FILE")" == *'&sni='* && "$(< "$LINK_FILE")" == *'&flow=xtls-rprx-vision&'* ]]
    [[ "$(< "$LINK_FILE")" == *'encryption=mlkem768x25519plus.native.0rtt.testpub&'* && "$(< "$LINK_FILE")" == *'&tfo=1#'* ]]
    [[ "$(stat -c %a "$LINK_FILE")" == 600 && -z "$(find "$CONFIG_DIR" -name '.change-backup.*' -print)" ]]
    [[ ! -e "$TEST_DIR/service-calls" ]]
}
for bad in 256.0.0.1 01.2.3.4 1.2.3 1.2.3.4.5; do if valid_ipv4 "$bad"; then exit 1; fi; done

# 切换命令已移除；不带参数只显示当前地址。
fixture external
for args in ip 'domain node.example.com' 'domain'; do
    # shellcheck disable=SC2086
    output="$( (address_node $args) 2>&1)" && exit 1
    [[ "$output" == *'不再支持切换'* || "$output" == *'用法'* ]] || { printf '%s\n' "$output"; exit 1; }
done
[[ "$(address_node 2>&1)" == *'客户端连接地址：IP 203.0.113.1:443'*'addr refresh'* ]]
assert_identity

# 普通模式 IP（默认）：刷新后链接使用新 IP。
PUBLIC=203.0.113.2
[[ "$(address_node refresh 2>&1)" == *'@203.0.113.2:443?'* ]]; load_metadata
[[ "$SERVER_IP" == 203.0.113.2 && "$(< "$LINK_FILE")" == *'@203.0.113.2:443?'* ]]
[[ "$(address_node refresh 2>&1)" == *'公网 IPv4 未变化'* ]]
assert_identity
PUBLIC=999.0.0.1
old="$(sha256sum "$MARKER" "$LINK_FILE")"
if (refresh_ip >/dev/null 2>&1); then exit 1; fi
[[ "$(sha256sum "$MARKER" "$LINK_FILE")" == "$old" ]]

# 旧版本选定的连接域名：刷新保留域名，DNS 未指向新 IP 时拒绝。
fixture external domain node.example.com
[[ "$(client_address)" == node.example.com && "$(< "$LINK_FILE")" == *'@node.example.com:443?'*'&sni=camouflage.example.net&'* ]]
PUBLIC=203.0.113.3
refresh_ip >/dev/null; load_metadata
[[ "$(client_address)" == node.example.com && "$SERVER_IP" == "$PUBLIC" ]]
assert_identity
DNS_CASE=wrong; PUBLIC=203.0.113.4
old="$(sha256sum "$MARKER" "$LINK_FILE")"
if (refresh_ip >/dev/null 2>&1); then exit 1; fi
[[ "$(sha256sum "$MARKER" "$LINK_FILE")" == "$old" ]]

# 自有域名：默认用域名连接；旧版本改为 IP 的节点刷新后用新 IP，SNI 不变；DNS 未更新时只警告。
fixture self
[[ "$(client_address)" == self.example.com ]]
PUBLIC=203.0.113.5
refresh_ip >/dev/null; load_metadata
[[ "$SERVER_IP" == "$PUBLIC" && "$(client_address)" == self.example.com ]]
security_link_check; assert_identity
fixture self ip
[[ "$(< "$LINK_FILE")" == *'@203.0.113.1:443?'* && "$(< "$LINK_FILE")" == *'&sni=self.example.com&'* ]]
DNS_CASE=wrong; PUBLIC=203.0.113.6
[[ "$(refresh_ip 2>&1)" == *'自有域名解析未通过检查'* ]]; load_metadata
[[ "$ADDR_MODE" == ip && "$(< "$LINK_FILE")" == *'@203.0.113.6:443?'* && "$(< "$LINK_FILE")" == *'&sni=self.example.com&'* ]]
DNS_CASE=valid
security_link_check; assert_identity

# 保存失败恢复两个文件；链接原先不存在时也恢复不存在，服务配置不受影响。
old="$(sha256sum "$MARKER" "$LINK_FILE")"
PUBLIC=203.0.113.7
chown() { return 1; }
if (refresh_ip >/dev/null 2>&1); then exit 1; fi
chown() { :; }
[[ "$(sha256sum "$MARKER" "$LINK_FILE")" == "$old" ]]
mv() {
    if [[ "${@: -1}" == "$LINK_FILE" && "${@: -2:1}" == "$LINK_FILE".?????? ]]; then return 1; fi
    command mv "$@"
}
if (refresh_ip >/dev/null 2>&1); then exit 1; fi
[[ "$(sha256sum "$MARKER" "$LINK_FILE")" == "$old" ]]
rm "$LINK_FILE"
if (refresh_ip >/dev/null 2>&1); then exit 1; fi
[[ ! -e "$LINK_FILE" ]]
unset -f mv
show_node >/dev/null; assert_identity

# 连恢复也失败时保留唯一备份并报错，不能假称恢复成功或删除旧链接。
mv() {
    if [[ "${@: -1}" == "$LINK_FILE" && "${@: -2:1}" == "$LINK_FILE".?????? ]]; then return 1; fi
    if [[ "${@: -1}" == "$MARKER" && "${@: -2:1}" == */.change-backup.*/.vless-reality-owned ]]; then return 1; fi
    command mv "$@"
}
if (refresh_ip > "$TEST_DIR/rollback.log" 2>&1); then exit 1; fi
[[ "$(< "$TEST_DIR/rollback.log")" == *'回滚失败，保留备份'* ]]
backup="$(find "$CONFIG_DIR" -maxdepth 1 -type d -name '.change-backup.*')"
[[ -f "$backup/.vless-reality-owned" && -f "$backup/link.txt" ]]
unset -f mv
cp -a "$backup/.vless-reality-owned" "$MARKER"; cp -a "$backup/link.txt" "$LINK_FILE"; rm -rf "$backup"
[[ "$(sha256sum "$MARKER" "$LINK_FILE")" == "$old" ]]
load_metadata; assert_identity

# 刷新等待其他管理操作完成后重读元数据，不能覆盖并发写入的新记录。
fixture external
(
    exec 9< "$CONFIG_DIR"; flock -x 9
    touch "$TEST_DIR/locked"
    sleep 0.5
    NODE_NAME=Concurrent-Update; write_marker
) & holder=$!
for attempt in {1..50}; do [[ ! -f "$TEST_DIR/locked" ]] || break; sleep 0.02; done
[[ -f "$TEST_DIR/locked" ]]
(show_node >/dev/null; touch "$TEST_DIR/read-finished") & reader=$!
sleep 0.05
[[ ! -e "$TEST_DIR/read-finished" ]]
PUBLIC=203.0.113.8
refresh_ip >/dev/null
wait "$holder"; wait "$reader"
load_metadata
[[ "$NODE_NAME" == Concurrent-Update && "$SERVER_IP" == 203.0.113.8 ]]
[[ "$(< "$LINK_FILE")" == *'@203.0.113.8:443?'* ]]
[[ "$(sha256sum "$CONFIG")" == "$config_before" && ! -e "$TEST_DIR/service-calls" ]]

# 等待锁期间节点被卸载/重新建立时，旧操作不能应用到新目录。
fixture external
old_link="$(sha256sum "$LINK_FILE")"
(
    exec 9< "$CONFIG_DIR"; flock -x 9
    touch "$TEST_DIR/replace-locked"; sleep 0.4
    mv "$CONFIG_DIR" "$TEST_DIR/previous-config"; mkdir "$CONFIG_DIR"
    cp -a "$TEST_DIR/previous-config/.vless-reality-owned" "$TEST_DIR/previous-config/config.json" "$CONFIG_DIR/"
    NODE_NAME=New-Node; write_marker
) & holder=$!
for attempt in {1..50}; do [[ ! -f "$TEST_DIR/replace-locked" ]] || break; sleep 0.02; done
[[ -f "$TEST_DIR/replace-locked" ]]
PUBLIC=203.0.113.9
if (refresh_ip >/dev/null 2>&1); then exit 1; fi
wait "$holder"; load_metadata
[[ "$NODE_NAME" == New-Node && "$SERVER_IP" == 203.0.113.1 && "$(sha256sum "$LINK_FILE")" == "$old_link" ]]

# 常规管理重新生成链接时也必须保留旧版本选定的地址，而不是退回各模式的默认值。
config_ok() { return 0; }
address_xray() { [[ "$1" == uuid ]] && printf '11111111-1111-4111-8111-111111111111\n'; }
XRAY_BIN=address_xray
generate_reality_keys() { printf '%s\n' AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC; }
for node_mode in external self; do
    if [[ "$node_mode" == external ]]; then fixture external domain node.example.com; else fixture self ip; fi
    chosen_address="$(client_address)"
    (change_uuid >/dev/null); load_metadata
    [[ "$(client_address)" == "$chosen_address" && "$(< "$LINK_FILE")" == *"@$chosen_address:443?"* ]]
    (rotate_keys >/dev/null); load_metadata
    [[ "$(client_address)" == "$chosen_address" && "$PUBLIC_KEY" == CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC ]]
done
printf '连接地址：旧模式沿用、刷新公网 IP、切换命令拒绝、DNS/IPv4 校验、回滚与并发保护通过\n'
