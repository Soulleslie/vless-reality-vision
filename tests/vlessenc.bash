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
generate_vless_encryption_pair() {
    local mode="${1:-native}"
    valid_vlessenc_mode "$mode" || return 1
    printf '%s\n%s\n' "mlkem768x25519plus.$mode.600s.ABCdef0123_-" \
        "mlkem768x25519plus.$mode.0rtt.XYZabc4567_-"
}
write_marker
[[ "$(sed -n '7p' "$MARKER")" == none ]]
vlessenc_apply on >/dev/null
[[ "$(jq -r '.inbounds[0].settings.decryption' "$CONFIG")" == mlkem768x25519plus.native.600s.* ]]
[[ "$(sed -n '7p' "$MARKER")" == mlkem768x25519plus.native.0rtt.* ]]
vlessenc_apply on xorpub >/dev/null
[[ "$(jq -r '.inbounds[0].settings.decryption' "$CONFIG")" == mlkem768x25519plus.xorpub.600s.* ]]
[[ "$(sed -n '7p' "$MARKER")" == mlkem768x25519plus.xorpub.0rtt.* ]]
vlessenc_apply on random >/dev/null
[[ "$(jq -r '.inbounds[0].settings.decryption' "$CONFIG")" == mlkem768x25519plus.random.600s.* ]]
[[ "$(sed -n '7p' "$MARKER")" == mlkem768x25519plus.random.0rtt.* ]]
vlessenc_apply on >/dev/null
[[ "$(jq -r '.inbounds[0].settings.decryption' "$CONFIG")" == mlkem768x25519plus.random.600s.* ]]
if (vlessenc_apply on invalid >/dev/null 2>&1); then
    printf '无效模式不应被接受\n' >&2
    exit 1
fi
vlessenc_apply on xorpub >/dev/null
config_ok() { return 1; }
if (vlessenc_apply on random >/dev/null 2>&1); then
    printf '模式切换失败时应回滚\n' >&2
    exit 1
fi
[[ "$(jq -r '.inbounds[0].settings.decryption' "$CONFIG")" == mlkem768x25519plus.xorpub.600s.* ]]
[[ "$(sed -n '7p' "$MARKER")" == mlkem768x25519plus.xorpub.0rtt.* ]]
config_ok() { :; }
vlessenc_apply off >/dev/null
[[ "$(jq -r '.inbounds[0].settings.decryption' "$CONFIG")" == none ]]
[[ "$(sed -n '7p' "$MARKER")" == none ]]
config_ok() { return 1; }
if (vlessenc_apply on >/dev/null 2>&1); then
    printf '配置失败时切换应回滚\n' >&2
    exit 1
fi
[[ "$(jq -r '.inbounds[0].settings.decryption' "$CONFIG")" == none ]]
[[ "$(sed -n '7p' "$MARKER")" == none ]]
config_ok() { :; }
show_node() { return 1; }
if (vlessenc_apply on >/dev/null 2>&1); then
    printf '链接保存失败时切换应回滚\n' >&2
    exit 1
fi
[[ "$(jq -r '.inbounds[0].settings.decryption' "$CONFIG")" == none ]]
[[ "$(sed -n '7p' "$MARKER")" == none ]]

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
printf 'VLESS Encryption 切换及回滚通过\n'
