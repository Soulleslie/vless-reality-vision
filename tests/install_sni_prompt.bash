#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "${1:-}" == --child ]]; then
    # shellcheck source=/dev/null
    source <(sed '$d' "$ROOT/install.sh")
    APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
    need_root() { :; }
    check_install_eligibility() { :; }
    choose_port() { PORT=443; }
    port_free() { :; }
    ensure_dependencies() { :; }
    confirm() { say "$1"; return 1; }
    install_node
    exit 0
fi

command -v script >/dev/null 2>&1 || { printf '缺少 script 命令\n' >&2; exit 1; }
# 交互安装：伪装域名必须手动填写（空输入会再次询问）；不再询问 TFO 与 VLESS Encryption。
printf -v child_command 'bash %q --child' "$ROOT/tests/install_sni_prompt.bash"
output="$(printf '\nWWW.Example.COM\n\n' | script -q -e -c "$child_command" /dev/null)"
prompts="$(grep -o 'REALITY 伪装域名（须支持 TLS 1.3' <<< "$output" | wc -l)"
[[ "$prompts" == 2 ]] || { printf '%s\n' "$output"; exit 1; }
[[ "$output" == *'SNI： www.example.com:443'* && "$output" != *'自动优选'* && "$output" != *'实测延迟'* ]] || { printf '%s\n' "$output"; exit 1; }
[[ "$output" != *'TCP Fast Open'* && "$output" != *'TFO'* && "$output" != *'VLESS Encryption'* ]] || { printf '%s\n' "$output"; exit 1; }
[[ "$output" == *'开始安装？'* && "$output" == *'已取消安装'* ]]

# 命令行：只接受 端口 伪装域名 名称；旧的 TFO/加密参数与 auto 被拒绝。
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history
need_root() { :; }; check_install_eligibility() { :; }; port_free() { :; }; finish_install() { :; }
output="$( (install_node 443 www.example.com Test off off) 2>&1 )" && exit 1
[[ "$output" == *'用法'*'install [端口] [伪装域名] [节点名称]'* ]] || { printf '%s\n' "$output"; exit 1; }
output="$( (install_node 443 auto Test </dev/null) 2>&1 )" || true
[[ "$output" != *'实测延迟'* ]]
output="$( (install_node 443 '' Test </dev/null) 2>&1 )" && exit 1
[[ "$output" == *'非交互运行时，请指定伪装域名'* ]] || { printf '%s\n' "$output"; exit 1; }
output="$( (install_self node.example.com http admin@example.com Test off) 2>&1 )" && exit 1
[[ "$output" == *'用法：install-self [域名] [cloudflare|http] [邮箱] [名称]'* ]] || { printf '%s\n' "$output"; exit 1; }
printf '安装输入：伪装域名必填、无 TFO/加密询问与参数验证通过\n'
