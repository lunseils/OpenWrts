# x86_64 单臂旁路由固件 · OpenWrt/LEDE 云编译

一个**只为旁路由（旁路网关）用途**服务的固件，由 GitHub Actions 从 `coolsnowwolf/lede` 源码自动编译。
不是通用软路由固件：它不做 DHCP、不做 PPPoE 拨号、不承担主路由职责，只负责**转发加速 + 透明代理 + 局域网 KMS 激活**。

[![Issues][issues-shield]][issues-url]
[![MIT License][license-shield]][license-url]

## 目录

- [这套固件是什么](#这套固件是什么)
- [网络与默认参数](#网络与默认参数)
- [固件特性](#固件特性)
- [自带插件](#自带插件)
- [编译流程与关键机制](#编译流程与关键机制)
- [仓库结构](#仓库结构)
- [常见改动点](#常见改动点)
- [触发构建](#触发构建)
- [产出物](#产出物)
- [注意事项](#注意事项)
- [版权说明](#版权说明)

<br>

## 这套固件是什么

| 项 | 说明 |
|---|---|
| 定位 | 单臂旁路由（旁路网关），部署在主路由与终端之间或旁挂 |
| 平台 | 仅 `x86_64`，两个变体：`x86_64`（Standard）与 `x86_64Lite`（Lite） |
| 上游源码 | [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede) |
| 代理方案 | OpenClash（mihomo 内核），唯一代理入口 |
| 不启用 | DHCPv4 服务、RA 通告、DHCPv6 应答、NDP 代理、IPv6 前缀委派；无 WAN 接口，不做 PPPoE 拨号 |
| 已裁剪 | 树莓派、Rockchip（NanoPi / Orange Pi）等非 x86 机型的工作流与配置 |

与上游 [bigbugcc/OpenWrts](https://github.com/bigbugcc/OpenWrts) 的差异：

1. **只保留 x86_64**，其余机型工作流与 `configs/*.config` 已删除；
2. **网络参数改为旁路由模型**（静态地址 + 指向主路由的网关/DNS + 关闭全部 DHCP 与 IPv6 分配）；
3. **插件集收敛为最小集合**（代理 + KMS + 转发加速 + 运维件），移除应用商店与全部存储/下载/VPN/监控类插件；
4. **两个变体插件配置逐行一致**，差异只有两处：根分区（Lite 800MB / Standard 900MB）、Standard 额外追加 `configs/Driver.config` 的驱动（`EXTEND_DRIVER: true`，Lite 为 `false`）。

<br>

## 网络与默认参数

| 项 | 值 | 可改位置 |
|---|---|---|
| 管理地址 | `192.168.5.111/24` | `configure.sh` 顶部 `LAN_IP` |
| LAN 设备 | `br-lan`（桥接） | `configure.sh` 顶部 `LAN_DEV` |
| 桥成员网卡 | `eth0` | `configure.sh` 顶部 `LAN_PORTS` |
| 上游网关 | `192.168.5.1` | `configure.sh` 顶部 `LAN_GATEWAY` |
| DNS | `192.168.5.1`（交主路由解析，避免 DNS 泄漏） | `configure.sh` 顶部 `LAN_DNS` |
| 用户名 / 密码 | `root` / `password` | `configure.sh` 顶部 `ROOT_PASSWORD_HASH` |
| DHCPv4 | 关闭（`dhcp.lan.ignore=1`） | — |
| IPv6 | 不发 RA、不响应 DHCPv6、不做 NDP 代理、不分配前缀 | — |
| 时区 | `CST-8` / `Asia/Shanghai` | `configure.sh` |

**接入方式**：终端保持由主路由 `192.168.5.1` 分配地址，把**网关与 DNS 手动指向 `192.168.5.111`** 才会经旁路由出网。
旁路由自身通过 `192.168.5.1` 出网；它不在 DHCP 中宣告自己，因此不会自动接管任何终端。

> 首次刷写后如果浏览器打不开管理页，先确认网线插在**桥成员网口**（默认 `eth0`）。多网口机器的首口不一定是 `eth0`，此时改 `LAN_PORTS` 重新编译，或临时接显示器 `ip link` 查看实际网卡名。若需把多个物理口并入 LAN，把口名以空格分隔填入 `LAN_PORTS`（如 `'eth0 eth1'`）。

<br>

## 固件特性

按四组说明，每项均可在 `configs/` 或 `configure.sh` 中对应到具体开关。

### 网络模型

| 项 | 实现 |
|---|---|
| 接口 | LAN 绑定 `br-lan` 桥接（`network.lan.device='br-lan'`），桥成员由 `LAN_PORTS` 指定（默认 `eth0`）；**不存在 WAN 接口** |
| 地址 | 静态 `192.168.5.111/24`，网关与 DNS 均指向主路由 `192.168.5.1` |
| DHCPv4 | 关闭：`dhcp.lan.ignore=1`，dnsmasq 仅保留 DNS 解析 |
| IPv6 | `ra=disabled`、`dhcpv6=disabled`、`ndp=disabled`、`delegate=0`；协议栈保留（`CONFIG_IPV6=y`），不做地址分配 |
| odhcpd | `maindhcp=0`，不接管 DHCPv4 |
| br-lan 桥 | 由 `99-bypass-router` 显式创建（`type=bridge` + `ports`），见下节第 4 条 |
| 生效方式 | 由 `/etc/uci-defaults/99-bypass-router` 首启写入，执行后自动删除 |

> `ppp`、`ppp-mod-pppoe`、`odhcp6c`、`odhcpd-ipv6only` 随 LEDE 的 `DEFAULT_PACKAGES.router` 进入固件，但**没有任何接口引用**，既不会拨号也不会分配地址。要彻底剔除，须在 `configs/luci/*.config` 中显式写 `is not set`（原因见「编译流程与关键机制」第 3 条）。

### 代理与加速

- **透明代理**：`luci-app-openclash` + mihomo 内核，支持 redirect / tproxy / tun 三种接管；内核在首次启动时联网下载
- **转发加速**：`luci-app-turboacc` 的软件流量分载（Flow Offload）与 BBR 拥塞控制
- **DNS 子项关闭**：`INCLUDE_PDNSD` / `INCLUDE_DNSFORWARDER` / `INCLUDE_DNSPROXY` 三项均 `is not set`，避免与 OpenClash 的 DNS 劫持争抢 53 端口
- **nftables 支撑**：`kmod-nft-nat`、`kmod-nft-tproxy`、`kmod-tun`
- **FullCone NAT 未启用**：需 `kmod-nft-fullcone`（LEDE 的 `fullconenat-nft` 提供），当前未选入配置；firewall4 侧的 FullCone 补丁已在源码中，需要时加该符号重编

### 服务

- **KMS**：`vlmcsd` 后端 + `luci-app-vlmcsd` 界面 + `luci-i18n-vlmcsd-zh-cn` 语言包，供内网 Windows / Office 激活
- **运维**：ttyd 网页终端、autoreboot 定时重启、poweroff 一键关机、firewall 防火墙界面

### 界面与产物

- 主题仅 `luci-theme-argon` 与 `luci-theme-bootstrap`；语言仅 `en` 与 `zh-cn`
- 镜像仅 ext4 与 squashfs 的 combined（含 EFI 变体），ISO 与 VMDK 关闭
- 自动构建：`cron '0 16 */7 * *'`，即每月 1/8/15/22/29 日 16:00 UTC（北京时间次日 00:00），由 `bigbugcc/ActionBot` 派发 `repository_dispatch`；Release 保留最近 18 个

<br>

## 自带插件

固件只保留与旁路由转发、代理、激活相关的插件。

| 类别 | 插件 |
|---|---|
| 透明代理 | `luci-app-openclash`（mihomo 内核） |
| 代理支撑 | `kmod-nft-nat`、`kmod-nft-tproxy`、`kmod-tun` |
| KMS 激活 | `luci-app-vlmcsd`、`vlmcsd`、`luci-i18n-vlmcsd-zh-cn` |
| 转发加速 | `luci-app-turboacc`（DNS 加速子项已关闭，避免与代理的 DNS 劫持争抢 53 端口） |
| 运维 | `luci-app-ttyd`、`luci-app-autoreboot`、`luci-app-poweroff`、`luci-app-firewall` |
| 协议 | `luci-proto-wireguard`（仅 protocol，无 LuCI 应用） |
| 驱动（仅 Standard） | `configs/Driver.config`：USB 主控 / USB 以太网卡 / USB 存储 / USB 串口、f2fs / squashfs / xfs、`kmod-inet-diag`。**Lite 变体不含这些驱动**，详见「[两个变体怎么选](#两个变体怎么选)」 |
| 主题 / 语言 | `luci-theme-argon`、`luci-theme-bootstrap`；`en`、`zh-cn` |

已移除（与旁路由无关）：FlClash（sing-box 内核）、PassWall2、SSR Plus、AdGuard Home、SmartDNS、
MentoHUST、UnblockNeteaseMusic、应用过滤（OAF / AppFilter）、Docker / Dockerman、Samba / NFS /
CIFS / vsftpd / rclone / filebrowser、qBittorrent、USB 打印、DDNS、UPnP、WOL、多拨（mwan3 /
syncdial）、QoS、Netdata、nlbwmon、onliner、pushbot、serverchan、frpc / nps / n2n、OpenVPN /
IPSec / SoftEther / ZeroTier、iStore 应用商店、`material` / `netgear` 主题、`zh-tw` 语言。

`configs/Driver.config` 原为上游的「全量 USB 驱动」清单，含 `smartdns` 核心、3G/4G 拨号工具（`comgt` / `qmi-utils` / `umbim` / `uqmi` / `usb-modeswitch`）、iPhone 共享工具（`usbmuxd` 系列）、USB 打印与音频驱动、NFS 内核模块，均与本固件用途无关，已移除；现只保留不依赖用户态也有意义的内核驱动。

> OpenClash 为纯 LuCI 插件，mihomo 内核在**首次启动时联网拉取**。旁路由本身必须能出网（经主路由），否则内核下载会失败。

<br>

## 编译流程与关键机制

工作流（`.github/workflows/x86_64.yml`、`x86_64Lite.yml`）按以下顺序执行：

```
初始化环境 → 拉取 LEDE 源码 → 缓存 → 加载自定义源(configure.sh) → 更新/安装 feeds
→ 载入机型配置(x86_64.config) → 追加驱动(Driver.config，仅 Standard) → 应用插件配置(luci/*.config)
→ 拉取插件源码(package.sh) → 编译 → 上传 bin → 打包 Release
```

四处需要理解的设计：

**1. 旁路由配置为什么放在 `uci-defaults` 而不是改 `config_generate`。**
现行 LEDE 的 `package/base-files/files/bin/config_generate` 已重构为 `/etc/board.json` 驱动，内部只用 `uci -q batch` 生成配置，**不存在** `set network.lan.xxx` 这类字面行。向该文件末尾 `echo` 追加 `set ...` 只会被 shell 当作内建 `set` 命令执行，永远写不进 UCI。
因此 `configure.sh` 实际生成 `package/base-files/files/etc/uci-defaults/99-bypass-router`，在设备**首次启动**时（早于 network 服务）用 `uci batch` 写入接口、DHCP、时区配置，执行完由系统自动移除。该机制与源码实现解耦，不受上游重构影响。`config_generate` 内只保留一处兜底（`192.168.1.1` → `192.168.5.111`）。

**2. 无用的 feed 直接剔除，且判重必须按 feed 名而非整行。**
LEDE 自带 `feeds.conf.default` 默认启用 `helloworld`，构建脚本历史上还追加过 PassWall 与 iStore 源。这些源只为已移除的插件服务，`feeds update` 每次仍要完整同步，属纯耗时。`configure.sh` 的 `drop_feed` 按 feed 名正则匹配后注释掉对应行。不能按整行比对：上游条目 URL 带 `.git` 后缀，整行精确匹配会漏判——早期正是这一点导致同名源被重复追加，`scripts/feeds update -a` 以 `Duplicate feed name` 直接中断编译。

**3. 插件开关必须显式写 `is not set`。**
buildroot 对 `.config` 中**未出现**的符号会回落到 LEDE 默认值，仅删除 `CONFIG_PACKAGE_xxx=y` 行等于没有关闭。因此被移除的插件在 `configs/luci/*.config` 中逐条写了 `# CONFIG_PACKAGE_xxx is not set`。

**4. `br-lan` 由脚本自行创建，不能指望上游生成。**
LEDE 的 `target/linux/x86/base-files/etc/board.d/02_network` 只在 `case "$(board_name)"` 命中为数不多的品牌机型（如 `brounion-r86s`、`cwwk-cw-mbx-ad12`）时才调用 `ucidef_set_interfaces_lan_wan`，**没有兜底分支**。通用 x86 机型的 `/etc/board.json` 因此不含 `network` 段，而 `config_generate` 的 `generate_network` 开头就是 `[ -n "$device" -o -n "$ports" ] || return`，于是既不会生成 `lan` 接口，也不会生成 `br-lan` 设备。
若只写 `network.lan.device='br-lan'` 而不建桥，接口会指向一个不存在的设备，开机后 LAN 无法 up——表现就是「插着网线但打不开管理页、`ip link` 里只有 `lo` 与 `eth0`」。所以 `99-bypass-router` 会先按名字删除旧的 `br-lan` 设备段（保证幂等），再用 `add network device` + `add_list ... .ports` 重建，端口取自 `LAN_PORTS`。`LAN_DEV` 不以 `br-` 开头时（直连物理网卡）跳过建桥。

<br>

## 仓库结构

```
.github/workflows
├── ActionTrigger.yml        定时触发（需在 Actions 页手动启用）
├── x86_64.yml               Standard 变体
└── x86_64Lite.yml           Lite 变体

configs/
├── Driver.config            追加内核驱动，仅 Standard 生效（EXTEND_DRIVER: true）
├── x86_64.config            目标平台 + 镜像开关，共 6 行（不含根分区）
└── luci/
    ├── Standard.config      插件配置，根分区 900MB
    └── Lite.config          插件配置，根分区 800MB

configure.sh                 固件参数：网络、密码、时区、feeds
package.sh                   插件源码拉取（当前仅 OpenClash）
```

`Standard.config` 与 `Lite.config` 的插件集逐行相同，仅 `CONFIG_TARGET_ROOTFS_PARTSIZE` 一处数值不同（900 / 800），保留两份是为将来按需分化。两个变体在编译期的真实差异还有 `EXTEND_DRIVER`：Standard 为 `true`，会把 `Driver.config` 追加到 `.config`；Lite 为 `false`，不追加任何驱动。

<br>

## 常见改动点

| 需求 | 改动位置 |
|---|---|
| 改管理地址 / 网关 / DNS / 网卡 / 密码 | `configure.sh` 顶部可调参数区 |
| 增删插件 | `configs/luci/Lite.config` 与 `Standard.config`（两处同改） |
| 新增需从源码编译的插件 | 在 `package.sh` 追加 `git clone`，并在配置中置 `=y` |
| 驱动 / 文件系统支持 | `configs/Driver.config`；要让 Lite 也生效，改 `x86_64Lite.yml` 的 `EXTEND_DRIVER` 为 `true` |
| 镜像格式（ISO / VMDK 开关） | `configs/x86_64.config` |
| 根分区大小 | 两份 `configs/luci/*.config` 的 `CONFIG_TARGET_ROOTFS_PARTSIZE` |
| 编译触发方式 | 对应 `.github/workflows/*.yml` 的 `on:` 段 |

<br>

## 触发构建

两个编译工作流的触发条件只有：

```yaml
on:
  repository_dispatch:
  workflow_dispatch:
```

即**推送代码不会自动编译**。构建入口：

1. 仓库 **Actions** 页 → 选择 `x86_64` / `x86_64Lite` → **Run workflow**
2. 外部调用 `repository_dispatch` 接口
3. `ActionTrigger.yml` 定时任务（每月 1/8/15/22/29 日 16:00 UTC）

> Fork 仓库的定时工作流会被 GitHub 自动停用（状态 `disabled_fork`），需在 Actions 页手动 **Enable workflow**，否则定时构建不会运行。

<br>

## 产出物

| 变体 | 根分区 | 追加驱动（`Driver.config`） | 镜像 |
|---|---|---|---|
| `x86_64`（Standard） | 900MB | **包含**（`EXTEND_DRIVER: true`） | `openwrt-x86-64-generic-{ext4,squashfs}-combined{,-efi}.img.gz` |
| `x86_64Lite`（Lite） | 800MB | **不包含**（`EXTEND_DRIVER: false`） | 同上 |

`ISO` 与 `VMDK` 镜像已关闭（`configs/x86_64.config` 中 `CONFIG_ISO_IMAGES=n`、`CONFIG_VMDK_IMAGES=n`）。

根分区大小由 `CONFIG_TARGET_ROOTFS_PARTSIZE` 决定（Standard 900 / Lite 800）。若需要更大的可用空间，在 `configs/luci/*.config` 中调大该值后重新编译，而不是刷机后再扩容。

### 两个变体怎么选

插件集逐行相同，固件功能没有差别，**唯一实质差异是驱动**：

| 场景 | 选择 |
|---|---|
| 只用主板板载网卡（绝大多数 x86 软路由、NUC、小主机） | 两者均可 |
| 需 USB 以太网卡 / USB 存储 / USB 串口 / f2fs、xfs 分区 | **必须用 Standard** |
| 追求最小镜像体积 | Lite |

Lite 的 `EXTEND_DRIVER` 刻意保持为 `false`：它的定位是「确定只用板载网卡的机器」，去掉 `Driver.config` 可让镜像不携带 20 余个 USB 网卡驱动（`ax88179`、`rtl8152`、`rndis`、`cdc-*`、`asix` 等）与 USB 存储链路，镜像与内核体积更小。

> **Lite 固件里没有 USB 网卡驱动。** 若你的机器靠 USB 网卡联网，刷 Lite 会认不到该网口，表现为「只有一块网卡」「插了网卡但 `ip link` 看不到」。此时换用 Standard 变体。

若希望 Lite 也带驱动，把 `.github/workflows/x86_64Lite.yml` 的 `EXTEND_DRIVER` 改为 `true` 即可，此时两个变体只剩根分区差异：

```yaml
env:
  EXTEND_DRIVER: true     # 原为 false
```

<br>

## 注意事项

- **这是旁路由固件，不是主路由**。它不运行 DHCPv4 服务，终端拿不到由它分配的地址；必须手动把网关/DNS 指向 `192.168.5.111`。
- **默认密码为 `password`**，刷机后请立即修改（或在 `configure.sh` 中替换 `ROOT_PASSWORD_HASH` 后重新编译）。
- **桥成员网口的选择**：LAN 是 `br-lan` 桥，成员由 `LAN_PORTS` 决定（默认 `eth0`）。多网口机器首口不一定是 `eth0`，若刷机后无法连通，改 `LAN_PORTS` 后重编；需要多口同网段就写成 `'eth0 eth1'`。桥里只放实际接线的口，把未接线的口塞进桥会让它参与转发。
- **Lite 变体不含 USB 驱动**：`EXTEND_DRIVER` 为 `false`，`configs/Driver.config` 完全不会追加到 `.config`。靠 USB 网卡 / USB 存储联网或取数据的机器请刷 Standard；已刷 Lite 的机器若需补驱动，只能改开关重新编译，装 ipk 逐项补齐不现实（涉及 20 余个内核模块）。
- **代理与 DNS**：turboacc 的 PDNSD / DNSFORWARDER / DNSPROXY 子项已关闭，DNS 由 dnsmasq 与 OpenClash 接管，避免三方争抢 53 端口。
- **内核下载**：OpenClash 首次启动需要联网拉取 mihomo 内核；旁路由必须先能经主路由出网。
- **无本地编译验证**：所有改动只能通过 Actions 构建验证，本地无 LEDE 源码树。

<br>

## 版权说明

本项目基于 [bigbugcc/OpenWrts](https://github.com/bigbugcc/OpenWrts) 修改，遵循 MIT 授权许可，详情见 [LICENSE](https://github.com/lunseils/OpenWrts/blob/main/LICENSE)。

上游与依赖：

- [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)
- [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede)
- [vernesong/OpenClash](https://github.com/vernesong/OpenClash)
- [jerrykuku/luci-theme-argon](https://github.com/jerrykuku/luci-theme-argon)

<!-- links -->
[issues-shield]: https://img.shields.io/github/issues/lunseils/OpenWrts?style=flat-square
[issues-url]: https://github.com/lunseils/OpenWrts/issues
[license-shield]: https://img.shields.io/github/license/lunseils/OpenWrts?style=flat-square
[license-url]: https://github.com/lunseils/OpenWrts/blob/main/LICENSE
