# VLESS + REALITY + Vision 节点管理脚本

这是参照 [Soulleslie/anytls-](https://github.com/Soulleslie/anytls-) 的交互和运维思路编写的 Xray-core 管理脚本，用于在 Debian/Ubuntu VPS 上安装 **VLESS + REALITY + XTLS Vision**。

普通模式不要求自有域名或申请证书，也无需开放 TCP 80；安装时选择支持 TLS 1.3 的第三方伪装域名。自有域名模式会额外部署 Nginx 和 Let’s Encrypt 证书，将普通 HTTPS 请求回落到自己的本地网站。

## 功能

- 从 `XTLS/Xray-core` 官方 GitHub Release 获取最新稳定版
- 使用 GitHub Release 的 SHA-256 digest 校验安装包
- 支持 `amd64` 和 `arm64` 的 Debian/Ubuntu
- 安装前检测现有 Xray 文件和服务，不覆盖已有配置
- 自动生成 UUID、X25519 密钥和 Short ID
- 自动比较候选伪装域名的 TLS 1.3 握手耗时，选择可用且较快的 SNI
- 可单独查看当前 VPS 实测延迟最低的候选域名，不修改节点
- 输出标准 `vless://` 客户端导入链接
- 中文菜单管理启动、停止、重启、日志和状态
- 修改端口、SNI、UUID、REALITY 密钥和节点名称
- 两种模式均可切换客户端连接地址为 IP / 自己的域名，保留 SNI 和认证参数，无需重启服务
- 可选开启 TCP Fast Open，并在菜单或命令行切换
- 可选开启 VLESS Encryption；生成成对参数并更新客户端导入链接
- 已有节点可在 TCP + Vision 和 XHTTP 之间切换，两种传输均使用 VLESS + REALITY
- 自有域名模式：Nginx 本机 HTTPS 网站、Let’s Encrypt 证书与隔离自动续期
- 安全更换 Cloudflare API Token：隐藏输入、全新 DNS-01 验证、原续期测试和失败回滚
- 自有域名新安装随机生成六种布局之一的静态网页，配色、文案和图形组合后保存，后续访问保持稳定
- 已有自有域名节点可单独更换随机网页，保留节点信息、链接和证书，不重启服务
- 自有域名安全检查：SNI/Host 严格匹配、实际认证拒绝测试、DNS 变化与 CAA 检查
- 节点可交给面板（如妙妙屋 mmw-agent 的内联 Xray）托管，并可随时收回
- 升级失败、配置修改失败和首次安装失败时回滚
- 卸载时只清理本脚本拥有的文件，并移除本脚本安装的软件包（Nginx、Certbot、jq 等及其依赖），恢复到安装前的软件包状态

## 安装前准备（普通模式）

1. 使用带公网 IPv4 的 Debian 或 Ubuntu VPS，以 root 身份执行。
2. 在云服务商安全组中放行准备使用的 TCP 端口。若使用系统防火墙，也需放行该端口。
3. 选择端口时直接回车使用 TCP 443；若已占用，脚本会提示重新输入其他端口（例如 8443）。
4. 安装时伪装域名直接回车，会立即测速并显示实测延迟最低的域名，然后再提示输入节点名称；也可以手动输入一个支持 TLS 1.3 的域名。自动优选从脚本内的 68 个候选域名并发初筛，跳过证书或 TLS 1.3 验证失败的站点，再复测全部通过初筛的域名，选两次握手平均耗时最低的站点。这个耗时是 **VPS 到伪装站点** 的耗时，不是客户端到 VPS 的延迟。若候选全部不可用，请手动指定域名。
5. 选择是否开启 TCP Fast Open 和 VLESS Encryption；两者直接回车都默认关闭。开启 VLESS Encryption 后可选择 `native`、`xorpub`、`random`，直接回车默认 `native`。安装后可分别通过菜单第 16、17 项切换。

## 两种安装模式

- **普通 REALITY**：菜单 1 或原命令 `install`，第三方 SNI、任意空闲 TCP 端口、自动优选行为保持兼容，不安装 Nginx/Certbot。
- **自有域名 REALITY（偷自己）**：菜单 2 或 `install-self`。默认 Address、SNI、证书域名相同；可在安装后将客户端 Address 切换为 VPS 公网 IP，SNI 和证书域名仍匹配。Xray 在 `0.0.0.0:443` 接入，REALITY target 固定为 `127.0.0.1:8443`，普通 HTTPS 请求回落到本机静态 Nginx 网站。此模式不允许修改节点端口，也不允许 `sni auto` 切到第三方域名。

自有域名的所有功能都内嵌在 `install.sh`；不需要下载额外管理模块。建议使用 Debian 12/13、Ubuntu 24.04 或更新的受支持版本，Nginx 至少 1.19.4（未知 SNI 拒绝功能），curl 必须包含 HTTP2。Ubuntu 20.04/22.04 与 Debian 11 软件源的 Nginx 为 1.18，选择自有域名模式时会在询问域名前直接提示并停止（不做任何修改），不自动添加第三方软件源；这些系统仍可安装普通 REALITY（菜单 1）。

## 一键安装

使用下面的方式下载并运行。不要使用 `curl | bash`，因为脚本需要从终端读取安装参数，并会作为管理脚本保留在 VPS 上。

```bash
wget -O /root/vless-reality-setup.sh https://raw.githubusercontent.com/Soulleslie/vless-reality-vision/main/install.sh && chmod +x /root/vless-reality-setup.sh && /root/vless-reality-setup.sh
```

部署和加固在同一个脚本中，无需另外安装防护程序。安装和更新请始终使用上面的 `main` 地址；早期开发分支（如 `feat/self-domain-security`，停留在 v2.1.0）缺少之后的功能和修复，不要用于安装。完整验证与未实测项目见 [安全审查与测试报告](docs/SELF_DOMAIN_SECURITY_REPORT.md) 和 [基础部署测试报告](docs/SELF_DOMAIN_TEST_REPORT.md)。

使用 curl：

```bash
curl -fL -o /root/vless-reality-setup.sh https://raw.githubusercontent.com/Soulleslie/vless-reality-vision/main/install.sh && chmod +x /root/vless-reality-setup.sh && /root/vless-reality-setup.sh
```

脚本安装完成后会创建快捷命令：

```bash
vless-reality
```

## 已有节点如何更新

GitHub 更新不会自动修改 VPS 上已运行的节点。原来通过本项目旧命令安装的普通节点可继续使用，无需卸载或重新导入链接。

管理脚本为 v2.7.0 或更新版本时，直接运行（或选择菜单 **30**）：

```bash
vless-reality self-update
```

它从 `main` 分支下载脚本，检查语法、项目标识和版本号并确认新脚本能正常启动后，再原子替换；不会降级到更低版本，任何一步失败都保留原脚本。

v2.6.0 及更早版本没有 `self-update`，以 root 身份用下面的命令更新一次即可：

```bash
(
    set -e
    vless_update_file="$(mktemp /root/.vless-reality-setup.XXXXXX)"
    trap 'rm -f -- "$vless_update_file"' EXIT
    curl -fL --connect-timeout 10 --max-time 60 -o "$vless_update_file" https://raw.githubusercontent.com/Soulleslie/vless-reality-vision/main/install.sh
    bash -n "$vless_update_file"
    chmod 700 "$vless_update_file"
    mv -f -- "$vless_update_file" /root/vless-reality-setup.sh
    /root/vless-reality-setup.sh status
)
```

先下载并检查语法，再原子替换；下载失败时保留旧管理脚本，临时文件在退出时清理。此操作只替换管理脚本并查询状态，不重启 Xray，不修改 UUID、REALITY 密钥、端口、SNI、TFO、Encryption 或现有链接，也不会自动安装 Nginx/Certbot。已有自有域名节点的网页同样保持原样，不会因更新脚本而自动换版。

如需升级 Xray 核心，另行执行 `vless-reality update`；升级在 systemd 后台任务中验证、替换和重启，SSH 断开后仍会完成或恢复旧版本，建议仍使用直连 SSH。新版 Xray 有兼容问题时，可用 `vless-reality update v26.1.18` 这样的命令切换到指定的正式稳定版（可回退，[版本列表](https://github.com/XTLS/Xray-core/releases)）；替换前会先用目标版本校验当前配置，不兼容（例如该版本不支持 XHTTP 或 VLESS Encryption）时不会替换。菜单 **13** 回车仍升级到最新稳定版，也可输入版本号。已有 v2.0 自有域名节点更新脚本后，继续执行下方的 `security-apply` 和 `security-check`。

要给已有自有域名节点换随机网页，更新管理脚本后选择菜单 **27**，或执行 `vless-reality website-random`。这是明确的单独操作，更新脚本本身不会换网页，不需要卸载、重新安装或重新导入节点。

普通模式不会在更新脚本时自动变成自有域名模式。只有决定切换时，先准备 DNS、保存需要的节点信息，再卸载原节点并选择菜单 2 重新部署；新安装会生成新的认证参数，需要重新导入链接。已有节点会阻止直接覆盖安装。

交互菜单编号连续为 **1–30**，`00` 退出。**26** 卸载，**27** 更换随机网页，**28** 更换 Cloudflare API Token，**29** 切换节点传输，**30** 更新管理脚本。第 **23** 项为面板托管（交给面板 / 收回管理），第 **24** 项为「更新 Nginx 安全配置（原安全模板）」，第 18 项为网站管理（状态 / 网页模式 / 回落限流）。命令行只接受命名命令（如 `install-self`、`show`、`transport`、`uninstall`），不再接受旧版本的数字参数。

各版本的变更见 [CHANGELOG.md](CHANGELOG.md)。

## 执行速度

只调整内部调度，所有功能、安全校验（TLS/证书、官方 SHA-256、实际 VLESS 握手、`renew --dry-run`、Cloudflare DNS 传播等待）和超时保持不变：

- 同一执行链 5 分钟内复用已成功的 `apt-get update`；过期或失败时重新刷新，不跳过软件包安装。
- 两个公共 DNS 解析器并发检查，每次重新查询，不缓存 DNS/IP 结果。
- SNI 优选最多 16 个并发，完成一个补充一个（Bash 5.1 以前按批等待）；68 个候选和两次握手平均耗时的排序规则不变。
- 自有域名网页只在安装或手动更换时用本地 Python 标准库生成一次（约 50 ms、4–5 KB），之后由 Nginx 直接返回静态文件；不调用在线服务，不新增依赖。

固定延迟替身对照中 DNS 和 SNI 调度耗时约降低 49% 和 63%，不代表整次安装速度；详见 [性能与兼容性报告](docs/PERFORMANCE_REPORT.md)。

## 非交互安装

参数顺序为端口、伪装域名、节点名称：

```bash
/root/vless-reality-setup.sh install 443 www.amazon.com Reality-SG
```

需要自动优选 SNI 时，将第二个参数改为 `auto`：

```bash
/root/vless-reality-setup.sh install 443 auto Reality-SG
```

末尾可加 `on`，用于在安装时开启 TFO；省略时默认关闭：

```bash
/root/vless-reality-setup.sh install 443 auto Reality-SG on
```

第五个参数可指定 VLESS Encryption，省略时默认关闭；第六个参数指定模式，省略时默认 `native`。以下示例关闭 TFO、开启 `xorpub` 模式的 VLESS Encryption：

```bash
/root/vless-reality-setup.sh install 443 auto Reality-SG off on xorpub
```

## 自有域名首次安装

先准备一个自己控制的域名，例如 `node.example.com`，将 **A 记录唯一指向 VPS 当前公网 IPv4**。不要配置 CNAME，不要开启任何 CDN；Cloudflare 必须为 **DNS only（灰云）**。本实现仅提供 IPv4 入口，因此域名下的 AAAA 必须删除。脚本分别询问 Cloudflare 和 Google 公共解析器，遇到不一致、无记录、错误地址、CNAME、AAAA 或解析错误时停止，不会替你修改 A/AAAA。

通过 VPS 直连 SSH 运行上方一键命令，选择菜单 **2**。先输入完整域名，例如 `node.example.com`，不带 `https://`、端口、路径或空格。格式或 DNS 检查失败时可重新输入，输入 `0` 返回；通过后显示完整域名，要求再次输入确认，两次一致才继续询问验证方式、通知邮箱、节点名称和可选开关。公网 TCP 443 必须空闲，本机 TCP 8443 也必须空闲；脚本不修改防火墙、SSH 规则和云安全组。

域名预检前仅可能安装基础工具和 `dnsutils`；预检通过前不读取/保存 Cloudflare Token，不安装 Nginx/Certbot，不创建本项目的配置、网站或证书目录。正式部署前再次校验，非交互 `install-self` 同样执行，失败直接退出；显式命令参数不额外弹出二次输入。依赖安装后继续复核 DNS，期间解析改变或验证失败仍回滚。每项 DNS 查询在超时、丢包等网络问题时自动重试，共 3 次；查到的记录本身不符合要求（IP 不符、有 AAAA/CNAME、NXDOMAIN 等）时不重试、直接失败。

错误提示区分 `NXDOMAIN`（域名/子域名不存在）、`SERVFAIL`（检查 NS/DNSSEC/服务状态）、`REFUSED`、查询未完成，以及实际 A 与期望公网 IP 不一致。它们不能单凭一条日志判断为 Token 错误。若输错的另一个有效域名也指向本机，DNS 无法判断用户原意，仍需认真核对两次输入的完整域名。旧版失败安装遗留的系统 Nginx 默认站点仍需人工确认，脚本不会自动删除或启动已有站点。

### Cloudflare DNS-01（推荐）

选择 `cloudflare`。域名的权威 DNS 必须由 Cloudflare 托管。为该 Zone 创建专用 API Token，按插件要求赋予 **Zone:DNS:Edit 和 Zone:Zone:Read**，将资源范围限制为该 Zone；不要使用 Global API Key。Token 会隐藏输入并保存到 root 专用的 `/etc/vless-reality-self/cloudflare.ini`，权限 600。Certbot 插件仅临时添加/清理 ACME TXT 记录，不开启 CDN，不修改 A 记录。无需开放公网 80。

非交互示例（不要把 Token 写进命令行或 shell history）：

```bash
# 先用编辑器创建 /root/cloudflare.ini：
# dns_cloudflare_api_token = <你的受限 Token>
chmod 600 /root/cloudflare.ini
VLESS_CF_CREDENTIALS=/root/cloudflare.ini /root/vless-reality-setup.sh install-self node.example.com cloudflare admin@example.com Reality-Self off off
```

脚本复制凭据而不删除用户提供的源文件；源文件由用户自己管理。不要把它上传到仓库。

#### 后期更换 Cloudflare Token

只适用于已用 **Cloudflare DNS-01** 安装的自有域名节点。先在 Cloudflare 创建对应 Zone 的新 Token，保留原 Token；按「已有节点如何更新」更新管理脚本，然后选择菜单 **28**，或执行：

```bash
vless-reality cert token
```

按提示粘贴新 Token，输入不回显；不要将 Token 作为命令参数、环境变量值或聊天内容发送。无人值守时，用 root:600 的新凭据源文件指定路径：

```bash
VLESS_CF_CREDENTIALS=/root/new-cloudflare.ini vless-reality cert token
```

文件内容格式仍为 `dns_cloudflare_api_token = <新 Token>`。脚本只复制需要的值，不改写或删除用户源文件；安装时旧的 `/root/cloudflare.ini` 不会自动同步，需要由用户自行管理。

停留在输入提示时不占用续期锁。提交后才取得维护锁，核对原凭据/配置归属、续期路径、当前证书网站和 timer（等待期间若换了域名或重装，会拒绝应用）；再用全新的临时测试账户完成实际 DNS-01，避免旧授权缓存让错误 Token 误通过；然后原子更新 `/etc/vless-reality-self/cloudflare.ini` 与 SHA-256，并验证原续期流程和 reload hook。Token 未改变会直接拒绝。整个过程需等待 60 秒 DNS 传播，通常至少一分钟。

**显示更换成功后，再到 Cloudflare 撤销旧 Token。** 续期仍读取同一凭据路径；现有证书不受撤销影响。更换不重新签发生产证书，不改变 UUID、密钥、Address/SNI、TFO、Encryption、网页或链接，不重启 Xray，续期测试会平滑 reload Nginx。

失败时恢复旧凭据、归属清单、续期配置和测试记录；回滚失败保留 root 专用备份并报错。诊断只保留脱敏的 root 私有日志。旧 Token 已撤销时，本机恢复不能让它重新生效。当前证书/网站、凭据归属、续期配置或 timer 异常时拒绝更换；不覆盖手改/共享资源，也不代替修复过期证书或损坏配置。

### HTTP-01

不由 Cloudflare 托管的域名可选择 `http`：

```bash
/root/vless-reality-setup.sh install-self node.example.com http admin@example.com Reality-Self off off
```

需自行放行公网 **TCP 80 和 443**。80 被占用会中止，以免破坏现有 Web 服务。Nginx 长期保留专用的 `/.well-known/acme-challenge/` 入口，以便后续续期；其余 HTTP 路径返回 404，不生成 HTTPS 跳转。申请前会回访公网 IP 对应的挑战路径，之后由 ACME CA 进行真正的外部 HTTP-01 验证。其他 DNS 提供商的 DNS-01 需要对应插件，本脚本不会假设 Cloudflare Token 能管理其他提供商。

非交互安装视为接受 Let’s Encrypt 服务条款。参数在名称之后依次是 `TFO:on|off`、`VLESS加密:on|off`、`native|xorpub|random`；加密关闭时省略最后一个模式参数。

### 端口、网站和现有 Nginx

- Xray：公网 IPv4 TCP 443，非 root 的 `xray` 用户运行。
- 项目 HTTPS 网站：Nginx **只绑定 `127.0.0.1:8443`**，仅 TLS 1.3，支持 X25519 和 ALPN h2，首页 HTTP/2 200，不跳转。
- Nginx 默认站点拒绝未知或缺少 SNI 的 TLS 握手。正确 SNI 的 HTTP Host / HTTP/2 :authority 还须匹配本域名（允许大小写差异及 `:443`、本地检测用 `:8443`）；不匹配返回 421。静态站仅提供 GET/HEAD，不提供任意目标转发。
- 可与已运行且无端口冲突的标准 Debian/Ubuntu Nginx 共存，只添加专属 `conf.d/vless-reality-self.conf`。不改主配置或已有站点。已有 Nginx 若启用了其他站点但处于停止状态，会拒绝自动启动，避免意外开放那些入口。非标准主配置未 include `conf.d/*.conf` 时停止。
- 本次全新安装 Nginx 时，暂时抑制包安装自动启动，并记录/暂存软件包默认站点入口；卸载时移除本次安装的 Nginx/Certbot 等软件包（见「软件包清理」）。安装前已有的 Nginx 不会被卸载。

### 网页模式与回落限流

未通过节点认证的 HTTPS 请求（浏览器访问、主动探测）会回落到本机 Nginx 网站。可按需调整它的表现，两项设置互相独立、默认都关闭。运行 `vless-reality` 选择菜单 **18「网站管理」**：1 查看状态，2/3 切换网页模式 normal/minimal，4 按最小默认值开启限流，5 自定义数值开启（逐项输入，回车取默认），6 关闭限流。也可直接执行命令：

```bash
vless-reality website mode minimal      # 访问域名返回 404，不显示网页
vless-reality website mode normal       # 恢复显示随机网页（默认）
vless-reality website limit on          # 开启回落限流，默认取最小值：每连接 8k/s、同时连接 4、每秒请求 1（突发 2）
vless-reality website limit on 64k 32 10  # 自定义：每连接速率、同时连接数、每秒请求数
vless-reality website limit off         # 关闭回落限流
vless-reality website                   # 查看当前网页模式与限流状态
```

- 404 由真实 Nginx 正常返回，比握手后直接断开更像普通网站，不容易被识别为异常；
- 回落源都是本机回环，Nginx 无法区分访问者，因此限流是全局总量：超出返回 503；被占满时只影响伪装网站，认证成功的代理连接不经过 Nginx，不受影响；
- 参数范围：每连接速率 8k–1g，同时连接数 4–1024，每秒请求数 1–1000；
- 只重写并重载本脚本的 Nginx 站点，不改动 Xray；节点交给面板托管后同样有效（前提是面板节点的 REALITY 目标仍为 `127.0.0.1:8443`）；
- 切换前核对网站基线，切换后检查 TLS、首页状态码（normal 为 200、minimal 为 404）及 SNI/Host 拒绝，失败自动回滚；HTTP-01 续期入口不受影响；
- minimal 模式下不能更换随机网页，先切回 normal；
- 设置保存在 `/etc/vless-reality-self/state.json`，限流规则写在本脚本的站点文件内，卸载时一并删除，不留残留。

### 静态网页

自有域名**新安装**时，从个人手记、技术笔记、工作室、视觉画廊、阅读记录和行走随笔六种布局中随机选择，再组合配色、系统字体、标题、段落顺序及 SVG 图形。无需额外输入，生成后固定保存，不随访问、重启、续期、切换连接地址、更换域名或升级而重新随机。页面不嵌入节点地址、UUID、密钥、Token 或域名配置。

全部内容、样式和 SVG 内嵌于 `/var/www/vless-reality-self/index.html`，不使用 JavaScript、外链图片、外部字体或第三方请求。页面适配手机和桌面，保持 HTTP/2 200、无跳转及原有 CSP、SNI/Host 安全限制。

已有节点默认保留原网页。需要更换时，更新管理脚本后运行 `vless-reality`，选择 **27「更换自有域名随机网页」**，也可直接执行：

```bash
vless-reality website-random
```

旧固定网页可以直接迁移；当前若已是随机网页，下一次会从另外五种布局中选择。每次明确执行才更换，不定时轮换。操作保留 UUID、REALITY 密钥/Short ID、端口、Address/SNI、TFO、VLESS Encryption、节点名称、链接、Nginx 配置和证书，不重启或重载 Xray/Nginx。成功后刷新浏览器即可，无需重新导入节点。

更换前后均从本机验证证书域名、TLS HTTPS、ALPN h2、首页 200 和正文逐字节匹配；不把本机检查当作外部连通性验证，也不改变 NAT 待验证记录。生成、发布或验证失败时恢复原网页与 SHA-256 清单；恢复失败明确报错并保留私有备份。手工修改或共享的网站拒绝覆盖，不提供绕过归属保护的强制选项。

第 **24** 项及 `security-apply` 仅更新 Nginx 安全配置，不换网页。普通第三方 SNI 模式没有本地网站，不能使用随机网页更换。随机组合减少完全相同的页面，但不保证每个域名独一无二，也不代表无法识别服务或阻止别人填写公开 SNI。

网页使用 SHA-256 归属记录，生成/发布失败时撤销安装，暂存文件在退出时清理；卸载清理规则见「回滚与卸载边界」。

### 证书续期与告警

所有项目证书、账户、续期配置、工作文件和私有日志位于 `/etc/vless-reality-self/`，与 `/etc/letsencrypt` 隔离。专用 `vless-reality-cert.timer` 每日两次带随机延迟地执行 Certbot renew；共享 `certbot.timer` 不会被修改，也不会重复续期本项目的独立目录。

成功续期执行 `nginx -t && systemctl reload nginx`；不重启 Xray，不停止 TCP 443。首次安装必须通过 `certbot renew --dry-run` 和独立执行的 deploy hook 检查，才会显示自动续期成功。每次自动续期和测试的结果/时间均可查询；不足 14 天或失败会写入 systemd 日志并触发告警服务。原有续期任务还会核对 DNS 直连及已确认基线；DNS 变化会告警，但仍尝试续期，不改 DNS、不封禁访问。Certbot 原始输出存入 root 私有日志，Cloudflare Token 会被日志脱敏处理。

```bash
vless-reality cert status
vless-reality cert renew-test
vless-reality cert token           # 隐藏输入并安全更换 Cloudflare API Token
journalctl -u vless-reality-cert -u vless-reality-cert-alert --no-pager
systemctl list-timers vless-reality-cert.timer
```

可自行创建 `/etc/vless-reality-cert-alert`（root 所有、权限 700、普通可执行文件）对接自己的通知系统，脚本会以域名作为唯一参数调用它。该扩展是用户自行管理的文件，项目不会删除它。**证书自动续期不等于域名注册自动续费**。

### 自有域名管理与检测

```bash
vless-reality show                 # 按当前 IP/域名选择生成受保护链接
vless-reality website              # 本地网站状态、网页模式与回落限流
vless-reality website mode minimal # 访问域名返回 404（normal 恢复网页）
vless-reality website limit on     # 回落限流（默认最小值；off 关闭）
vless-reality website-random       # 更换随机网页，保留节点信息、链接和证书
vless-reality check-self           # 完整检查
vless-reality security-check       # 安全配置、认证拒绝、DNS/CAA、权限和带宽样本
vless-reality security-apply       # 旧版自有域名站点应用当前安全模板，支持失败回滚
vless-reality sni new.example.com  # 同步修改 DNS 检查、证书、Nginx、Xray 和链接
vless-reality addr refresh         # 刷新公网 IP 缓存，保持当前 IP/域名选择
```

菜单 14 修改自有域名时同样先检查 DNS、再次输入完整域名确认。显式 `sni 新域名` 保持无人值守，在前台预检失败时保留原节点，不启动修改任务；后台实际应用前仍会复核 DNS。域名修改由独立 systemd 任务执行，失败恢复旧站点、配置、证书引用、安装记录、链接和续期测试记录。旧证书保留在专用目录便于回滚，卸载时一起清理。失败日志为 `journalctl -u vless-reality-self-change`。更换域名后重新导入链接。

`check-self` 区分通过、失败、警告和未验证。它实际检测 DNS、本地 TLS/证书/X25519/H2、HTTP/2 200、错误 SNI 拒绝、SNI/Host 一致性、本机 443 和公网地址 443 的 HTTPS 回落、正确 target/Vision、续期任务和实际 Xray 客户端代理 HTTPS 请求（测试目的站为 Debian 官网）。公网 IP 回访和节点客户端请求的检测源均为 VPS 本机，**不等于外部网络验证**。

从其他网络访问 `https://node.example.com` 并导入节点测试。还可设置 `VLESS_EXTERNAL_CHECK=/root/external-check`（root:700 普通可执行程序），由自己的外部验证工具完成 HTTPS 和 VLESS 两项检查，程序收到域名/IP 参数，成功返回 0。未配置时会明确显示“外部网络未验证”。本项目不会把完整节点链接传给未知在线检测服务。

### NAT VPS：公网地址回访超时

有些 VPS 的网卡只有私网 IPv4，公网地址通过服务商 NAT 映射。外部能访问公网 443，不代表 VPS 自己也能经 NAT 回访该地址；回访失败也不能证明外部一定能访问。

只在以下条件下把本机公网回访记为**未验证**：公网 IP 不在本机地址中，路由经网关，源地址是本机配置的 RFC1918/CGNAT 私网地址，而且 curl 的 TCP 连接尚未建立便超时/被拒绝。证书、TLS、HTTP/2、HTTP 状态等错误仍记为失败；无法确认 NAT 时保持原来的失败处理。

安装时，本地监听、443/8443 HTTPS、证书、认证、DNS 和续期检查全部通过，且只有上述 NAT 回访未验证，脚本会保留服务、证书和私有节点链接，明确显示**本地部署已保留，公网可用性待验证**，返回退出码 **3**。这不等于完整验证成功，也不证明公网端口已正确映射。其他实际失败，包括外部验证程序失败，仍自动回滚。

遇到待验证状态时：

1. 不重复安装；先确认服务商的公网 TCP 443 映射/安全组。
2. 从其他网络直连 `https://自己的域名`，避免通过这台 VPS 的代理再绕回自己的域名。
3. 导入已生成的链接，使用支持 REALITY/Vision 的客户端访问外部网站，实际验证节点。
4. 可配置自己的 `VLESS_EXTERNAL_CHECK` 再运行 `check-self`。该程序必须实际验证外部 HTTPS 和 VLESS；成功后记录外部程序验证通过。未配置时，脚本不会把人工测试或本机回访当成已自动完成的外部验证。

`status` 和主菜单显示最近的待验证状态；结果保存在 root:600 的 `/etc/vless-reality-self/network-check.json`，不含 UUID、私钥或节点链接，卸载时一并清理。更换域名后需重新检查，旧域名的记录不会被当作新域名的验证结果。独立 `check-self` 在无其他失败、但上述 NAT 公网回访仍待验证时同样返回 3；0 表示本次检查没有失败/上述待验证条件，不能据此把未执行的外部测试算作通过。

HTTP-01 仍需满足 TCP 80 入口检查和真正的 ACME 签发/续期验证；NAT 识别不会绕过证书申请或续期检查。

### 安全检查与旧版本升级

已有普通节点更新管理脚本后仍使用原来的命令。已有 v2.0 自有域名节点，按“已有节点如何更新”替换管理脚本后执行：

```bash
vless-reality security-apply
vless-reality security-check
```

`security-apply` 仅更新本项目拥有的 Nginx 站点配置，验证 TLS、SNI 和 Host 过滤后才提交，不改变网页内容、UUID、密钥或证书。站点已被手工修改或共享时停止，避免覆盖用户配置；回滚失败保留备份并报错。更新 Xray 的 `update` 命令只更新核心，不能代替更新管理脚本或 Nginx 安全配置。

`security-check` 检查实际进程 UID、443 套接字归属、8443 绑定、配置/链接权限、密钥配对、DNS、证书和续期状态。先确认合法节点实际请求成功，再尝试错误 UUID、Short ID、公钥；测试准备失败标为未验证，不将网络故障当作安全通过。不输出私钥或完整节点链接。节点状态/安全结果保存在 root 专用目录。

首次安装保存两个解析器一致的 A/AAAA/CNAME、最近的权威 NS 和有效 CAA 基线，忽略 TTL。变化只说明需要核对，不能断言账户被盗。确认是自己修改后可执行 `vless-reality security-check --accept-dns` 接受新基线；这不会修改 DNS。CAA 会按父域继承查询：禁止 LE 的 issue 记录报错，无限制或附带验证方式/账户约束时提示核查；不会自动添加记录。若只签发 LE，可由用户按域名整体需求配置 `CAA 0 issue "letsencrypt.org"`，不要影响其他服务所需的 CA。

连接数和全机 1 秒带宽样本仅用于排查，可能包含其他进程/重复统计的虚拟接口，不是攻击判断。默认提示阈值为 1000 条连接、100 MiB/s，可通过 `VLESS_WARN_CONNECTIONS`、`VLESS_WARN_MIBPS` 调整；不会自动封禁。

Nginx 保留请求体、超时、持久连接次数等温和约束。`xver=0` 下 Nginx 看到的回落源均为本机回环，按源 IP 限制请求会把所有浏览器共用一个额度，所以不默认设置此类限流，也不信任客户端伪造的 X-Forwarded-For。

### 回滚与卸载边界

安装前拒绝已有 Xray、项目目录和端口冲突。失败回滚、正常卸载均涵盖本项目的 Nginx 站点、静态网站、专用证书/账户、Token 副本、专用 timer/service/deploy hook、工作目录、私有日志、安全/DNS 记录、检测客户端、配置备份和私密参数暂存文件，以及 Xray、专用账号、链接、管理脚本和快捷命令；同时清除项目 unit 的 systemd 失败状态。文件清单通过 SHA-256 校验归属；站点被修改、网站目录有额外文件、管理目录出现符号链接或常见其他 Web 配置引用本项目资源时，会停止删除并报告，便于管理员先解除共享/恢复文件再重试。

不删除其他站点、`/etc/letsencrypt` 里的证书、共享 Certbot timer、用户提供的凭据源文件、外部告警脚本、安装前已有的软件包、系统 journal、DNS 或防火墙规则。用户中途新增到保留目录的内容需自行确认，不会为了“零残留”递归删除未知数据。卸载可重试，包括节点已删除但自有域名目录尚未清理的情况。

### 接入面板等其他管理程序时的卸载

卸载前会检查是否有其他 Xray 管理程序在运行（妙妙屋 mmw-agent、x-ui、3x-ui、XrayR、V2bX）：

- **已接入面板（仍在运行）**：默认退出，提示先在面板中删除这台服务器（会卸载 agent），再重新卸载，这样才能彻底清理；也可以选择只卸载节点、保留面板程序，此时保留它使用的 Xray 规则数据文件。保留时它可能重新创建 Xray 用户或配置，届时重新安装节点会被拒绝。
- **未接入面板**：照常卸载。若此前装过的 mmw-agent 已停止但文件仍在（程序、日志目录、标准位置的 service 文件），会列出并在确认后删除。

两种情况下，其他程序在节点目录留下的**本节点配置副本**（含相同 REALITY 私钥，例如 agent 的 `config.json.backup`）都会随节点删除，因为它只包含本节点的密钥；其他不认识的文件保留并逐个列出。本机已无 Xray 时，会询问是否删除其他程序留下的 `geoip.dat`/`geosite.dat`。

### 配置被其他程序改动时：status 与 restore-config

面板 agent 等程序可能直接改写节点配置：追加统计和路由、加入站标签，甚至在面板中删除“探测到的节点”时删掉本脚本的入站。`status` 会检查：

- VLESS 入站是否存在，端口和 REALITY Short ID 是否与安装记录一致；
- UUID 和 REALITY 私钥是否与最近保存的可用配置一致；
- 配置文件权限是否仍为 `root:xray 640`（含密钥，不应被其他用户读取）；
- 配置中是否有不是本脚本写入的内容，以及是否有其他 Xray 管理程序在运行。
- 监听端口的是不是本脚本的 Xray：被面板的内联 Xray（如 mmw-agent）占用时会写明占用者。
- 本脚本创建的用户是否还在：面板接管后会替换节点用户（不在面板登记的用户会被定时清理），此时提示本脚本的链接已失效，`show` 也不再输出该链接；
- 面板等管理程序正在运行、但尚未 `handoff` 时，`status` 和 `show` 会提前说明：面板接入后会替换用户，客户端应改用面板的订阅并运行 `handoff`。

**面板程序运行时不修改节点**：尚未 `handoff`、但面板程序正在运行时，面板会同时改写节点配置，本脚本的修改可能失败或被覆盖。因此更换域名/伪装域名、端口、UUID、密钥、TFO、VLESS Encryption、传输、升级 Xray 和 `restore-config` 都会在开始前拒绝（输入和预检之前），提示二选一：交给面板管理时运行 `handoff`，之后在面板中修改；继续由本脚本管理时先停止面板程序（如 `systemctl stop mmw-agent`）。查看状态、改名和连接地址不受影响。

**先接入面板、再安装本脚本**：面板会在 `/usr/local/etc/xray` 写入自己的配置，安装会停止并列出其中的节点（协议与端口）、正在运行或已安装的面板程序，以及处理步骤：在面板中删除这台服务器上的节点、停止面板程序、把目录备份移走（不要直接删除）、重新安装，之后再按需 `handoff`。脚本不会自动删除这个目录。

### 交给面板托管：handoff 与 takeback

面板（如妙妙屋 mmw-agent）切换为内联 Xray 后，会占用节点端口、接管用户和 UUID。这时运行一次（或菜单 **23**）：

```bash
vless-reality handoff
```

它要求面板程序正在运行，先保存当前可用配置，再停止本脚本的 Xray 并取消开机自启，避免重启后两边争抢端口。如果面板接入时已经替换了用户、追加了内容，会沿用之前保存的本脚本配置，不用面板的配置覆盖它；两者都没有时会提示之后收回须用 `takeback --rebuild`。托管期间：

- `status` 和菜单只显示与托管有关的内容：本脚本的 Xray 是否保持停用、端口是否由面板运行、网站与证书是否正常；不再把面板对配置的改动当作异常；
- 启动/重启 Xray、修改端口、普通模式的伪装域名、UUID、密钥、TFO、Encryption、传输、升级、改名、改地址、`restore-config`、`check-self` 和 `security-check` 都会拒绝执行并说明原因；`stop`、网站、证书、`security-apply`、日志和卸载照常；`addr refresh` 与 `security-check --accept-dns` 也允许执行（见下方「托管中 VPS 更换 IP」）；
- 自有域名模式可以更换域名（菜单 **14** 或 `sni 新域名`），只更换本脚本的网站与证书，见下方「托管中更换自有域名」；
- `show` 不再输出本脚本保存的链接（已失效），客户端请使用面板的订阅；
- 自有域名模式下面板节点通常仍以本脚本的网站（`127.0.0.1:8443`）为伪装目标、使用本脚本续期的证书，因此不要卸载本脚本；卸载时也会提示这一点。

收回由本脚本管理：先在面板中删除这台服务器，或停止面板程序（如 `systemctl stop mmw-agent`），确认端口已释放，再运行：

```bash
vless-reality takeback
```

它用托管前保存的可用配置恢复本脚本的节点（UUID、密钥不变），启用并启动 Xray；启动失败时恢复原配置并保持托管。

注意：面板的**外置 Xray 模式**会启用并运行本脚本的 `xray.service`（使用面板写入的配置），同样占用节点端口，所以只改成外置模式不能让出端口。遇到这种情况，`status` 会显示“由面板的外置模式使用”。停止面板程序后，`takeback` 会自动停止这个服务，再换成本脚本的配置；收回失败时恢复面板的配置，原服务继续运行。面板程序仍在运行时会拒绝收回，因为面板会继续改写配置。

没有可用的已保存配置时（例如节点由旧版本安装，交给面板前未运行过 `status` / `show`），`takeback` 会说明原因。这时用：

```bash
vless-reality takeback --rebuild
```

它保留端口、SNI、自有域名网站和证书，生成新的 UUID、REALITY 密钥和 Short ID，写入 TCP + REALITY + Vision 配置后启动；TFO 沿用本脚本的内核设置，VLESS Encryption 为关闭（可再用 `vlessenc on` 开启）。旧链接全部失效，客户端需重新导入。失败时恢复配置和安装记录并保持托管。重建成功后会保存可用配置，之后再次托管、误删面板节点时可直接 `takeback`。

**误删了面板里的节点**：先在面板中删除这台服务器，或停止面板程序（确认端口已释放），运行 `takeback`（没有可用配置时加 `--rebuild`）恢复本脚本的节点；若仍要交给面板，再在面板中探测导入并切换为内联 Xray，最后重新运行 `handoff`。

托管中 `status` 发现面板程序没有运行时，会区分"已停止"（服务仍在，可启动它）和"已从这台 VPS 卸载"（服务文件不存在，不再使用面板时运行 `takeback` 收回）。

#### 托管中更换自有域名

节点交给面板后，Xray 配置属于面板，但伪装用的网站和证书仍由本脚本管理。更换自有域名时，先把新子域名的 A 记录指向这台 VPS（无 AAAA、不开 CDN），再选择菜单 **14**，或运行：

```bash
vless-reality sni 新域名
```

托管中它只更换本脚本的部分：检查新域名 DNS、申请新证书、切换 Nginx 网站，并同步更新安装记录和已保存的可用配置（之后 `takeback` 时与网站一致）。**不修改 Xray 配置，也不重启任何节点服务**，面板上的其他节点（如 AnyTLS）不受影响。任一步失败都会恢复原域名的网站、证书引用和记录。

完成后在面板中修改这个 VLESS REALITY 节点：SNI（serverNames）改为新域名，目标保持 `127.0.0.1:8443`；连接地址如果用的是域名，也一并改掉。然后客户端更新订阅。从网站切换完成到面板修改之前，这个节点会暂时连不上。`status` 会核对面板配置里的 SNI 与网站域名是否一致，不一致时给出提示。

#### 托管中 VPS 更换 IP

本脚本不会修改 DNS。VPS 换了 IP 后：

1. 在 DNS 服务商处把自有域名（或连接域名）的 A 记录改为新 IP，仍然不要 AAAA、不开 CDN；
2. 在面板中把这台服务器与节点的连接地址改为新 IP（用域名连接时只需 DNS 生效），客户端更新订阅；
3. 运行 `vless-reality addr refresh`：托管中只更新本脚本记录的公网 IPv4，供日后 `takeback` 生成链接时使用，不改动 Xray 配置，也不输出链接；如果自有域名还没有指向新 IP，会给出警告；
4. 自有域名模式：确认 DNS 已按预期修改后，运行 `vless-reality security-check --accept-dns` 更新 DNS 安全基线，否则证书续期任务会一直记录"DNS 与已确认基线不同"。

托管中 `status` 发现当前公网 IPv4 与记录不同时，会提示以上步骤。未托管时的做法相同：第 3 步会同时更新链接，客户端重新导入 `show` 给出的新链接（连接地址是域名时链接不变）。

本脚本每次成功修改节点，以及运行 `status` / `show` 时，会保存一份只含本脚本写入结构的可用配置（`/usr/local/etc/xray/.vless-reality-good.json`，root 600；关键项与安装记录不一致时不会保存）。配置被改坏时运行：

```bash
vless-reality restore-config
```

它先校验已保存的配置，再由后台任务写入、检查并重启 Xray，失败自动回滚；UUID、密钥、端口不变，客户端无需重新导入，同时去掉其他程序写入的内容。若面板 agent 仍在运行，恢复后可能被再次改写，建议先停止它。已保存的可用配置随卸载删除。

### 软件包清理

脚本每次通过 apt 安装软件包（基础工具 curl/jq/unzip 等、dnsutils、Nginx、Certbot 及插件）前后都会比对已安装列表，只把**本次新装**的软件包（含自动带入的依赖）和新下载的 `.deb` 缓存写入 root:600 的 `/usr/local/etc/xray/.vless-reality-packages`。之后升级、改地址等操作新装的工具也会追加记录。卸载在删除全部文件后最后执行 `apt-get purge`，并删除这些包对应的 `.deb` 缓存，以及 Nginx 包创建、未被改动的默认网页和本次新建的空 `/var/www` 目录；安装失败或在确认前取消时，同样撤销本次新装的软件包。

每个待卸载的包都会先用 `apt-get -s` 模拟。出现以下情况时保留该包并列出名称，不会为了清理而影响其他软件：

- 卸载会连带删除记录之外的软件包（例如之后安装的软件依赖它）；
- Nginx 仍启用其他站点，或 `/etc/letsencrypt` 中存在其他证书/账户（对应保留 Nginx 或 Certbot）；
- 软件包的配置文件被修改过；
- 属于 apt/dpkg/systemd 等系统必需包。

v2.7.0 及更早版本安装的节点没有此记录。卸载时会从 `/var/log/apt/history.log`（含轮转日志）中识别本脚本在安装期间执行的固定格式安装命令（节点目录创建时间前后），据此恢复记录；识别不到的软件包保留。某个包若之后又被其他命令重新安装过，视为用户自己安装，不会卸载。

#### 已用旧版本卸载的节点：cleanup-packages

节点已经用 v2.7.0 及更早版本卸载、只遗留了软件包时，下载新版脚本运行：

```bash
wget -O /root/vless-reality-setup.sh https://raw.githubusercontent.com/Soulleslie/vless-reality-vision/main/install.sh && bash /root/vless-reality-setup.sh cleanup-packages
```

它在完整的 apt 历史中查找本脚本固定格式的安装命令，列出由本脚本安装且仍在系统中的软件包，并先模拟一遍：所有包都需要保留时直接说明，不再询问；否则列出模拟通过、将要卸载的包，确认后按上述同样的保护规则卸载，并清理 Nginx 默认网页、空目录和对应的 `.deb` 缓存。节点或自有域名目录仍存在时拒绝运行，请改用 `uninstall`。清理完成后可删除下载的脚本：`rm -f /root/vless-reality-setup.sh`。

无法也不应回退的系统记录：apt 软件源索引（`apt-get update` 下载的列表缓存）、`/var/log/apt`、`dpkg.log` 与 systemd journal 中的历史日志。它们不影响系统行为，删除日志会破坏审计记录。

### 安全说明

启用注册商 MFA、Registrar Lock、域名自动续费和 DNS 修改提醒；按 DNS 提供商/注册商支持情况启用 DNSSEC。保护 DNS Token，限制 Zone 和权限，泄漏后立即撤销。

公开域名无法阻止第三方把它填写为他们自己的 REALITY SNI。VLESS 访问由 UUID、REALITY 参数及可选加密参数控制；本站回落只提供静态文件，不提供开放代理。不要公开节点链接或 REALITY 私钥。

UUID 必须有效且非全零，Short ID 使用安全随机的非零 8 字节值；target、xver、SNI 和 Vision 的约束在自有域名配置提交及核心升级前复核。私钥和认证资料使用受保护文件传给工具，不放进外部进程命令行；配置 root:xray 640、目录 750、链接 root:600。自有域名管理拒绝 `bash -x`，防止跟踪输出泄漏密钥。UUID/密钥轮换后旧链接失效，须重新导入。

SNI/Host 过滤只限制本机回落站点的行为，不能判断别人使用公开域名的意图；仍允许正确域名的正常 HTTPS 请求。遇到实际流量攻击应结合主机/上游防护。

官方参考：[Xray REALITY](https://xtls.github.io/config/transports/reality.html)、[Nginx HTTPS](https://nginx.org/en/docs/http/configuring_https_servers.html)、[Nginx HTTP/2](https://nginx.org/en/docs/http/ngx_http_v2_module.html)、[Certbot 续期](https://eff-certbot.readthedocs.io/en/stable/using.html#renewing-certificates)、[Cloudflare DNS 插件](https://certbot-dns-cloudflare.readthedocs.io/en/stable/)。

## 常用命令

```text
vless-reality show                 显示 vless:// 导入链接
vless-reality status               检查服务、配置、端口和伪装站点
vless-reality transport status     查看当前节点传输
vless-reality transport xhttp      切换到 XHTTP + REALITY
vless-reality transport tcp        切回 TCP + REALITY + Vision
vless-reality transport recover    恢复中断前的配置和节点链接
vless-reality port 8443            修改监听端口
vless-reality sni www.apple.com    修改 REALITY 伪装域名
vless-reality sni auto             重新测量并优选伪装域名
vless-reality sni-best             显示当前测速延迟最低的域名，不修改节点
vless-reality tfo                  显示状态，交互式切换 TFO
vless-reality tfo on               开启 TFO
vless-reality tfo off              关闭 TFO
vless-reality vlessenc             查看状态，交互式切换 VLESS Encryption
vless-reality vlessenc on          开启 VLESS Encryption
vless-reality vlessenc on xorpub   切换至 xorpub 模式（random 同理）
vless-reality vlessenc off         关闭 VLESS Encryption
vless-reality uuid                 重新生成 UUID
vless-reality rotate-keys          轮换 REALITY 密钥和 Short ID
vless-reality rename Reality-US    修改节点名称
vless-reality addr                 查看服务器地址，终端内可选择 IP / 域名 / 刷新 IP
vless-reality addr ip              连接地址改用本机当前公网 IPv4
vless-reality addr domain          改用当前自有域名，或普通模式已保存的连接域名
vless-reality addr domain node.example.com  普通模式指定自己的连接域名
vless-reality addr refresh         刷新公网 IPv4 缓存和链接，保持 IP/域名选择
vless-reality update               升级 Xray-core 到最新稳定版
vless-reality update v26.1.18      切换到指定稳定版（可回退）
vless-reality self-update          更新管理脚本（不重启 Xray、不改节点）
vless-reality log -f               实时查看日志
vless-reality restore-config       配置被其他程序改坏时恢复最近一次确认可用的配置
vless-reality handoff              节点交给面板（内联 Xray）托管
vless-reality takeback             从面板收回，由本脚本管理节点
vless-reality uninstall            卸载并清理
vless-reality cleanup-packages     清理旧版本卸载后遗留的、本脚本安装的软件包
```

安装前也可以运行 `/root/vless-reality-setup.sh sni-best` 查看测速结果；该命令只显示候选域名，不会安装或修改节点。

## TCP + Vision 与 XHTTP 双向切换

已有普通或自有域名节点更新管理脚本后，可选择菜单 **29「切换节点传输」**，也可直接运行 `vless-reality transport xhttp` 或 `vless-reality transport tcp`。新安装默认使用 TCP + Vision，同一节点端口一次使用一种传输。

首次切到 XHTTP 时脚本生成随机 Path，之后复用，使用 `mode=auto` 并移除 Vision flow。**已经在用 v2.5.0 XHTTP 的节点只需更新管理脚本。** 当前连接和链接可以继续用。下次切到 TCP 时会保存 Xray 正在使用的 Path，之后切回 XHTTP 时复用。已经在旧版切回 TCP 且旧 Path 已被移除的节点，会在新版首次开启 XHTTP 时生成并记住新 Path。

切回 TCP 时恢复 `xtls-rprx-vision`。节点 Address、端口、SNI、UUID、公钥、Short ID、VLESS Encryption 和 TFO 设置都沿用原值，自有域名模式继续使用现有 Nginx 网站和证书。XHTTP 客户端要匹配导入链接的 Path，并支持当前 VLESS Encryption 设置。[Xray XHTTP 文档](https://xtls.github.io/en/config/transports/xhttp.html)

切换在 systemd 后台执行。对于正在运行的节点，脚本先验证候选配置，重启 Xray 后检查实际代理和自有域名 HTTPS 回落。代理测试有主备两个站点，包含失败时的直连诊断在内，HTTPS 请求预算最多约 20 秒。配置检查、服务启动和回滚耗时另计。失败时恢复旧配置和链接。原来停止的节点会保留停止状态，连接需要启动后验证。

切换会中断现有连接，使用 VPS 直连 SSH 或控制台操作。客户端可以分别保存两种配置，切换成功后选择对应节点。若地址、认证或加密等参数随后有变化，用 `vless-reality show` 获取当前链接。重连后用 `vless-reality transport status` 查看传输，或用 `journalctl -u vless-reality-transport -n 30 --no-pager` 排查失败。自有域名切换后可用 `check-self` 重做网络检测。

断电或任务被强制终止时，管理菜单会提示有未完成的切换。待后台任务结束后，通过菜单 29 输入 `recover`，或运行 `vless-reality transport recover`，可以恢复切换前的配置和链接。如果中断后手工修改了配置或安装记录，恢复会停止并保留备份供检查。私有恢复记录和 Path 随原卸载流程清理。

## 服务器连接地址：IP / 域名切换

运行 `vless-reality`，选择 **12「服务器地址管理」**：

```text
1. 连接地址改用公网 IP
2. 连接地址改用域名
3. 刷新公网 IP（保持当前地址模式）
00. 返回
```

两种安装模式都支持。它只改变客户端链接中的 Address，保留端口、REALITY SNI/target、UUID、公钥、Short ID、Vision、TFO 和 VLESS Encryption；不重启 Xray 或 Nginx，也不重新申请证书。切换后重新导入新链接，已导入的客户端不会自动更新。

| 当前安装模式 | 改用 IP | 改用域名 |
| --- | --- | --- |
| 普通 REALITY（第三方 SNI） | 使用当前 VPS 公网 IPv4，SNI 继续用第三方网站 | 填**自己控制且 A 直连 VPS** 的连接域名，不是第三方伪装域名；原第三方 SNI/target 保持不变 |
| 自有域名 REALITY | 使用当前 VPS 公网 IPv4，SNI/网站/证书仍用自己的域名 | 沿用当前自有域名 SNI；真正更换网站域名仍使用菜单 14 或 `sni 新域名` 同步更新 |

普通模式的连接域名也须满足：两个公共解析器一致、唯一 A 指向本机公网 IPv4、无 CNAME、无 AAAA、无 CDN/Cloudflare 橙云。不满足时拒绝切换并保留旧地址。旧普通节点缺少 `dig` 时仅补装 `dnsutils`，不会安装 Nginx/Certbot，也不会改变安装模式；解析记录由用户自行管理。

自有域名模式切换为 IP 后，仍需维护原域名解析、网站和证书自动续期。DNS 检查失败时可以改用 IP，但会明确警告；切回域名必须重新通过 DNS 检查。第三方模式改用 IP 时保留已保存的连接域名，之后可直接用 `addr domain` 切回。

`addr refresh`（或菜单 12 的第 3 项）重新查询当前公网 IPv4，更新本地缓存及链接；它不会让服务商分配新 IP，也不会修改 DNS。当前选 IP 时更新链接中的 IP；当前选域名时先检查 DNS，继续保留域名。公网 IP 未变化时不会改变地址选择。

旧六/七/八行安装记录自动兼容，默认仍是普通模式用 IP、自有域名模式用域名；新记录增加地址模式和连接域名字段。选择会随管理操作保留。地址写入前备份安装记录和私有链接，两者保存失败时恢复；回滚也失败则保留备份并报错。成功操作清理备份，异常残留由卸载按归属清理，不新增常驻服务或端口。

地址切换不会清除 NAT 公网回访“待外部验证”提示，也不能替代外部 HTTPS 和真实节点测试。

## TCP Fast Open

TFO 默认关闭。开启时，脚本设置 Xray 入站的 `sockopt.tcpFastOpen`，并开启内核参数 `net.ipv4.tcp_fastopen` 的服务端位。内核设置写入 `/etc/sysctl.d/99-vless-reality-tfo.conf`，重启后仍生效。关闭或卸载时，只清理带有本脚本标记的设置文件，并尽可能恢复修改前的内核值；若内核值后来被其他程序改动，脚本会保留当前值并提示。

TFO 只影响新建 TCP 连接。服务端开启 TFO 时，新生成的 `vless://` 链接会附带 `tfo=1`，关闭时不附带。该参数是部分客户端识别的扩展参数，不在通用 VLESS 分享链接字段中；导入后请检查客户端是否真的开启 TFO，不识别的客户端需手动开启。部分网络对 TFO 的兼容性较差，因此默认关闭。

切换 TFO 会重启 Xray。如果 SSH 连接经过这个 VLESS 节点，重启可能切断当前 SSH 会话；建议通过 VPS 的直连 SSH 操作。切换由 systemd 后台任务完成，断线后任务仍会继续。重连后运行 `vless-reality status` 核对结果；失败详情可用 `journalctl -u vless-reality-tfo -n 30 --no-pager` 查看。

## VLESS Encryption

默认关闭，客户端 `encryption=none` 与服务端 `decryption=none` 对应；REALITY 仍会加密客户端到 VPS 的传输。开启时脚本调用 Xray 官方 `xray vlessenc`，选用较短的 X25519 认证参数对（混合密钥交换仍包含 ML-KEM），将服务端 `decryption` 写入 Xray 配置，并把配套的客户端 `encryption` 记录在节点安装记录和新 `vless://` 链接中。REALITY、Vision 和 TFO 设置不变。

三种模式只改变 VLESS Encryption 握手数据的外观，必须在客户端和服务端保持一致：

| 模式 | 区别 |
| --- | --- |
| `native`（默认） | 使用原始格式；适合当前外层已有 REALITY 的节点。 |
| `xorpub` | 在原始格式上隐藏公钥部分。 |
| `random` | 隐藏记录头，流量外观看起来更像随机数据。 |

安装后运行菜单第 17 项可输入新模式，也可执行 `vless-reality vlessenc on random` 等命令切换。仅运行 `vless-reality vlessenc on` 时，已开启的节点保持原模式，未开启的节点使用 `native`。

开启或关闭后旧客户端链接会失效，运行 `vless-reality show` 获取新链接并重新导入；客户端必须支持 VLESS Encryption。建议使用 VPS 直连 SSH 或服务商控制台操作；切换会重启 Xray，若 SSH 经过此节点，可能断线。后台任务会继续执行并验证或回滚。重连后用 `vless-reality status` 查看结果，失败日志见 `journalctl -u vless-reality-enc -n 30 --no-pager`。卸载节点时会清理这些参数和链接。

卸载会先停止并禁用本脚本创建的 Xray 服务，然后恢复本脚本设置的 TFO 内核参数，删除 Xray 程序、配置、安装记录、节点链接、管理脚本、快捷命令、配置备份和可识别的中断临时文件，核验服务与专用账号是否仍存在，最后卸载本脚本安装的软件包。任一步失败会报错，并尽可能保留安装记录，便于修正问题后重试。

若 `/usr/local/etc/xray` 中有后来新增的其他文件，脚本会保留这些文件及所在目录并提示，不会递归删除。基础工具（如 `curl`、`jq`）、systemd 日志、云安全组规则、系统防火墙规则和客户端中的节点不会删除；这些并非本脚本独占的文件或设置。

导入链接同时保存在 `/root/vless-reality-link.txt`，其中包含 UUID，请不要发布到 GitHub、聊天或截图中。

## 客户端要求

客户端需要支持 VLESS、REALITY 和 uTLS 指纹。默认 TCP 节点还需要支持 `xtls-rprx-vision`。导入后应确认这些关键参数：

```text
network: tcp
security: reality
flow: xtls-rprx-vision
fingerprint: chrome
SNI: 安装时选择的伪装域名
public key / short id: 使用脚本输出值
```

XHTTP 节点改为 `network: xhttp`，Flow 留空，Path 使用导入链接的值，Mode 为 `auto`。如果开启 VLESS Encryption，还需要客户端支持链接中的 Encryption 参数。

## 文件位置

```text
/usr/local/bin/xray                     Xray-core
/usr/local/etc/xray/config.json         服务端配置
/etc/systemd/system/xray.service        systemd 服务
/root/vless-reality-setup.sh            管理脚本
/usr/local/bin/vless-reality            快捷命令
/root/vless-reality-link.txt            客户端导入链接
```

本脚本不会自动修改 UFW、iptables、云安全组或 DNS。
