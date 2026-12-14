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
| 不提供 | DHCP 服务、IPv6 前缀分配、RA 通告、PPP/PPPoE、多拨 |
| 已裁剪 | 树莓派、Rockchip（NanoPi / Orange Pi）等非 x86 机型的工作流与配置 |

与上游 [bigbugcc/OpenWrts](https://github.com/bigbugcc/OpenWrts) 的差异：

1. **只保留 x86_64**，其余机型工作流与 `configs/*.config` 已删除；
2. **网络参数改为旁路由模型**（静态地址 + 指向主路由的网关/DNS + 关闭全部 DHCP 与 IPv6 分配）；
3. **插件集收敛为最小集合**（代理 + KMS + 转发加速 + 运维件），移除应用商店与全部存储/下载/VPN/监控类插件；
4. **Lite 与 Standard 内容一致**，仅根分区大小不同（800MB / 900MB）。

<br>

## 网络与默认参数

| 项 | 值 | 可改位置 |
|---|---|---|
| 管理地址 | `192.168.5.111/24` | `configure.sh` 顶部 `LAN_IP` |
| 绑定的物理网卡 | `eth0` | `configure.sh` 顶部 `LAN_DEV` |
| 上游网关 | `192.168.5.1` | `configure.sh` 顶部 `LAN_GATEWAY` |
| DNS | `192.168.5.1`（交主路由解析，避免 DNS 泄漏） | `configure.sh` 顶部 `LAN_DNS` |
| 用户名 / 密码 | `root` / `password` | `configure.sh` 顶部 `ROOT_PASSWORD_HASH` |
| DHCPv4 | 关闭（`dhcp.lan.ignore=1`） | — |
| IPv6 | 不发 RA、不响应 DHCPv6、不做 NDP 代理、不分配前缀 | — |
| 时区 | `CST-8` / `Asia/Shanghai` | `configure.sh` |

**接入方式**：终端保持由主路由 `192.168.5.1` 分配地址，把**网关与 DNS 手动指向 `192.168.5.111`** 才会经旁路由出网。
旁路由自身通过 `192.168.5.1` 出网；它不在 DHCP 中宣告自己，因此不会自动接管任何终端。

> 首次刷写后如果浏览器打不开管理页，先确认网线插在 `eth0`；多网口机器首口不一定是 `eth0`，此时改 `LAN_DEV` 重新编译，或临时接显示器 `ip link` 查看网卡名。

<br>

## 固件特性

- 周更：`ActionTrigger.yml` 定时拉取最新 LEDE 源码编译并发布 Release
- 单臂旁路由网络模型，开箱即为旁路网关，无需手工改 `/etc/config/network`
- 透明代理：OpenClash（mihomo 内核），支持 redirect / tproxy / tun 三种接管
- 转发加速：turboacc 流量分载 + BBR + FullCone
- 局域网 KMS：vlmcsd，供内网 Windows / Office 激活
- 运维件：网页终端（ttyd）、定时重启、一键关机
- 精简界面：argon + bootstrap 双主题，中文 / 英文
- 仅产出 ext4 / squashfs 镜像（ISO 与 VMDK 已关闭，减少产物体积）

<br>

## 自带插件

固件只保留与旁路由转发、代理、激活相关的插件。

| 类别 | 插件 |
|---|---|
| 透明代理 | `luci-app-openclash`（mihomo 内核） |
| 代理支撑 | `kmod-nft-nat`、`kmod-nft-tproxy`、`kmod-tun` |
| KMS 激活 | `luci-app-vlmcsd`、`kmsd`、`luci-app-kms`、中文语言包 |
| 转发加速 | `luci-app-turboacc`（DNS 加速子项已关闭，避免与代理的 DNS 劫持争抢 53 端口） |
| 运维 | `luci-app-ttyd`、`luci-app-autoreboot`、`luci-app-poweroff`、`luci-app-firewall` |
| 协议 | `luci-proto-wireguard`（仅 protocol，无 LuCI 应用） |
| 主题 / 语言 | `luci-theme-argon`、`luci-theme-bootstrap`；`en`、`zh-cn` |

已移除（与旁路由无关）：FlClash（sing-box 内核）、PassWall2、SSR Plus、AdGuard Home、SmartDNS、
MentoHUST、UnblockNeteaseMusic、应用过滤（OAF / AppFilter）、Docker / Dockerman、Samba / NFS /
CIFS / vsftpd / rclone / filebrowser、qBittorrent、USB 打印、DDNS、UPnP、WOL、多拨（mwan3 /
syncdial）、QoS、Netdata、nlbwmon、onliner、pushbot、serverchan、frpc / nps / n2n、OpenVPN /
IPSec / SoftEther / ZeroTier、iStore 应用商店、`material` / `netgear` 主题、`zh-tw` 语言。

> OpenClash 为纯 LuCI 插件，mihomo 内核在**首次启动时联网拉取**。旁路由本身必须能出网（经主路由），否则内核下载会失败。

<br>

## 编译流程与关键机制

工作流（`.github/workflows/x86_64.yml`、`x86_64Lite.yml`）按以下顺序执行：

```
初始化环境 → 拉取 LEDE 源码 → 缓存 → 加载自定义源(configure.sh) → 更新/安装 feeds
→ 载入机型配置(x86_64.config) → 追加驱动(Driver.config) → 应用插件配置(luci/*.config)
→ 拉取插件源码(package.sh) → 编译 → 上传 bin → 打包 Release
```

三处需要理解的设计：

**1. 旁路由配置为什么放在 `uci-defaults` 而不是改 `config_generate`。**
现行 LEDE 的 `package/base-files/files/bin/config_generate` 已重构为 `/etc/board.json` 驱动，内部只用 `uci -q batch` 生成配置，**不存在** `set network.lan.xxx` 这类字面行。向该文件末尾 `echo` 追加 `set ...` 只会被 shell 当作内建 `set` 命令执行，永远写不进 UCI。
因此 `configure.sh` 实际生成 `package/base-files/files/etc/uci-defaults/99-bypass-router`，在设备**首次启动**时（早于 network 服务）用 `uci batch` 写入接口、DHCP、时区配置，执行完由系统自动移除。该机制与源码实现解耦，不受上游重构影响。`config_generate` 内只保留一处兜底（`192.168.1.1` → `192.168.5.111`）。

**2. 无用的 feed 直接剔除，且判重必须按 feed 名而非整行。**
LEDE 自带 `feeds.conf.default` 默认启用 `helloworld`，构建脚本历史上还追加过 PassWall 与 iStore 源。这些源只为已移除的插件服务，`feeds update` 每次仍要完整同步，属纯耗时。`configure.sh` 的 `drop_feed` 按 feed 名正则匹配后注释掉对应行。不能按整行比对：上游条目 URL 带 `.git` 后缀，整行精确匹配会漏判——早期正是这一点导致同名源被重复追加，`scripts/feeds update -a` 以 `Duplicate feed name` 直接中断编译。

**3. 插件开关必须显式写 `is not set`。**
buildroot 对 `.config` 中**未出现**的符号会回落到 LEDE 默认值，仅删除 `CONFIG_PACKAGE_xxx=y` 行等于没有关闭。因此被移除的插件在 `configs/luci/*.config` 中逐条写了 `# CONFIG_PACKAGE_xxx is not set`。

<br>

## 仓库结构

```
.github/workflows
├── ActionTrigger.yml        定时触发（需在 Actions 页手动启用）
├── x86_64.yml               Standard 变体
└── x86_64Lite.yml           Lite 变体

configs/
├── Driver.config            USB / 文件系统驱动追加项
├── x86_64.config            机型配置（内核、根分区、镜像格式）
└── luci/
    ├── Standard.config      插件配置，根分区 900MB
    └── Lite.config          插件配置，根分区 800MB

configure.sh                 固件参数：网络、密码、时区、feeds
package.sh                   插件源码拉取（当前仅 OpenClash）
```

`Standard.config` 与 `Lite.config` 当前插件集完全相同，差异只有 `CONFIG_TARGET_ROOTFS_PARTSIZE`。保留两份是为了将来按需分化。

<br>

## 常见改动点

| 需求 | 改动位置 |
|---|---|
| 改管理地址 / 网关 / DNS / 网卡 / 密码 | `configure.sh` 顶部可调参数区 |
| 增删插件 | `configs/luci/Lite.config` 与 `Standard.config`（两处同改） |
| 新增需从源码编译的插件 | 在 `package.sh` 追加 `git clone`，并在配置中置 `=y` |
| 驱动 / 文件系统支持 | `configs/Driver.config` |
| 根分区大小、镜像格式 | `configs/x86_64.config` 与两份 `luci/*.config` |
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
3. `ActionTrigger.yml` 定时任务（每周）

> Fork 仓库的定时工作流会被 GitHub 自动停用（状态 `disabled_fork`），需在 Actions 页手动 **Enable workflow**，否则周更不会运行。

<br>

## 产出物

| 变体 | 根分区 | 镜像 |
|---|---|---|
| `x86_64`（Standard） | 900MB | `ext4-combined` / `squashfs-combined`（含 `.efi` 变体），`.img.gz` |
| `x86_64Lite`（Lite） | 800MB | 同上 |

`ISO` 与 `VMDK` 镜像已关闭（`configs/x86_64.config` 中 `CONFIG_ISO_IMAGES=n`、`CONFIG_VMDK_IMAGES=n`）。

根分区大小由 `CONFIG_TARGET_ROOTFS_PARTSIZE` 决定（Standard 900 / Lite 800）。若需要更大的可用空间，在 `configs/luci/*.config` 中调大该值后重新编译，而不是刷机后再扩容。

<br>

## 注意事项

- **这是旁路由固件，不是主路由**。它不提供 DHCP，终端拿不到它的地址；必须手动把网关/DNS 指向 `192.168.5.111`。
- **默认密码为 `password`**，刷机后请立即修改（或在 `configure.sh` 中替换 `ROOT_PASSWORD_HASH` 后重新编译）。
- **`eth0` 假设**：多网口 x86 机器的首个网口不一定是 `eth0`。若刷机后无法连通，改 `LAN_DEV` 重新编译。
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
