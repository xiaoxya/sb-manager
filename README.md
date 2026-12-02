# sing-box Manager

面向 Debian / Ubuntu 的 sing-box 部署、节点管理、智能分流及维护工具。支持单 VPS、双 VPS 和多落地出站架构，不限制服务器所在地区。

**当前版本：v2.4.24** · 目标核心版本：sing-box 1.14.x · Bash / systemd

## 功能

- 独立代理、入口中转、落地服务三种部署模式，支持多个出站节点和自定义标签。
- 入站协议向导、原生 JSON 导入、节点分享链接和二维码。出站支持分享链接导入、导出及 TCP、UDP 测试。
- 智能分流、全局直连、全局中转及分流配置导入导出。支持自定义规则、远程规则集和 26 项预设。
- 按入站或出站 tag 跟踪实时日志，查看连接、目标域名和默认出口网卡月流量。
- 管理 Cloudflare 固定隧道、TLS 证书、DNS 与 IPv6、BBR 和 REALITY 防护。
- 查看本地和远程稳定版核心，独立更新核心或管理器。配置变更支持备份、校验及失败时尝试回滚。

## 安装

建议使用 Debian 12/13 或 Ubuntu 22.04/24.04（amd64 或 arm64）。安装需要 root、运行中的 systemd，以及对软件仓库和 GitHub 的访问。容器型 VPS 还需具备运行 sing-box 的权限。

先切换到 root（已是 root 则跳过）：

```bash
sudo -i
```

下载安装管理器（生产环境建议先审阅下载的脚本）：

```bash
curl -fsSL https://raw.githubusercontent.com/xiaoxya/sb-manager/main/sb.sh -o /tmp/sb.sh &&
  bash -n /tmp/sb.sh &&
  bash /tmp/sb.sh install-manager
```

新服务器安装核心及依赖（含 Python 3，菜单需要它）：

```bash
sb update
sb
```

### 核心管理与管理器更新

进入「01 核心管理」即显示本地核心版本和 SagerNet/sing-box 的 GitHub 最新稳定版。当次页面查询一次远程版本，选择「02 更新核心」完成安装或更新后会刷新本地版本。远程查询失败时，页面仍可使用。命令 `sb core-version-check` 无需 root，可查看比较结果及上游发布页面。

