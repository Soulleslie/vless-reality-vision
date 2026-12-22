#!/usr/bin/env bash
# 用法：bash tests/integration/nginx_gate.bash allow|refuse
# 在测试容器内用系统真实的 Nginx / dpkg / apt-cache 验证自有域名模式的版本拦截：
# allow  —— 系统 Nginx ≥ 1.19.4（Debian 12/13、Ubuntu 24.04），允许继续；
# refuse —— 系统 Nginx 为 1.18（Ubuntu 22.04 等），在询问域名前停止且不做任何修改。
set -Eeuo pipefail
expect="${1:?请指定 allow 或 refuse}"
[[ "$expect" == allow || "$expect" == refuse ]] || { printf '参数只能为 allow 或 refuse\n' >&2; exit 2; }
[[ $EUID == 0 ]] || { printf '请在测试容器中以 root 运行\n' >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
TEST_DIR="$(mktemp -d)"; trap 'rm -rf -- "$TEST_DIR"' EXIT

installed="$(dpkg-query -W -f='${Version}' nginx)"
installed="${installed#*:}"
upstream="$(nginx -v 2>&1 | sed -n 's|.*nginx/\([0-9][0-9.]*\).*|\1|p')"
[[ -n "$installed" && -n "$upstream" && "$installed" == "$upstream"* ]]

# 已安装 Nginx：读取 nginx -v。
[[ "$(self_nginx_known_version)" == "$upstream" ]]
# 尚未安装 Nginx（nginx 不在 PATH）：读取软件源候选版本，并去掉 epoch。
[[ "$(PATH=/usr/bin:/bin; self_nginx_known_version)" == "$installed" ]]

if [[ "$expect" == allow ]]; then
    dpkg --compare-versions "$upstream" ge "$SELF_NGINX_MIN"
    (self_nginx_version_gate)
    (PATH=/usr/bin:/bin; self_nginx_version_gate)
    printf '真实 Nginx %s 版本检查：允许自有域名模式\n' "$upstream"
    exit 0
fi

dpkg --compare-versions "$upstream" lt "$SELF_NGINX_MIN"
self_prompt_domain() { touch "$TEST_DIR/prompted"; return 1; }
install_node() { touch "$TEST_DIR/deployed"; }
snapshot() {
    find /etc/nginx /etc/systemd/system /etc/letsencrypt /usr/local/etc /usr/local/bin /var/www \
        -xdev \( -type f -o -type l -o -type d \) -printf '%p %y %m %s %T@\n' 2>/dev/null | LC_ALL=C sort
}
snapshot > "$TEST_DIR/before"
for path_mode in installed candidate; do
    path="$PATH"; [[ "$path_mode" == installed ]] || path=/usr/bin:/bin
    # 交互入口：不询问域名。
    rc=0; output="$(PATH="$path" install_self 2>&1 </dev/null)" || rc=$?
    [[ "$rc" != 0 && "$output" == *"Nginx ≥ $SELF_NGINX_MIN"*'未做任何修改'* ]]
    # 无人值守入口：同样在部署前停止。
    rc=0; output="$(PATH="$path" install_self node.example.test http admin@example.test 2>&1 </dev/null)" || rc=$?
    [[ "$rc" != 0 && "$output" == *"Nginx ≥ $SELF_NGINX_MIN"*'未做任何修改'* ]]
done
[[ ! -e "$TEST_DIR/prompted" && ! -e "$TEST_DIR/deployed" ]]
snapshot > "$TEST_DIR/after"
cmp -s "$TEST_DIR/before" "$TEST_DIR/after" || { diff "$TEST_DIR/before" "$TEST_DIR/after" >&2 || true; exit 1; }
[[ ! -e "$MARKER" && ! -e "$CONFIG_DIR" ]]
printf '真实 Nginx %s 版本拦截：询问域名前停止、系统未改动\n' "$upstream"
