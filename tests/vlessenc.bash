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
mkdir -p "$CONFIG_DIR"
PORT=443
SNI=example.com
NODE_NAME=Reality-Test
SERVER_IP=203.0.113.1
PUBLIC_KEY=test-public-key
SHORT_ID=0123456789abcdef
CLIENT_ENCRYPTION=none
printf '{"inbounds":[{"protocol":"vless","settings":{"decryption":"none"}}]}\n' > "$CONFIG"
need_root() { :; }
chown() { :; }
systemctl() { return 1; }
config_ok() { :; }
show_node() { :; }
# VLESS Encryption 开关已移除：只保留对已有节点参数的识别（status 显示与安装记录校验）。
write_marker
[[ "$(sed -n '7p' "$MARKER")" == none ]]
for removed in vlessenc_node vlessenc_apply generate_vless_encryption_pair show_vlessenc_modes valid_vlessenc_mode; do
    if declare -F "$removed" >/dev/null; then echo "应已移除：$removed"; exit 1; fi
done
[[ "$(vlessenc_pair_mode mlkem768x25519plus.random.600s.KEY mlkem768x25519plus.random.0rtt.KEY)" == random ]]
# 带填充段与票据时间范围的合法写法（面板会写入）：识别为对应模式，不误报不一致；模式不同或格式错误仍拒绝。
padded_server='mlkem768x25519plus.native.600s.100-111-1111.75-0-111.50-0-3333.SERVERkey_-1'
[[ "$(vlessenc_pair_mode "$padded_server" 'mlkem768x25519plus.native.0rtt.CLIENTkey_-1')" == native ]]
[[ "$(vlessenc_pair_mode 'mlkem768x25519plus.xorpub.300-600s.KEY' 'mlkem768x25519plus.xorpub.1rtt.100-111-1111.KEY')" == xorpub ]]
for pair in "$padded_server mlkem768x25519plus.random.0rtt.KEY" 'mlkem768x25519plus.native.600s mlkem768x25519plus.native.0rtt.KEY' \
    'mlkem768x25519plus.native.600x.KEY mlkem768x25519plus.native.0rtt.KEY' 'mlkem768x25519plus.native.600s.KEY mlkem768x25519plus.native.2rtt.KEY' \
    'mlkem768x25519plus.native.600s.KEY none'; do
    # shellcheck disable=SC2086
    if vlessenc_pair_mode $pair >/dev/null; then echo "应拒绝：$pair"; exit 1; fi
done
# 安装记录接受带填充段的客户端参数。
CLIENT_ENCRYPTION='mlkem768x25519plus.native.0rtt.100-111-1111.CLIENTkey_-1'; NODE_MODE=external; ADDR_MODE=auto; ADDR_DOMAIN=''
write_marker; load_metadata
[[ "$CLIENT_ENCRYPTION" == 'mlkem768x25519plus.native.0rtt.100-111-1111.CLIENTkey_-1' ]]
printf '已有节点的 VLESS Encryption 参数识别通过\n'