「02 更新核心」和 `sb update` 调用上游安装程序，版本随上游发布变化。主菜单「20 更新管理器」和 `sb self-update` 更新 `/usr/local/bin/sb`，会先检查下载的脚本并询问是否备份替换。已有节点仅更新管理器时，直接运行 `sb self-update` 即可。 [sing-box 官方安装程序](https://sing-box.app/install.sh)

## 部署模式

| 模式 | 快捷命令 | 说明 |
| --- | --- | --- |
| 独立代理 | `sb init-standalone` | 单 VPS，本机直连，不需要落地机 |
| 入口中转 | `sb init-entry` | 客户端入口，可选择立即配置中转或稍后添加 |
| 落地服务 | `sb init-landing` | 接收中转及普通客户端连接 |

### 单 VPS

```bash
sb init-standalone
sb info
sb status
```

输入公网 IP 或域名、内部监听端口、TLS SNI、REALITY 目标域名，并按提示选择启用的入站。

### 双 VPS / 多落地 VPS

```mermaid
flowchart TD
    C[客户端] --> E[入口 VPS]
    E -->|普通流量| D[本机直连]
    E -->|按规则| A[落地 VPS A]
    E -->|按规则| B[落地 VPS B]
```

先在每台落地机安装管理器和核心，然后执行：

```bash
sb init-landing
sb info
curl -4fsS https://api.ipify.org; echo
```

记录公网地址、映射端口、AnyTLS 的 `relay-client` 用户密码、TLS SNI、SHA256 Base64 公钥指纹及实际公网出口 IP。

在入口机执行：

```bash
sb init-entry
sb relay
sb test-route
```

初始化时可选择配置落地节点，并选择是否启用 AI / Crypto / Web3 / TikTok 预设分流。中转测试通过后才应用配置。若暂不配置中转，默认本机直连；之后使用 `sb outbounds` 添加节点，使用 `sb rules` 管理规则。

### 默认端口

| 入站协议 | 独立 / 入口 | 落地 |
| --- | --- | --- |
| Hysteria2 (UDP) | 443 | 21196 |
| AnyTLS (TCP) | 59007 | 59007 |
| VLESS REALITY (TCP) | 443 | 不提供 |
| SS2022 (TCP/UDP) | 不提供 | 18834（可选） |

表中端口为初始化默认值。三种模式还可选择启用 Snell。NAT VPS 的公网端口映射和上游防火墙由用户管理。公网端口与内部监听端口不同时，客户端使用公网端口。

## 主菜单

执行 `sb` 打开界面。终端较窄时会使用单列，运行 `NO_COLOR=1 sb` 可关闭菜单配色。

| 服务与节点管理 | 系统与网络管理 |
| --- | --- |
| 01 核心管理 | 11 Argo 隧道管理 |
| 02 入站节点管理 | 12 DNS 与 IPv6 管理 |
| 03 出站节点管理 | 13 网络性能优化 |
| 04 智能分流管理 | 14 流量与连接监控 |
| 05 启动服务 | 15 安全防护管理 |
| 06 停止服务 | 16 日志管理 |
| 07 重启服务 | 17 系统维护 |
| 08 服务状态 | 18 备份与恢复 |
| 09 REALITY 管理 | 19 磁盘管理 |
| 10 TLS 证书管理 | 20 更新管理器 |
| 00 退出管理工具 | 99 彻底卸载服务 |

`sb menu 01` 打开核心管理，`sb menu 16` 打开日志管理。直接传入数字时会走旧版快捷入口，例如 `sb 01` 会进入核心安装或更新流程。

## 入站节点管理

主菜单「02 入站节点管理」或 `sb inbounds` 提供初始化和单节点维护。已有部署可通过「05 添加协议入站」「06 删除指定入站」「07 修改监听端口」维护节点。「09 设置公网地址」用于修改分享链接中的连接地址。

| 入口 | 用途 |
| --- | --- |
| 05 添加协议入站 | 支持 Hysteria2、AnyTLS、VLESS REALITY、Shadowsocks 2022、Snell、VLESS WebSocket、VLESS TCP + TLS、Trojan TLS、TUIC v5 和认证 SOCKS5 / HTTP（Mixed）。 |
| 05 → 11 导入原生入站 JSON | 导入单个入站对象，检查标签、身份验证和监听端口。配置引用的证书等文件须已在本机就位。 |
| 08 查看节点信息 | 查看指定节点、复制完整 URI、生成终端或 PNG 二维码，以及导出配置或链接。生成二维码时可按提示安装 `qrencode`。 |

VLESS WebSocket 默认启用 TLS。关闭 TLS 时，默认监听 `127.0.0.1:8080`，适合可信内网或 TLS 反代回源。回环监听的节点会跳过普通公网分享链接。

节点详情可为受支持的协议生成 v2rayN / Xray 和 sing-box 指纹链接。VLESS TLS 和 Trojan TLS 的 Xray 链接使用叶证书 SHA-256 指纹，证书续期后需要重新导出。sing-box 指纹链接使用公钥 SPKI SHA-256。链接、二维码和导出的配置均可能包含认证信息。

## 出站节点管理

`sb outbounds` 或主菜单「03 出站节点管理」。

```text
01 查看出站详情       07 测试全部出站
02 添加出站           08 分享链接导入
03 修改出站           09 导出出站节点
04 删除出站           10 中转测试
05 测试指定出站       11 UDP 转发测试
06 设置默认出站       12 协议综合测试
00 返回
```

添加节点时可自定义标签，例如 `relay-jp`。手动配置支持 AnyTLS、Shadowsocks、Hysteria2、VLESS、Snell、Trojan、TUIC、SOCKS5 和 HTTP。TLS 节点可使用公信证书或受支持的公钥指纹，Hysteria2 可配置 Salamander 混淆。

「08 分享链接导入」可导入 VLESS、AnyTLS、Hysteria2、Shadowsocks、Trojan、TUIC、SOCKS5 和 HTTP URI，支持范围取决于链接的传输方式和参数。「09 导出出站节点」在分享链接经解析核对后导出 URI，无法完整表示的节点导出原生 JSON。新增节点连通性验证失败时，可输入 `SAVE` 保存备用节点。修改已有节点需通过连通性验证。

```bash
sb test-outbound relay-jp
sb test-outbound relay-jp 203.0.113.10
```

第二条命令额外校验出口 IP，请将示例地址替换为实际出口。删除出站前应解除活动配置和已保存策略中的引用。`direct` 为保留出站。独立测试针对单个出站，链式 `detour` 需结合实际配置验证。

## 分流规则管理

`sb rules` 或主菜单「04 智能分流管理」。

```text
01 查看规则                13 设置默认出站
02 添加/修改/删除/排序规则  14 切换分流模式
05 启用/禁用规则           15 测试域名/IP
07 添加预设规则集          16 实时日志
08 自定义规则集管理        17 导入配置
                           18 导出配置
                           19 修复规则下载
                           00 返回
```

02 和 08 进入同一个基础管理子菜单，支持查看、添加、修改、删除及排序规则，添加远程规则集、删除未引用规则集和设置默认出站。

### 自定义规则

| 匹配类型 | 示例 |
| --- | --- |
| domain | chatgpt.com |
| domain_suffix | openai.com |
| domain_keyword | netflix |
| domain_regex | `^api\..*` |
| ip_cidr | 203.0.113.0/24 |
| rule_set | geosite-ai |

多个匹配值使用英文逗号分隔。目标可选现有出站标签或 reject（拒绝）。规则索引从 0 开始，先匹配的终止规则优先。不要随意移除或移动基础嗅探、解析和私网拒绝规则；IP 匹配需注意域名解析位置。

例如将 Netflix 走日本出站：添加 domain_suffix 规则，匹配值 `netflix.com,nflxvideo.net,nflximg.net`，目标 `relay-jp`。

### 预设规则集

| 类别 | 选项 |
| --- | --- |
| AI | 01 AI 全部、02 OpenAI、03 Claude、04 Gemini |
| Crypto / Web3 | 05 Crypto / Web3 全部、06 Binance、07 OKX |
| 流媒体 | 08 TikTok、09 Netflix、10 YouTube、11 Disney+、12 Spotify、13 Twitch |
| 网络服务 | 14 Telegram、15 Twitter/X、16 Discord、17 GitHub、18 Google、19 Microsoft、20 Apple、21 Cloudflare |
| 其他 | 22 国外游戏、23 Speedtest、24 广告拦截、25 中国大陆域名、26 中国大陆 IP |

支持输入 `01,05,08` 批量选择同一目标出站，每项需确认。对应上游文件不可下载，或同一预设已配置相同目标时，会跳过该项。

预设规则集默认每 24 小时更新。 [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat)

自定义远程规则集支持 HTTPS URL、binary (.srs) 或 source (.json) 格式。先添加唯一规则集标签，再添加 rule_set 匹配规则绑定目标出站。

### 分流模式

- smart：智能分流，恢复切换前保存的活动规则及默认出口。
- direct：全局本机直连。
- relay：全局指定中转出站。

切换全局模式保留基础嗅探、解析及私网拒绝规则。修改智能分流规则前应切回 smart。默认不配置中转失败时的自动直连回退。

### 导入 / 导出

导出包含 route.rules、route.rule_set、route.final 和策略元数据；默认文件为 /root/sb-routing-时间戳.json。

导入仅替换活动规则、规则集和默认出口，不导入禁用规则元数据，也不替换本机 DNS 或出站。迁移前应先配置对应出站标签及 HTTP Client，检查兼容性。导出的规则 URL 可能含访问令牌，请勿公开。

## 常用命令

| 命令 | 功能 |
| --- | --- |
| `sb --help`、`sb --version` | 查看帮助或管理器版本 |
| `sb update` | 安装或更新 sing-box 核心 |
| `sb core-version-check` | 对比本地核心与上游稳定版 |
| `sb self-update` | 从 GitHub 更新管理器 |
| `sb inbounds`、`sb outbounds` | 入站、出站节点管理 |
| `sb init-standalone`、`sb init-entry`、`sb init-landing` | 单机、入口、落地初始化 |
| `sb start`、`sb stop`、`sb restart`、`sb status` | 启停、重启或查看服务 |
| `sb info`、`sb port`、`sb public-address` | 查看入站参数，修改监听端口或公网地址 |
| `sb import-outbound`、`sb export-outbound` | 导入分享链接或导出出站节点 |
| `sb relay`、`sb test-outbound TAG [出口IP]` | 中转或指定出站的连通性测试 |
| `sb udp-test TAG [次数] [new/reuse/both]` | 测试指定出站的 UDP DNS 转发 |
| `sb rules`、`sb test-route`、`sb fix-rules` | 管理或测试分流，修复规则下载配置 |
| `sb logs`、`sb menu 16` | 实时总日志或按节点查看日志 |
| `sb monitor [类别]` | 流量与连接监控 |
| `sb argo`、`sb argo-stability` | 固定隧道管理、稳定性诊断 |
| `sb dns`、`sb cert`、`sb security` | DNS 与 IPv6、证书、REALITY 防护 |
| `sb backup`、`sb restore` | 创建备份或恢复配置 JSON |
| `sb env`、`sb diagnose`、`sb fix-perm` | 环境检查、综合诊断、修复权限 |
| `sb disk`、`sb clean`、`sb bbr` | 磁盘检查、系统清理、BBR 管理 |
| `sb syntax-check`、`sb core-check`、`sb uri-test` | 语法、核心配置及分享链接解析检查 |

旧命令 `sb init-hk` 和 `sb init-tw` 分别对应入口和落地初始化。

## 日志管理

在主菜单选择 16「日志管理」，或运行 `sb menu 16`。

| 编号 | 选项 | 说明 |
| --- | --- | --- |
| 01 | 总日志 | 显示 sing-box 服务最近 30 条日志，并持续刷新。也可运行 `sb logs`。 |
| 02 | 按入站节点查看 | 从当前配置选择入站，列表显示完整 tag 和协议类型。 |
| 03 | 按出站节点查看 | 从当前配置选择出站，列表显示完整 tag 和协议类型。 |
| 04 | 日志级别 | 调整 sing-box 日志详细程度。 |
| 05 | 限制日志容量 | 将系统级 journald 持久日志和运行时日志上限分别设为 100 MB 和 50 MB。 |

节点视图从最近 30 条服务日志开始，精确匹配方向、协议及完整 tag。入站视图按同一服务进程内的请求 ID 关联记录。出站视图逐条匹配所选 tag，并按请求 ID、连接目标和 TCP/UDP 类型补显示可确认的入站、路由及 DNS 前序记录。AnyTLS 等复用连接可能让多个子连接共享同一个 ID，目标缺失或并发连接无法区分时，只显示可按 tag 确认的出站记录。缓存有上限，显示范围取决于当前日志级别和 journal 中的实际记录。没有请求 ID 的记录仍可直接按节点匹配。若出站组只由实际拨号成员写入日志，可选择对应成员查看。

实时查看保留日志原有颜色。在总日志中按 `Ctrl+C` 返回日志管理，在节点日志中按 `Ctrl+C` 返回节点列表。日志查看为只读操作。

## 测试与监控

```bash
sb relay
sb test-route
sb monitor
```

分流测试通过独立的临时 Mixed 入站及缓存数据库请求 HTTPS 目标，监听地址为 `127.0.0.1`，候选端口为 10895–10897。它从日志读取实际出站标签。自定义模式显示检测结果，由用户判断规则是否符合预期。按入站匹配的规则可能对临时入口和正式入口给出不同结果。

「03 出站节点管理 → 11 UDP 转发测试」通过隔离的 SOCKS5 会话发送 UDP DNS 请求。默认每目标 3 次，支持 1–20 次以及新建、复用和对比三种会话模式。该功能衡量 DNS 请求的成功率和延迟。

主菜单「14 流量与连接监控」或 `sb monitor` 提供分类实时日志、历史目标次数统计、TCP 连接和网卡速率。常用分类有 `all`、`anytls`、`hysteria2`、`reality`、`argo`、`ai`、`crypto`、`tiktok` 和 `relay-client`。域名分类按关键词匹配，用户名筛选取决于日志是否包含用户名。

「14 流量与连接监控 → 18 启用月流量统计」配置 vnStat。「19 查看月流量详情」查看默认出口网卡收发总量，包含同网卡上的其他业务。月统计从 vnStat 开始采样时累积。

## Argo 固定隧道

使用主菜单「11 Argo 隧道管理」或 `sb argo`。先在 Cloudflare 控制台创建远程管理隧道，并将公网域名的回源地址设为 `http://127.0.0.1:18080`。如果使用其他端口，控制台和脚本向导必须填写同一个端口。

「02 配置固定隧道及 WS 入站」创建 `argo-vless-in` 回环节点，并使用 connector token 配置 `sb-argo.service`。「04 查看分享链接」获取公网 VLESS WebSocket TLS 链接，「13 公网节点测试」沿公网路径验证连接。

状态页的健康读数来自连接器的 `/ready`。遇到 `connection refused` 时，核对 Cloudflare 回源端口、sing-box 入站端口和实际监听状态。

## DNS、证书与安全防护

| 主菜单 | 常用功能 |
| --- | --- |
| 10 TLS 证书管理 | Certbot 签发、导入和部署证书，设置自动续期与独立证书绑定，检查指纹或恢复备份证书。 |
| 12 DNS 与 IPv6 管理 | 更改解析策略、配置主备 DNS、测试连接、恢复原配置，以及管理系统 IPv6 和路由拦截。 |
| 13 网络性能优化 | 查看网络环境、管理 BBR 与 fq、查看网卡速率。 |
| 15 安全防护管理 | 在指定 REALITY TCP 端口上使用 Fail2ban，管理阈值、白名单和封禁。 |

「12 DNS 与 IPv6 管理 → 20 一键 IPv4-only 模式」会调整系统 IPv6、DNS 和路由。从 IPv4 SSH 执行，以免当前连接随 IPv6 停用而中断。

## 配置与备份

```text
/usr/local/bin/sb
/etc/sing-box/
├── config.json
├── sb-host
└── cert/
    ├── fullchain.pem
    └── server.key
/var/lib/sing-box/cache.db
/var/lib/sb-manager/
├── sb-policy.json
└── acme/
/etc/sb-argo/
/root/sb-backups/
```

`sb backup` 备份整个 `/etc/sing-box`，并在策略文件存在时一并备份 `/var/lib/sb-manager/sb-policy.json`。`sb restore` 恢复 `config.json`，证书、策略元数据和公网地址需分别核对。完整迁移还需另行备份使用中的 Argo、ACME 和其他独立状态。备份包含认证信息和私钥。

应用节点或分流变更时，脚本会校验配置、备份已有配置并重启 sing-box。发生故障时会尝试回滚。完成后可用 `sb status` 和实际客户端连接确认服务状态。

主菜单「99 彻底卸载服务」及 `sb uninstall-service` 会在输入 `PURGE` 确认后删除本地配置、证书、管理器及 `/root/sb-backups`。旧命令 `sb uninstall-manager` 也执行同一操作。先将需要的备份复制到其他位置。

## 安全与已知限制

- 初始化生成的自签 ECDSA P-256 证书有效期为 3650 天。已有完整共享证书会被复用。使用旧 `privkey.pem` 布局时，先核对证书路径再重新初始化。
- AnyTLS 和 Hysteria2 的通用分享链接带有 `insecure=1`。需要验证证书时，可使用受客户端支持的公钥指纹链接或配置可信证书。
- 重新初始化会生成新的节点认证信息，并替换原有非 Argo 入站、出站、分流和 DNS 配置。已有配置时需输入 `REINIT` 并再次确认。
- 日志容量、系统时间、BBR 和系统 IPv6 属于主机级设置。前台调试会暂时停止 sing-box 服务。
- 脚本面向 sing-box 1.14.x。第三方客户端、真实多 VPS 部署及系统维护操作仍需按实际环境验证。

## 常见故障

```bash
sing-box check -c /etc/sing-box/config.json
sb status
journalctl -u sing-box -n 50 --no-pager
```

证书权限问题可运行 `sb fix-perm`。规则下载配置问题可运行 `sb fix-rules`。中转失败时，核对公网端口映射、密码、SNI、指纹和实际出口。分流可用 `sb test-route` 在隔离实例中诊断。需要查看服务的前台输出时，使用「17 系统维护 → 03 前台调试」。

## 自动化检查

GitHub Actions 运行 Bash 语法、核心版本菜单、分享链接解析、二维码、日志及月流量回归检查。Linux amd64 和 arm64 作业使用上游稳定核心检查示例配置和本机 TCP / UDP 回环互通。 [查看 Manager checks](https://github.com/xiaoxya/sb-manager/actions/workflows/check.yml)

## 项目链接

- [sing-box 官方文档](https://sing-box.sagernet.org/)
- [MetaCubeX 规则集](https://github.com/MetaCubeX/meta-rules-dat)
- [问题反馈](https://github.com/xiaoxya/sb-manager/issues)
- [MIT 许可证](LICENSE)

## 版本记录

以下条目按版本记录发布时的命令、菜单和验证情况。日常操作以本文上半部分的当前指南为准。

### v2.2.1 界面与管理器更新

已有 v2.2.0 用户先按上方安装命令更新管理器；之后可执行 `sb self-update` 或选择主菜单 35。下载后执行 Bash 语法检查并提示备份替换。更新完成后退出旧菜单，再运行 `sb`。管理器更新不会主动修改代理配置或重启服务。

终端颜色默认自动检测，执行 `NO_COLOR=1 sb` 可使用纯文本菜单。终端宽度不足 90 列时自动使用单列。分流模式状态基于当前配置及保存的策略推断，不是实际流量测量。

### v2.2.2

`sb info`（菜单 08）新增 VLESS REALITY TCP 分享链接，自动读取 UUID、SNI、Flow、Short ID，并计算公钥。若公网端口与内部监听端口不同，请手动调整链接端口。未设置公网连接地址时先使用菜单 34 设置。非 TCP REALITY 暂不生成链接。

### v2.2.3

出站管理（菜单 10）新增 VLESS TCP REALITY 和 TLS。添加时输入 `vless`，填写服务器、端口、UUID、安全类型、Flow 和 SNI；REALITY 还需公钥、Short ID、uTLS 指纹。普通 TLS 使用系统证书验证。支持添加、修改、删除、测试和分流绑定；暂不支持 WS、gRPC、HTTPUpgrade 等非 TCP 传输，也不支持直接导入分享链接。应用前会执行原有中转测试及配置检查。

### v2.2.4 Snell 支持

新增 Snell 入站（服务端 v5/v6）和出站（客户端 v4/v6）。初始化三种模式时可选启用，也可在已有服务器通过 `sb add-snell`（现已整合到主菜单 02 → 05）追加 Snell 入站。默认 TCP 8443，需自行开放防火墙及 NAT 映射。节点信息显示 PSK 等连接参数，请勿公开。添加出站时选择 `snell`，配置 PSK、版本等参数，测试通过后再应用。v5 服务端可使用 v4 兼容客户端；不支持 v5 QUIC 模式。需要支持 Snell 的 sing-box 1.14.x 核心。尚未完成实机验证；分享链接导入见 v2.2.5。

### v2.2.5 分享链接导入

进入主菜单 10 → 08，或执行 `sb import-node`（别名 `sb import-outbound`）。输入唯一出站标签，再粘贴单条链接；认证信息不回显。支持 VLESS REALITY/TLS TCP/RAW、AnyTLS、Hysteria2 (`hy2://` / `hysteria2://`)、Shadowsocks/SS2022 (`ss://`，无插件)。支持 URL 编码、Base64 认证、IPv6 方括号地址及 HY2 Salamander 混淆。非 TCP VLESS、订阅链接、SS 插件和 Snell 分享链接暂不支持；Snell 仍可手动配置。

AnyTLS/HY2 可补充 Base64 SPKI SHA256 公钥指纹；若链接关闭证书验证且未修正，会要求风险确认。VLESS 拒绝关闭证书验证。解析结果隐藏密码和 UUID。可选填写预期出口 IP，连接测试成功后才提示应用，沿用配置检查、备份及失败回滚流程。新增出站不会自动修改分流规则。实际连接兼容性须在 VPS 验证。

### v2.2.6 安装服务与 BBR 管理

主菜单 02（`sb inbounds` / `sb install-service`）包含首次部署、查看入站、添加入站和删除入站。已有入站时菜单拒绝重新初始化。新增 HY2、AnyTLS、VLESS REALITY、SS2022、Snell 入站时保留其他节点及出站、路由；删除按标签操作，检查引用并至少保留一个入站。直接命令 `sb add-inbound`、`sb delete-inbound`。修改需确认，会校验配置、备份并重启服务；旧的直接初始化命令仍存在，不要在生产配置上误用。新证书可能在取消或失败后留存，删除入站不会删除证书。

主菜单 26 或 `sb bbr` 支持查看、启用 BBR + fq、恢复原运行时设置。持久化文件 `/etc/sysctl.d/99-sb-bbr.conf`，原设置记录 `/var/lib/sb-manager/bbr-original`。依赖内核支持和 sysctl 权限，容器可能无法修改；其他系统 sysctl 配置可能影响重启后的最终值。BBR 仅影响 TCP。当前尚未完成实机测试。

### v2.2.7

移除主菜单 36 的独立 Snell 入站添加选项，统一通过 02 安装服务 → 05 添加协议入站 → snell 管理。保留 `sb add-snell` 快捷命令兼容旧用法。

### v2.2.9 帮助与出站导出

`sb --help` / `sb -h` / `sb help` 查看命令帮助，`sb --version` / `sb -v` 查看版本，均无需 root。菜单 08 / `sb info` 仅显示入站节点信息，不再附加出站配置。

菜单 10 → 09 或 `sb export-outbound`（别名 `sb export-node`）导出单个或全部出站为原生 JSON 对象 `{"outbounds":[...]}`。默认路径 `/root/sb-outbounds-年月日-时分秒.json`，不覆盖已有文件，权限 600。导出包含认证信息，需确认并妥善保存。该文件并非完整 sing-box 配置，也不能直接通过分享链接导入菜单导入。导出不修改运行配置或重启服务。

### v2.2.10 出站分享链接优先导出

菜单 10 → 09 或 `sb export-outbound` 支持单个或全部出站。优先生成 VLESS REALITY/TLS TCP、AnyTLS、Hysteria2、Shadowsocks/SS2022 分享链接，并使用内置导入解析器进行配置往返一致性检查；无法完整转换的节点（含 Snell、direct 或额外高级字段）回退至原生 JSON。输入路径前缀后按需生成 `.txt`（每行一条链接）及 `.json`（仅回退节点，格式 `{"outbounds":[...]}`）。文件权限 600，不覆盖已有文件，可确认后在终端显示分享链接。导出含认证信息，请妥善保管。默认链接格式的客户端兼容性尚未实机验证。导出不修改代理配置或重启服务。

### v2.2.11 环境检测与 Argo 固定隧道

`sb env` 查看操作系统、AMD64/ARM64 架构、内核、虚拟化、systemd、软件依赖、内存磁盘及 BBR 状态。核心安装前执行 Debian/Ubuntu、软件包架构及 systemd 检查。主菜单显示系统及 Argo 状态。

主菜单 36 或 `sb argo` 管理 Cloudflare 固定隧道。需要在 Cloudflare 控制台预先创建 remotely-managed Tunnel、获取 connector token，并添加公网 hostname 路由到 HTTP `http://127.0.0.1:18080`（或自行选择的本地端口）。脚本通过官方 APT 仓库安装 cloudflared，创建独立 VLESS WS 回环入站、随机 UUID、WS 路径及 `sb-argo.service`，令牌保存在 `/etc/sb-argo/token`（600）。菜单可查看链接、启停、日志及删除本地配置。删除不会删除云端隧道。普通 HTTP Tunnel 不承载 REALITY、HY2、AnyTLS、Snell 或 SS 原生协议。本版不含临时 Quick Tunnel、云端 DNS 自动创建或 WS 出站分享链接导入。应用入站会重启 sing-box；连接器启动失败时可能保留已添加入站，需检查日志或删除。尚未进行 ARM64/Argo 实机验证。

### v2.2.13 管理器自动重载

主菜单 35 更新成功后由父进程执行 exec 自动加载新版，无需退出再运行 sb。交互式 `sb self-update` 同样自动打开新版菜单；非交互环境成功后正常返回。下载、版本标识、Bash 语法、暂存及备份检查通过后才使用同目录原子替换，取消或失败保留原文件。磁盘已有新版而当前运行版本较旧时直接重载。首次从旧版升级到 v2.2.13 仍可能需要手动退出重开一次，因为旧版尚未具备重载逻辑。不修改 sing-box 核心或代理配置，不重启服务。

### v2.2.14 公网地址自动检测

初始化及菜单 34（`sb public-address`）自动检测 VPS 公网出口 IP，优先 IPv4，失败时尝试 IPv6；使用多个 HTTPS 接口、请求超时及 IP 格式校验。首次安装以检测结果为默认，已有保存地址优先保留，输入 `auto` 使用检测结果，也可手动指定 IP 或域名。检测绕过 curl 代理环境变量，但不代表能绕过系统透明代理。NAT VPS 的出口 IP 不一定是入站连接地址，需以供应商分配的地址为准。菜单 34 仅修改分享链接使用的地址，不重启服务。

### v2.2.15 卸载管理器

主菜单底部新增 `99 卸载管理器`，与 `00 退出管理工具` 并列。快捷命令 `sb uninstall-manager` 或 `sb 99`，输入 `UNINSTALL` 确认后仅删除 `/usr/local/bin/sb` 并退出菜单。保留 sing-box 核心、运行服务、入站出站配置、证书、规则、BBR、Argo 和所有备份。上述为 v2.2.15 历史行为；从 v2.2.16 起，99 和 uninstall-manager 改为彻底卸载，请见下文。

### v2.2.16 彻底卸载服务（破坏性操作）

主菜单 99 改为彻底卸载服务，快捷命令 `sb uninstall-service` 或 `sb 99`；旧命令 `sb uninstall-manager` 也改为彻底卸载。必须输入 `PURGE` 确认。操作会停止 sing-box、sb-argo，卸载 sing-box 软件包、清理已知核心和 unit、删除配置、证书、缓存、管理器状态、默认导出文件及历史备份，最后删除管理器。恢复有记录的 BBR 原值并移除专用 journald 限额。cloudflared 在无其他用途且来源明确或经确认时卸载；若共享则保留及保留其软件源。系统时间同步服务单独询问确认；通用依赖、公共系统日志、云端 Tunnel/DNS 和自定义路径导出文件不强制清除。旧版本未记录所有软件安装来源，无法保证识别任意手工安装残留。卸载可能中断代理及依赖代理的 SSH，务必先独立连接并备份必要数据。失败不继续删除管理器；不保证整个卸载事务可回滚。尚未完成实机卸载测试。

### v2.2.17 Argo 网络与健康管理

新增固定隧道默认 `--edge-ip-version 4 --protocol auto`，基于 ARM VPS 上强制 IPv4 后四条 QUIC 连接成功注册的实测。菜单 36 新增 09 重启连接器、10 设置传输协议（auto/quic/http2）、11 设置边缘 IP 版本（auto/4/6）、12 网络环境检测（IPv4 TCP 7844 测试及当前进程 QUIC 预检查日志）、13 公网 VLESS WS TLS 端到端出口测试、14 IPv4 自动修复（IPv4 + auto）。启动验证使用本地 metrics 服务 `/ready`，尝试读取 HA 连接指标；历史注册连接数不等于实时连接数。若 metrics 不可用则报告健康未确认。网络参数通过 `network.conf` 覆盖，兼容已知手工配置，拒绝覆盖未知 ExecStart 或自定义内容；新配置健康检查失败时尝试恢复旧配置。单独删除 Argo 或彻底卸载时清理该已知覆盖文件，保留其他未知覆盖文件。仅更新管理器不会主动重启 Argo 或覆盖已有设置。公网测试不修改正式配置。新版管理逻辑尚未实机验证。

### v2.2.18 DNS 与 IPv6 管理

主菜单 37 或 `sb dns`：查看 DNS 配置、检测 IPv4/IPv6 公网 HTTPS、自动推荐解析策略、手动设置 ipv4_only/prefer_ipv4/ipv6_only/prefer_ipv6、设置 local/UDP/TCP DNS、系统 DNS 解析测试及查看近期 sing-box DNS 错误、恢复原始 DNS 配置。首次修改保存 `/var/lib/sb-manager/dns-original.json`，沿用配置备份、校验与应用失败回滚机制。保留出站专用 resolver，不禁用系统 IPv6，不拦截直接请求 IPv6 地址。设置服务器仅替换唯一的 local-dns 标签所对应的服务器；不提供 DoH/DoT 或多服务器配置。恢复 DNS 段及默认 resolver，并恢复仍匹配的 resolve 规则策略。自动检测仅反映检测端点当前可达性，应用前需要确认。更新管理器不会主动改变 DNS 或重启服务。新功能尚未 VPS 实机测试。

### v2.2.19 DNS 服务商预设及加密 DNS

菜单 37 → 08 新增系统 DNS、Cloudflare、Google、Quad9、AdGuard、阿里云、DNSPod、自定义预设，支持 UDP/TCP/DoH/DoT/DoQ/DoH3（按预设限制未确认支持的组合）。自定义支持 IPv4/IPv6 地址、端口、TLS SNI、HTTPS 路径，不接受完整 URL；加密 DNS 使用证书验证及 IP 直连以避免引导解析循环。可保存备用服务器 sb-dns-secondary，菜单 11 手动交换主备，不提供自动故障转移。菜单 12 通过临时 sing-box 实例分别测试主备 HTTPS 连通及总耗时并显示 DNS 日志，不是纯 DNS RTT。配置应用沿用备份、语法校验及回滚流程；已有备用标签时拒绝重复添加。更新管理器不重启服务，不改变 DNS 设置。尚未实机验证各协议及服务商组合。

### v2.2.20 菜单对齐及系统 IPv6 管理

统一双列菜单最小左列宽度为 36 个终端字符单元，保留中文宽度计算及窄终端单列显示，平衡 DNS 菜单两列。菜单 37 新增 13 系统 IPv6 状态、14 禁用系统 IPv6、15 恢复原始接口状态、16 启用系统 IPv6。首次操作记录 `/var/lib/sb-manager/ipv6-original.json`，写入 `/etc/sysctl.d/99-sb-ipv6.conf` 持久化配置，失败尝试恢复操作前的状态。彻底卸载时恢复有记录的 IPv6 设置。禁用操作需输入 DISABLE，可能中断 IPv6 SSH 及依赖 ::1 的服务；容器可能无权限，恢复开关后地址及路由可能需重新获取。存在无原始记录的同名配置时拒绝覆盖。此功能不修改内核启动参数，不自动调整 sing-box DNS 策略；其他系统配置或网络管理器可能覆盖 sysctl。更新管理器本身不改变网络或重启服务。尚未实机验证终端布局及 IPv6 启停。

### v2.2.21 IPv6 路由拒绝与一键 IPv4-only

菜单 37 新增 17 IPv6 拦截状态、18 拦截 IPv6 流量、19 解除 IPv6 拦截、20 一键 IPv4-only 模式。路由使用 `ip_version:6,action:reject,method:default,no_drop:true`，拒绝直接 IPv6 目标，仍可能产生正常拒绝日志。18/19 增删完全匹配的规则，不删除其他不同的 IPv6 规则；分流切换到全局模式时保留该规则，但导入/重建路由或恢复此前保存的智能分流规则可能覆盖它，需重新检查。20 需输入 IPV4ONLY，先校验配置，再禁用系统 IPv6、持久化 sysctl、设置 DNS ipv4_only 和路由拒绝；失败尝试恢复系统状态，配置沿用 apply 回滚。已有 IPv4 Argo 不主动重启，未指定 IPv4 时另行确认网络修复（不属于跨服务原子事务）。恢复通过 19 解除拦截、10 恢复首次 DNS 快照、15 恢复首次系统 IPv6 快照，Argo 参数在菜单 36 单独管理。出站专用 resolver 保留；不保证所有自定义配置、纯 IPv6 节点或代理链可用。请从 IPv4 SSH 操作。更新管理器本身不改变系统网络或服务配置。尚未实机测试。

### v2.2.22 Argo 稳定性诊断

主菜单 36 → 15 或 `sb argo-stability`：新增隧道日志事件统计（非实际断线次数）、近期 GoogleVideo CDN 直连 HTTPS 测试（非真实视频下载）、TCP 网络质量增量采样（非 QUIC 丢包率）、重复公网 VLESS 短请求测试（非持续长连接）、双服务实时日志，以及现有 QUIC/HTTP2 切换入口。诊断默认不改变正式配置或系统网络参数；协议切换需要确认并重启 Argo。尚未实机验证新菜单及诊断命令。

### v2.2.23 YouTube CDN 诊断修复

菜单 36 → 15 → 02：只从实际 inbound/outbound connection to 日志提取最近五个不同的 GoogleVideo 原始目标，排除 DNS CNAME 记录；支持自定义日志范围（1–1440 分钟）与每域名采样次数（1–3）。保留 TLS 验证，分类 curl 错误，HTTP 403/404 视为收到有效 HTTPS 响应而非视频下载成功。显示 DNS、TCP/TLS 阶段耗时、首字节及总耗时，汇总成功样本；按连接 ID 关联视频错误并区分其他 IPv6 历史错误。检测使用 VPS 系统 DNS 和 IPv4 直连，不经过 Argo；持续视频传输与端到端带宽尚未验证。更新不修改服务配置或重启服务。尚未进行 VPS 实机测试。

### v2.2.24 智能分流测试面板

菜单 29 / `sb test-route`：彩色 PASS/FAIL/TEST、域名左对齐、出站地区别名右对齐、逐条输出及汇总。默认测试十个域名，支持自定义域名及直连/中转地区显示名称（默认香港/台湾），兼容 relay-out 与 taiwan-out。使用临时 sing-box 实例发起 HTTPS 请求并读取实际出站日志；PASS 表示符合预设标签且收到 HTTPS 响应，不代表网站业务可用或真实出口地理位置已验证。自定义域名无预期标签时显示 TEST。临时实例不修改正式配置，但依赖原配置可在独立实例中运行；按入站标签匹配的规则可能与正式服务不同。更新管理器不重启服务。尚未实机验证。

### v2.2.25 分流测试修复

修复菜单 29 中五处错误的 Bash 参数展开，并使临时测试实例的 EXIT 清理变量在子 shell 内保持有效，兼容 set -u。正常退出、异常退出及 INT/TERM 时尝试清理测试进程与临时目录。保留 v2.2.24 面板及真实检测逻辑；不修改正式服务配置。源码复核完成，尚未实机验证。

### v2.2.26 智能分流测试模式适配

菜单 29 / `sb test-route` 自动推荐 direct、global、smart、custom 测试模式，并允许手动选择。独立代理或无路由转发规则且默认出站为 direct 时，所有测试域名预期直连；全局模式使用默认出站；识别到预设智能分流规则时使用中转预期；其他配置建议 custom，仅检测实际出站。可选通过 ipinfo.io 查询 VPS 直连 IPv4 公网国家/地区并手动设置显示别名，不是逐站点或中转出口地理定位。HTTP 4xx/5xx 单独提示，不等同于分流失败。测试仍使用临时实例，依赖特定入站标签的规则可能与正式服务不同。更新不修改配置或重启服务。尚未 VPS 实机测试。

### v2.2.27 TLS 证书管理

主菜单 38 / `sb cert`。采用 Debian/Ubuntu APT 安装 Certbot 与 Cloudflare DNS 插件，使用独立 `/var/lib/sb-manager/acme` 状态，Let's Encrypt ECC P-256、续期复用私钥；支持 standalone HTTP-01、Cloudflare DNS-01、根域名加通配符、导入现有证书、查看/到期检测、部署、续期、定时器、SPKI 指纹、TCP TLS 验证、备份证书恢复和删除未绑定的 ACME 证书。HTTP-01 要求 TCP 80 公网可达且未被占用，不自动停其他服务；DNS Token 以 0600 文件保存，限对应 Zone。签发与部署分离；仅替换管理器共享证书路径，校验证书私钥匹配和域名覆盖，必要时经确认更新共享证书入站 SNI，备份配置及证书并在失败时尝试回滚。首次换证书可能改变 SPKI，客户端需要同步更新 SNI/固定指纹。自动续期需手动启用 sb-cert-renew.timer，自动部署拒绝 SPKI 或 SNI 不匹配，保留原有服务状态。Argo 公网 TLS 由 Cloudflare 处理，REALITY 不使用该证书；TCP TLS 验证不适用于仅 UDP 的 Hysteria2。卸载移除专用定时器和 ACME 状态，保留可能共享的 Certbot 软件包及默认 Certbot 定时器。更新管理器本身不申请证书、不重启服务。尚未进行真实 CA 签发、续期或 VPS 部署测试。

### v2.2.28 主菜单排序及证书入口修复

主菜单固定左列 01–19、右列 20–38，保持全部原有功能编号；38 增加直接菜单调用，CLI 支持 `sb cert`、`sb certificate` 和 `sb 38`。自更新增加缓存控制及时间戳，并修复退出清理变量作用域。源码复核完成，尚未在 VPS 验证实际菜单运行。

### v2.2.29 主菜单布局调整

28 分流规则管理和 29 智能分流测试移至 10 出站节点管理之后，11 修复规则下载移至 30 实时流量监控之后。保留功能编号和命令，左右各 19 项。仅调整显示顺序，不修改代理配置。源码复核完成，未进行 VPS 实机测试。

### v2.2.30 经确认重新初始化

安装服务菜单 01/02/03 允许已有配置时重新初始化，统一要求输入 REINIT、成功备份及最终确认。重新生成非 Argo 节点凭据、替换原入站/出站及 DNS、分流配置；保留共享证书和已有 Argo 专用入站，检查证书 SNI 覆盖范围。原有客户端可能需要重新导入节点。沿用配置校验、应用失败回滚机制。系统级设置不自动恢复；DNS/IPv6 等既有管理快照可能需要重新检查。更新管理器不会自动初始化或重启。尚未 VPS 实机测试。

### v2.2.31 REALITY 安全防护管理

主菜单 39 / `sb security`，独立 Fail2ban jail `sb-reality`，通过 systemd journal 匹配 REALITY 无效握手，使用 nftables-multiport，仅针对配置中的 REALITY TCP 端口。默认 60 秒 20 次、封禁 600 秒；支持阈值配置、IP/CIDR 白名单、手动封禁和解封、日志统计及卸载。安装 Fail2ban 可能启动系统已有的其他 jail；本功能需单独确认启用。当前 SSH 来源加入白名单，检查已识别的 sshd 监听端口重叠；不保证识别全部自定义 SSH 或共享端口，启用前需确认。变更 REALITY 监听端口后需重新应用防护配置。卸载仅清理本工具 jail，保留共享软件包；第 99 项集成清理。普通 EOF、超时和 QUIC 数据流取消不触发封禁。尚未实机验证 Fail2ban 日志匹配、nftables 行为及回滚。

### v2.3.0 紧凑状态面板与分类主菜单

双列状态区域：系统环境、代理服务、网络状态、扩展服务，各三行；读取本地系统、配置、证书、Cloudflared 本地 metrics/ready 和 Fail2ban 状态，不在主菜单请求公网 API。连接地址为保存值，不代表实时出口 IP；Argo 协议与 IP 版本为配置值，实时连接数无法读取时显示未知；证书显示首个引用证书，分流模式按规则特征判断。主菜单 01–20 重新分类，旧数字 CLI `sb 01`–`sb 39` 保留原映射，新菜单编号使用 `sb menu 01`–`sb menu 20`，文字快捷命令不变。新增分类复用现有功能，未额外实现 MTU 或公网地区查询。源码检查已完成，尚未执行 Bash 语法和 VPS 实机测试。

新主菜单：01 核心管理，02 入站节点管理，03 出站节点管理，04 智能分流管理，05 启动，06 停止，07 重启，08 状态，09 REALITY，10 TLS，11 Argo，12 DNS/IPv6，13 网络性能，14 流量监控，15 安全防护，16 日志，17 系统维护，18 备份恢复，19 磁盘，20 更新管理器，99 卸载。

### v2.3.1 紧凑偏中布局

公共 `ui_width`、`ui_title`、`ui_separator`、`columns` 统一布局：最大100显示列，100列时右列从第52列起；主标题缩进8列、子标题6列，窄屏自动减小缩进。双列长字段按中文显示宽度换行，低于80列单列显示。入站管理左右各5项，功能和命令映射保持不变。仅调整界面，无代理配置变更。源码检查完成，尚未执行 Bash 语法及实际终端测试。

### v2.3.2 出站添加修复

手动添加/修改出站自动适配现有 DNS resolver，独立测试使用临时 local-dns；AnyTLS/Hysteria2 支持公信 CA 验证或 SPKI 固定，默认 SNI 为服务器地址，编辑可输入 none 清除旧指纹。提前检查完整配置，明确报告错误；新增出站连通测试失败时可输入 SAVE 并最终确认保存为未验证备用节点，不切换默认出口或路由；编辑已有出站仍须通过测试。修复密码读取和临时测试清理。应用配置会重启 sing-box。尚未进行真实节点测试及 Bash 语法测试；分享链接导入仍保留原验证流程。

### v2.3.3 分享链接导入兼容性

08 分享链接导入支持 VLESS WS+TLS（不支持 Vision Flow、REALITY WS 或 gRPC），允许常见纯显示元数据，未知扩展参数报告参数名而不显示值；AnyTLS 支持 fp，AnyTLS/Hysteria2 检查传输类型。导入前适配已有 DNS resolver、检查完整配置；连通测试失败可输入 SAVE 并最终确认保存备用节点，不修改默认出站或分流规则。实际链接尚未提供，未验证其具体扩展参数；尚未进行真实连接及 Bash 语法测试。

### v2.3.4 AnyTLS 分享链接兼容性修复

支持 AnyTLS 分享链接的 `security=tls`、`headerType=none`、`type=tcp/raw`，允许空值或省略对应默认参数，拒绝不兼容的安全类型和非 none 的 headerType。Hysteria2 同样接受 TLS 和 none 声明，保留 UDP 类型校验。源码复核完成，未执行实际节点连接或 Bash 语法测试。

### v2.3.5 智能分流首次启用修复

分流模式 smart 不再仅依赖历史快照。没有快照时可选择现有中转出站并创建或更新 AI/Crypto/Web3/TikTok 预设分流，默认 direct，保留其他自定义规则、DNS、IPv6 拦截及已有规则集。存在快照时先确认恢复；分流测试优先识别预设规则实际引用的出站标签。应用需确认并沿用配置备份、校验、重启及回滚流程。尚未进行 Bash、jq 或 VPS 实机测试。

### v2.3.6 综合流量与连接监控

主菜单 14 和 `sb monitor` 直接打开 16 项监控菜单，支持全部、AnyTLS、Hysteria2、REALITY、Argo、AI、Crypto/Web3、TikTok 日志；1小时、24小时、自定义1–10080分钟目标统计；自动识别 AnyTLS TCP 端口、全部 TCP 连接、网卡字节计数器速率、系统资源和可选辅助工具安装。`sb monitor ai` 等可直接筛选。分类日志是关键词或入站匹配，不是字节统计；网卡速率包含非代理业务。源码复核已完成，未执行 Bash 语法和 VPS 实机测试。

### v2.3.7 Crypto / Web3 预设合并

05 更名为 Crypto / Web3 全部，统一使用 category-cryptocurrency.srs；移除独立 Web3 下载项，旧编号08仍映射至05。保留其他编号，重复选择自动去重，相同单规则集及目标出站的已有规则跳过；下载失败显示实际 URL。不会自动迁移现有规则；尚未全面验证其他预设下载地址、Bash 语法及 VPS 实机运行。

### v2.3.8 独立菜单页面

交互式主菜单、子菜单及预设选择通过 ui_menu_title 清除可见屏幕后绘制，保留终端滚动历史；非交互式命令不清屏。操作结果在回车确认后刷新，返回上一级菜单尽量避免重复暂停。普通诊断标题不清屏。仅修改交互界面，未修改代理配置；尚未进行 Bash 语法及实际 SSH 终端测试。

### v2.3.9 Argo 健康状态检测修复

主菜单复用 argo_metrics，优先识别当前 Cloudflared PID 所属 TCP 监听端口，通过本地 Metrics 指标验证；兼容 IPv4/IPv6 回环与通配监听，日志作为备用发现方式。区分健康、不健康、Metrics 未找到及探测失败，连接数使用实时指标而非历史注册数量。不修改现有隧道配置，不重启服务。尚未进行 Bash 语法及 VPS 实机测试。

### v2.3.10 数字选择器

统一已有对象选择：入站、出站、分流目标、规则集、ACME 证书、配置/证书备份目录及网卡。支持数字编号和完整名称，00 取消，存在默认项时回车选择，错误输入重试。数字索引仅对应当次列表，不修改标签；已有规则索引操作保持原样。添加新名称、域名、端口及自由文本仍需输入。规则集选择当前为单项，原有逗号多选预设仍保留。源码复核完成，尚未执行 Bash 语法及 VPS 实机测试。

### v2.3.11 预设规则集连续编号

预设规则集重新编号为01–26，左右各13项，删除旧08兼容映射及合并提示。05仍为Crypto / Web3 全部，08为TikTok，26为中国大陆IP。同步调整编号映射及GeoIP特殊分支，保留多选与去重，不修改已有分流配置。旧预设编号不再兼容，请以当前菜单为准。源码复核完成，尚未进行Bash语法及实机测试。

### v2.4.0 入站配置向导（第一阶段）

主菜单 02 → 05：现有 Hysteria2、AnyTLS、VLESS REALITY、Shadowsocks 2022、Snell 使用数字协议选择、唯一标签建议、默认/随机/自定义端口、配置及系统监听冲突检查、IPv4/IPv6/回环/自定义监听地址。密码或 PSK 支持生成或输入，REALITY 自动生成 UUID/密钥，SS2022 提供算法和 Base64 密钥长度校验。TLS 支持复用已有入站证书、生成自签、复制 ACME 或外部证书，检查有效期、密钥匹配和 SNI，独立证书先临时准备、确认后部署；失败时仅清理确认未被正式配置引用的新目录。独立 ACME 副本暂不自动续期部署，需手动更新，现有共享证书续期机制不变。部署前检查完整配置，确认后检测配置变化及端口占用，沿用 apply 的备份、重启与回滚机制；只显示新增入站认证信息及相关公钥/指纹，分享链接仍通过节点信息查看。默认继承全局路由；高级配置模式、独立路由、NAT 映射、完整单节点链接导出和新协议延期。REALITY 防护端口变更提示重新应用安全防护。源码复核完成，未执行 Bash 语法或 VPS 实机测试。

### v2.4.1 扩展协议

新增 VLESS WS/TCP TLS、Trojan TLS、TUIC v5、认证 Mixed SOCKS/HTTP 入站及单个原生入站 JSON 文件导入。复用基础向导、证书检查、端口冲突检查和 apply 回滚。Mixed 默认回环监听，非回环需要确认。同步扩展手动出站、分享链接解析及候选导出（不能无损转换时回退 JSON）、按入站标签日志监控。新增 TLS 入站链接携带 SPKI；独立 ACME 副本仍需手动更新。导入 JSON 引用的文件须事先存在。未进行实际核心配置测试、Bash 语法测试、客户端互通或 UDP 转发测试；现有出站探测只验证 HTTPS 连通性。

### v2.4.2 协议选择界面修复

入站协议菜单底部 11 JSON 导入与 00 返回使用公共双列布局及分割线；出站协议选择改为独立双列页面，统一名称、颜色、默认编号显示，保留原协议映射及名称输入。仅调整交互界面，未执行 Bash 语法或实际终端测试。

### v2.4.3 稳定性与测试增强

证书菜单15–18支持独立证书续期绑定、查看、解除及 Certbot staging 模拟续期。已有独立副本需手动绑定，并启用菜单10定时器；自动部署要求相同SPKI、有效证书、匹配私钥及所有引用入站SNI，失败尝试回滚。出站11 UDP DNS 测试、12 综合测试，使用隔离 SOCKS5 UDP ASSOCIATE 与公开 DNS 服务器；不验证UDP吞吐或UDP出口IP。系统维护06–08为 Bash 语法、核心配置、分享链接解析检查。快捷命令 `sb syntax-check`、`sb core-check`、`sb uri-test`、`sb udp-test TAG`。新增 GitHub Actions 与 tests/core-smoke.sh，固定核心1.14.5执行样例配置检查。CI结果尚未确认，第三方客户端互通及VPS实测仍待执行。

### v2.4.4 测试体系优化

UDP DNS 探测默认每目标3次，可用 `sb udp-test TAG 1–20` 指定次数，显示每目标成功率、失败率、最小/平均/最大及中位延迟；任一请求失败返回非零。每次样本独立 SOCKS 会话，不是持续传输性能测试。CI 将 Bash、URI 与核心验证拆分，核心矩阵 amd64/arm64 关闭 fail-fast，动态查询官方稳定发行版及对应资产。新增本机 SOCKS5 双核心 TCP/UDP echo 测试，不依赖公网目标。v2.4.3 已由用户在 ARM64/1.14.6 验证语法、生产配置、7条 URI 及 direct/relay-tw UDP DNS 各2/2；v2.4.4 CI 与实机结果尚未确认，其他协议互通、第三方客户端及 ACME 回滚自动测试仍待完善。

### v2.4.16 移除业务专属节点管理模块

删除原入站管理 10 的专属节点菜单、创建向导、域名预设、专属规则生成和校验、专项检测及日志子功能。普通入站协议、分享链接、二维码、TLS、全局分流与通用彩色 UI 保留。升级脚本不会自动删除或修改已部署的入站、规则、证书；旧节点若需删除，请先在分流管理中解除引用，再使用普通入站删除功能。旧 AnyTLS 分享链接重新导出将使用普通节点兼容格式，请注意证书验证设置，已有客户端配置不受脚本更新影响。

### v2.4.17 主菜单月流量

系统环境内存/磁盘后显示本自然月默认出口网卡 RX+TX 总量（IEC 单位）。优先 IPv4 默认路由，缺失时使用 IPv6；不累加多个网卡。通过 14 流量与连接监控 → 18 启用 vnStat，19 查看月统计。未安装、服务停止或没有当月数据分别显示未启用、未运行、暂无数据；主菜单不会自行安装或启动服务。vnStat 持久化数据库跨重启保留统计，首次安装前流量无法补算，月流量不是运营商账单，包含非代理流量。月份以服务器本地时间及 vnStat 默认自然月设置为准。已修改 vnStat 月结日的系统需恢复默认月结日才能按自然月解释。

### v2.4.18 分享链接复制兼容性修复

节点分享链接不再使用 fold 插入硬换行，始终输出一条完整的纯文本 URI，由终端自动视觉折行。二维码与链接使用同一原始 URI。修复长 VLESS 链接复制导入时可能丢失 TLS、传输类型、备注等参数的问题。既有服务端配置无需修改。新增真实伪终端回归测试；未直接运行 v2rayN 或 Shadowrocket。

### v2.4.19 TLS 分享链接兼容性

节点详情新增 07 v2rayN / Xray 链接与二维码（VLESS TLS、Trojan TLS 使用叶证书 DER SHA256 十六进制 pcs），08 sing-box 指纹链接与二维码（SPKI SHA256 Base64），09 查看证书双指纹。原通用链接保留。AnyTLS、Hysteria2、TUIC 不提供 Xray 专用链接；客户端 URI 支持情况需确认。固定叶证书在续期后需重新导出；推荐可信 CA 证书。未运行真实 v2rayN GUI。

### v2.4.20 VLESS WebSocket TLS 可选

入站管理 05 → 06 VLESS WebSocket（TLS 可选），默认开启 TLS；关闭时默认端口 8080、监听 127.0.0.1，跳过证书/SNI/指纹生成，非回环监听需明确确认。普通 WS 不提供传输层加密，建议仅用于可信内网或 TLS 反代回源。普通公网分享链接使用 security=none&type=ws，所有链接配置档及二维码均复用该 URI，不附加证书指纹；本地回环入站仍不生成公网分享链接。出站 URI 导入仅允许无 TLS 的 WS 且无 Vision Flow 或 TLS 参数。既有节点配置不变，未直接测试 v2rayN GUI。新增核心配置与 URI 回归测试。

### v2.4.21 实时节点日志

日志管理新增总日志、按入站 tag 查看和按出站 tag 查看。支持按请求关联记录并保留原始颜色，`Ctrl+C` 返回上一级菜单。

### v2.4.22 复用连接的出站日志隔离

出站视图逐条匹配目标 tag，并按请求 ID、连接目标和 TCP/UDP 类型关联可确认的前序记录，避免复用同一 ID 的不同连接互相混入。

### v2.4.23 核心版本对比

新增本地核心与 GitHub 上游稳定版对比，快捷命令为 `sb core-version-check`。

### v2.4.24 核心管理页面精简

进入核心管理即显示本地核心版本和远程稳定版本。页面保留「02 更新核心」和「00 返回」。
