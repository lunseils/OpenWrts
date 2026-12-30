# 终极优化x86_64单臂旁路由固件 · OpenWrt/LEDE 云编译

一个**只为旁路由（旁路网关）用途**服务的高度定制精简固件，由 GitHub Actions 从 `coolsnowwolf/lede` 源码自动编译。
不是通用软路由固件：它不做 DHCP、不做 PPPoE 拨号、不承担主路由职责，只负责**转发加速 + 透明代理 + 局域网 KMS 激活**。

[![Issues][issues-shield]][issues-url]
[![MIT License][license-shield]][license-url]

！！！！！！！注意：使用本固件须看完整说明内容！！！！！！！

## 目录

- [这套固件是什么](#这套固件是什么)
- [网络与默认参数](#网络与默认参数)
- [虚拟化部署（PVE）](#虚拟化部署pve)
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
| 源码 | 唯一来源 [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede)，本仓库独立维护 |
| 代理方案 | OpenClash（mihomo 内核）为默认入口；另带 v2rayA（xray-core 内核）可选，两者透明代理二选一 |
| 不启用 | DHCPv4 服务、RA 通告、DHCPv6 应答、NDP 代理、IPv6 前缀委派；无 WAN 接口，不做 PPPoE 拨号 |
| 已裁剪 | 树莓派、Rockchip（NanoPi / Orange Pi）等非 x86 机型的工作流与配置 |

本仓库**独立维护**：源码只从 `coolsnowwolf/lede` 拉取，构建依赖清单、插件配置、网络参数、工作流全部自带，不从任何派生仓库同步，也不需要其分支存在。

相对通用软路由固件的取舍：

1. **只保留 x86_64**，其余机型工作流与 `configs/*.config` 已删除；
2. **网络参数改为旁路由模型**（静态地址 + 指向主路由的网关/DNS + 关闭全部 DHCP 与 IPv6 分配）；
3. **插件集收敛为最小集合**（代理 + KMS + 队列与拥塞控制 + 运维件），移除应用商店与全部存储/下载/VPN/监控类插件；
   `luci-app-turboacc` 一并移除——`coolsnowwolf/luci` 的 `openwrt-25.12` 分支已无该应用（仅 `master` 与 `openwrt-24.10` 保留），在此配置里写 `=y` 只会静默失效，镜像中根本不会有它；其功能已被 `kmod-tcp-bbr`（BBR）与 `kmod-nft-fullcone`（FullCone 内核支撑）覆盖，flow offload 部分则本就必须关闭；
4. **两个变体插件配置逐行一致**，差异只有两处：根分区（Lite 800MB / Standard 900MB）、Standard 额外追加 `configs/Driver.config` 的驱动（`EXTEND_DRIVER: true`，Lite 为 `false`）。

<br>

## 网络与默认参数

| 项 | 值 | 可改位置 |
|---|---|---|
| 管理地址 | `192.168.5.111/24` | `configure.sh` 顶部 `LAN_IP` |
| 绑定的物理网卡 | `eth0` | `configure.sh` 顶部 `LAN_DEV` |
| 默认网卡模型 | VirtIO（`virtio_net` 内核内置；PVE 选 **VirtIO (paravirtualized)**，已移除 E1000 兼容驱动） | `configs/luci/*.config` 网卡驱动段 + 两个工作流断言 |
| 上游网关 | `192.168.5.1` | `configure.sh` 顶部 `LAN_GATEWAY` |
| DNS | `192.168.5.1`（交主路由解析，避免 DNS 泄漏） | `configure.sh` 顶部 `LAN_DNS` |
| 用户名 / 密码 | `root` / `password`（`$6$` SHA-512 哈希，刷机后请立即修改） | `configure.sh` 顶部 `ROOT_PASSWORD_HASH` 或仓库 Secret 同名项 |
| DHCPv4 | 关闭（`dhcp.lan.ignore=1` + `dhcp.lan.dhcpv4=disabled`，两者缺一都会让 LuCI 显示成「服务器」） | `configure.sh` 首启脚本 |
| IPv6 | 默认不分发：不发 RA、不响应 DHCPv6、不做 NDP 代理（`bypass.guard.ipv6=1` 可放开） | — |
| 时区 | `CST-8` / `Asia/Shanghai` | `configure.sh` |
| Flow Offload / SFE | 关闭（会绕过 tproxy，见下） | `configure.sh` 预置段 + 守卫 |
| 拥塞控制 | `bbr` + `fq` 队列 | 同上 |
| ICMP 重定向 | 不发送、不接受（`all` 与接口级都写） | 同上 |
| 配置固化 | 每次启动由 `/etc/init.d/bypass-guard` 纠正，防止升级保留配置后 DHCP 复活 | `configure.sh` |
| NTP | 国内源（阿里 / pool / Cloudflare） | 同上 |
| 界面语言 | 中文（`luci.main.lang=zh_cn`） | 同上 |

**接入方式**：终端保持由主路由 `192.168.5.1` 分配地址，把**网关与 DNS 手动指向 `192.168.5.111`** 才会经旁路由出网。
旁路由自身通过 `192.168.5.1` 出网；它不在 DHCP 中宣告自己，因此不会自动接管任何终端。

> 首次刷写后如果浏览器打不开管理页，先确认网线插在 `eth0`；多网口机器首口不一定是 `eth0`，此时改 `LAN_DEV` 重新编译，或临时接显示器 `ip link` 查看网卡名。

### 内核与转发预置

`configure.sh` 在编译期把内核参数写入镜像的 `/etc/sysctl.d/99-bypass-router.conf`：`/etc/init.d/sysctl` 为 `START=11`（早于 `network`），按文件名顺序加载，`99-` 前缀保证覆盖 LEDE 自带的 `10-default.conf`。转发相关开关另有部分通过首启的 `99-bypass-router` 写 UCI。

| 项 | 预置值 | 不预置的后果 |
|---|---|---|
| `net.ipv4.conf.all/default/eth0.send_redirects` | `0` | 单臂形态进出同为 `eth0`，内核会判定「终端可直连主路由」而发 ICMP redirect，终端据此改走主路由，**整段流量绕过旁路由与代理**。`all` 只是新建接口的模板，已存在的 `eth0` 必须单独写接口级 |
| `accept_redirects`（IPv4 / IPv6，含 `eth0`） | `0` | 自身路由表被对端的 redirect 改写 |
| `net.ipv4.conf.all/default/eth0.rp_filter` | `0` | 严格反向路径过滤会把「从 `eth0` 进、路由出口也是 `eth0`」的包判为源地址异常丢弃，而这正是单臂转发；内核取 `max(all, 接口)`，接口级必须一并置 0 |
| `net.ipv4.ip_forward` | `1` | 与 LEDE 默认一致，显式固定以免将来默认值变动 |
| `net.core.default_qdisc` / `net.ipv4.tcp_congestion_control` | `fq` / `bbr` | 代理长肥管道下吞吐与延迟明显劣化。`sch_fq.ko`、`tcp_bbr.ko` 必须列入 `/etc/modules.d/99-tcp-bbr` 才会在 `sysctl`（`START=11`）之前加载，否则写值被内核以 `ENOENT` 拒绝，系统静默留在 `cubic`（详见关键机制第 8 条） |
| `net.ipv4.ip_local_port_range` | `1024 65535` | 代理高并发时出站端口耗尽 |
| `net.netfilter.nf_conntrack_max` | `131072` | 连接表写满后新连接被直接丢弃（2 GB 内存下约占 40 MB） |
| `net.core.rmem_max` / `wmem_max`、`tcp_rmem` / `tcp_wmem` | `16 MB` 上限 | OpenClash 在内核态与用户态各持一份连接，收发窗口过小时大带宽单流跑不满 |
| `firewall.flow_offloading` / `flow_offloading_hw` | `0` | flow offload 生效后已建立连接不再经过 netfilter 钩子，OpenClash 的 nft tproxy 规则对这部分连接失效，典型表现是「部分站点时走代理时不走」。fw4 默认即为 `0`，此处显式固定以免上游默认值变更 |
| `system.ntp.server` | `ntp.aliyun.com`、`cn.pool.ntp.org`、`time.cloudflare.com` | LEDE 默认指向 `*.openwrt.pool.ntp.org`，国内首次校时常超时，订阅下载与证书校验会失败 |
| `luci.main.lang` | `zh_cn` | 界面默认英文 |

之所以用 `/etc/sysctl.d/` 而不是在首启脚本里 `sysctl -w`：该服务在网卡创建**之前**执行，只写 `all` / `default` 就能让随后创建的 `eth0` 继承模板，避免「设置时 `eth0` 还不存在」的失败；`sysctl -e` 也会跳过尚未加载模块的参数而不中断启动。

<br>

## 虚拟化部署（PVE）

本固件的典型运行环境是 Proxmox VE 虚拟机，单网卡桥接到 `vmbr0`，即标准单臂旁路由形态。

### 网卡模型：选 VirtIO

| 模型 | 驱动 | 固件内来源 | 建议 |
|---|---|---|---|
| **VirtIO（半虚拟化）** | `virtio_net` | 内核内置（`target/linux/x86/64/config-6.*` 中 `CONFIG_VIRTIO_NET=y`） | **默认与首选** |
| VMware vmxnet3 | `vmxnet3` | 内核内置（`CONFIG_VMXNET3=y`） | 可用，次选 |
| Intel E1000e | `e1000e` | x86 的 `DEFAULT_PACKAGES` 已含 `kmod-e1000e` | 可用（PCIe 82574） |
| Intel E1000 | `e1000` | **未打包**（`CONFIG_PACKAGE_kmod-e1000` 已关闭） | 不可用；PVE 默认 E1000 模型需先改 VirtIO |

旁路由承担的是**全部内网终端的转发**，网卡的小包吞吐与宿主 CPU 占用直接决定体验，所以这个选择是有实际差别的，不是「都能用」的无差别项：

| 维度 | VirtIO | E1000 |
|---|---|---|
| 实现方式 | Guest 与宿主共享环形队列，数据不进入硬件模拟层 | QEMU 完整模拟一颗 PCI 千兆网卡（82540EM） |
| 吞吐上限 | 接近宿主桥接上限 | 受模拟千兆链路限制 |
| 小包转发（pps） | 高 | 低，每包都要陷入 QEMU |
| 宿主 CPU 占用 | 低 | 高，转发越忙越明显 |
| 多队列（Multiqueue） | 支持，可绑多个 vCPU | 单队列 |
| MTU | 支持大帧 | 支持有限 |
| TSO / GSO / GRO | 生效 | 经模拟层基本失效 |

E1000 唯一的优势是「任何系统都能识别」的极端兼容性，而 OpenWrt/LEDE 内核原生内置 `virtio_net`，这项优势在这里没有价值。旁路由上还叠加了 OpenClash 的 tproxy + 用户态转发，CPU 开销本就高于纯路由，网卡再走模拟层会在高负载时放大抖动。

> **本固件的默认网卡是 VirtIO，已移除 E1000 兼容兜底。** 两份 `luci/*.config` 不再选入 `CONFIG_PACKAGE_kmod-e1000`（改为 `is not set`），两个工作流在编译前断言上游 `target/linux/x86/` 内核配置含 `CONFIG_VIRTIO_NET=y`、且 `.config` 中 `kmod-e1000` 保持关闭。PVE 新建虚拟机默认选的是 Intel E1000（模拟 82540EM），**刷本固件前必须先把网卡模型改成 VirtIO**；若仍用 E1000，开机后 `ip link` 只有 `lo`、没有任何网口（无报错），不是网络配置错了，是驱动不存在。

### 网卡名

OpenWrt/LEDE 不带 systemd-udevd，不会出现 `ens18` 这类可预测命名，网卡由内核按注册顺序命名为 `eth0`、`eth1`……。单网卡虚拟机就是 `eth0`，与 `configure.sh` 的 `LAN_DEV` 默认值一致，**无需修改**。若控制台 `ip link` 显示的不是 `eth0`，改 `LAN_DEV` 后重编。

网卡名与型号无关：VirtIO、vmxnet3、E1000e 在单网卡虚拟机下都注册为 `eth0`，因此**在 PVE 里切换网卡模型不需要重新编译固件**（前提是目标模型的驱动已在固件内：`virtio_net` / `vmxnet3` 内核内置，`e1000e` 随 x86 `DEFAULT_PACKAGES` 自带；E1000 已从固件移除）。

### PVE 侧设置

| 项 | 设置 | 原因 |
|---|---|---|
| 网卡模型 | **VirtIO (paravirtualized)** | 单臂旁路由要转发全网流量，模拟网卡性能不够，见上一节 |
| 网卡 → 桥接 | `vmbr0` | 需与主路由同一二层域，旁路由才能双向转发 |
| Multiqueue | 设为 **vCPU 数**（如 4 核填 4） | VirtIO 多队列可让不同 vCPU 并行收包，多流并发时收益明显；E1000 无此选项 |
| MTU | 保持 **1500** | VirtIO 支持大帧，但需 `vmbr0`、交换机、主路由同时一致，单臂链路上不一致会丢大包 |
| VM 网卡 Firewall | **不勾选**（或 Datacenter 防火墙未启用） | 勾选后 PVE 以 nftables 过滤该 VM 的转发流量，旁路由转发会被丢弃 |
| 混杂模式 / 多 MAC | 不需要 | 三层转发只用自身 MAC，不做透明桥 |
| 磁盘总线 | SATA / SCSI / VirtIO Block 均可 | `SCSI_VIRTIO`、`VIRTIO_BLK` 均内核内置 |
| BIOS | UEFI 用 `*-efi` 镜像；SeaBIOS 用非 efi | — |

写盘（PVE 宿主机执行）：

```sh
gunzip openwrt-x86-64-generic-squashfs-combined-efi.img.gz
qm importdisk <vmid> openwrt-x86-64-generic-squashfs-combined-efi.img local-lvm
# 再到 VM 的硬件页把该磁盘挂到总线，并在「选项 → 启动顺序」里设为第一启动项
```

### 与主路由同网段的前提

`vmbr0` 上的 PVE 宿主机、终端、旁路由同处 `192.168.5.0/24`，因此：

- `192.168.5.111` 必须空闲，不能与宿主机或其它设备冲突
- 终端**手动**把网关/DNS 指到 `192.168.5.111` 才会经过旁路由；宿主机自身默认网关仍是主路由，不受影响
- 进出流量共用同一块虚拟网卡，这是正常的单臂形态，不需要第二块网卡

<br>

## 固件特性

按四组说明，每项均可在 `configs/` 或 `configure.sh` 中对应到具体开关。

### 网络模型

| 项 | 实现 |
|---|---|
| 接口 | LAN 直接绑 `eth0`（`network.lan.device`），无 `br-lan` 桥接；**不存在 WAN 接口** |
| 地址 | 静态 `192.168.5.111/24`，网关与 DNS 均指向主路由 `192.168.5.1` |
| DHCPv4 | 关闭，需**两个字段同时写**：`dhcp.lan.ignore=1`（dnsmasq 加 `--no-dhcp-interface`）与 `dhcp.lan.dhcpv4=disabled`（24.10 起的显式模式，决定 `--dhcp-range` 是否生成及 LuCI 显示）。只写前者时实际不应答、但界面仍显示「服务器」 |
| IPv6 | 默认不分发：`ra=disabled`、`dhcpv6=disabled`、`ndp=disabled`、`delegate=0`；协议栈保留（`CONFIG_IPV6=y`）与 `odhcpd` 保留，将来要做 IPv6 旁路由时把 `bypass.guard.ipv6` 设为 `1` 再改 `dhcp.lan` 的三项即可（见第 9 条） |
| odhcpd | `maindhcp=0`，不接管 DHCPv4 |
| 生效方式 | 首启由 `/etc/uci-defaults/99-bypass-router` 写入（执行后自动删除）；此后每次启动由 `/etc/init.d/bypass-guard`（`START=18`）纠正，见[编译流程与关键机制](#编译流程与关键机制)第 9 条 |

> `ppp`、`ppp-mod-pppoe`、`odhcp6c`、`odhcpd-ipv6only` 随 LEDE 的 `DEFAULT_PACKAGES.router` 进入固件，但**没有任何接口引用**，既不会拨号也不会分配地址。要彻底剔除，须在 `configs/luci/*.config` 中显式写 `is not set`（原因见「编译流程与关键机制」第 3 条）。

### 代理与加速

- **透明代理**：`luci-app-openclash` + mihomo 内核，支持 redirect / tproxy / tun 三种接管；内核在首次启动时联网下载
- **v2rayA 备选**：`v2raya` + `luci-app-v2raya` + `xray-core`，自带 Web 面板（`http://192.168.5.111:2017`）。首启脚本默认启用服务但不开透明代理，可在面板里导入节点后再启用；**其透明代理与 OpenClash 二选一**（同时开启会互相覆盖 nftables 规则）。xray-core 关闭了 NaiveProxy 出站（`CONFIG_XRAY_CORE_NAIVE`），不引入 Chromium/Cronet 原生库
- **拥塞控制**：`fq` 队列 + `bbr` 拥塞控制（`kmod-sched` 的 `sch_fq.ko`、`kmod-tcp-bbr` 的 `tcp_bbr.ko`），由 `/etc/modules.d/99-tcp-bbr` 常驻模块、编译期 sysctl 与首启脚本三重固定，见「[内核与转发预置](#内核与转发预置)」
- **DNS 单一接管**：解析由 dnsmasq（`dnsmasq-full`）承担、分流劫持由 OpenClash 承担，镜像内不含任何额外 DNS 加速组件，不存在争抢 53 端口
- **nftables 支撑**：`kmod-nft-nat`、`kmod-nft-tproxy`、`kmod-tun`
- **FullCone NAT 已具备内核支撑、但未启用**：`kmod-nft-fullcone` 随 `luci-app-openclash` 的依赖进入镜像（manifest 中可见 `6.18.67.2023.05.17~07d93b62-r3`），firewall4 侧补丁也在源码中；`firewall.@defaults[0].fullcone_nat` 保持默认 `0`，需要时在 防火墙 → 常规设置 打开即可，无需重编

### 服务

- **KMS**：`vlmcsd` 后端 + `luci-app-vlmcsd` 界面 + `luci-i18n-vlmcsd-zh-cn` 语言包，供内网 Windows / Office 激活
- **运维**：ttyd 网页终端、autoreboot 定时重启、poweroff 一键关机、firewall 防火墙界面

### 界面与产物

- 主题仅 `luci-theme-argon` 与 `luci-theme-bootstrap`；语言仅 `en` 与 `zh-cn`
- 镜像仅 squashfs 的 combined（含 EFI 变体）；ext4、ISO、VMDK 关闭
- 自动构建：`cron '0 16 */7 * *'`，即每月 1/8/15/22/29 日 16:00 UTC（北京时间次日 00:00）。`ActionTrigger.yml` 用仓库自带 `GITHUB_TOKEN` 直接调 `workflow_dispatch` API 触发两个变体，不依赖任何外部触发服务；Release 保留最近 18 个，历史运行记录每个工作流保留最近 1 条

<br>

## 自带插件

固件只保留与旁路由转发、代理、激活相关的插件。

| 类别 | 插件 |
|---|---|
| 透明代理 | `luci-app-openclash`（mihomo 内核）；`v2raya` + `luci-app-v2raya`（xray-core 内核，Web 面板 2017 端口，可选，与 OpenClash 透明代理二选一） |
| 代理支撑 | `kmod-nft-nat`、`kmod-nft-tproxy`、`kmod-tun` |
| KMS 激活 | `luci-app-vlmcsd`、`vlmcsd`、`luci-i18n-vlmcsd-zh-cn` |
| 队列与拥塞控制 | `kmod-sched`（`sch_fq`）、`kmod-tcp-bbr`（`tcp_bbr`）——纯内核件，无 LuCI 应用；`luci-app-turboacc` 不在镜像内（原因见「[这套固件是什么](#这套固件是什么)」第 3 条） |
| 运维 | `luci-app-ttyd`、`luci-app-autoreboot`、`luci-app-poweroff`、`luci-app-firewall` |
| 协议 | `luci-proto-wireguard`（仅 protocol，无 LuCI 应用） |
| 网卡驱动 | **默认 VirtIO**：`virtio_net` 内核内置（`CONFIG_VIRTIO_NET=y`）；`vmxnet3` 内核内置，`e1000e` 随 x86 `DEFAULT_PACKAGES`；**不再包含 `kmod-e1000`**，见「[虚拟化部署（PVE）](#虚拟化部署pve)」 |
| 驱动（仅 Standard） | `configs/Driver.config`：USB 主控 / USB 以太网卡 / USB 存储 / USB 串口、f2fs / squashfs / xfs、`kmod-inet-diag`。**Lite 变体不含这些驱动**，详见「[两个变体怎么选](#两个变体怎么选)」 |
| 主题 / 语言 | `luci-theme-argon`、`luci-theme-bootstrap`；`en`、`zh-cn` |

已移除（与旁路由无关）：FlClash（sing-box 内核）、PassWall2、SSR Plus、AdGuard Home、SmartDNS、
MentoHUST、UnblockNeteaseMusic、应用过滤（OAF / AppFilter）、Docker / Dockerman、Samba / NFS /
CIFS / vsftpd / rclone / filebrowser、qBittorrent、USB 打印、DDNS、UPnP、WOL、多拨（mwan3 /
syncdial）、QoS、Netdata、nlbwmon、onliner、pushbot、serverchan、frpc / nps / n2n、OpenVPN /
IPSec / SoftEther / ZeroTier、iStore 应用商店、`material` / `netgear` 主题、`zh-tw` 语言。

`configs/Driver.config` 原为上游的「全量 USB 驱动」清单，含 `smartdns` 核心、3G/4G 拨号工具（`comgt` / `qmi-utils` / `umbim` / `uqmi` / `usb-modeswitch`）、iPhone 共享工具（`usbmuxd` 系列）、USB 打印与音频驱动、NFS 内核模块，均与本固件用途无关，已移除；现只保留不依赖用户态也有意义的内核驱动。

> OpenClash 为纯 LuCI 插件，mihomo 内核在**首次启动时联网拉取**。旁路由本身必须能出网（经主路由），否则内核下载会失败。
> v2rayA 的内核 `xray-core` 随固件编译，无需联网下载；首启脚本把 `/etc/config/v2raya` 的 `enabled` 置 `1`，面板地址 `http://192.168.5.111:2017`。**OpenClash 与 v2rayA 的透明代理不能同时开启**，只保留一个。

<br>

## 编译流程与关键机制

工作流（`.github/workflows/x86_64.yml`、`x86_64Lite.yml`）按以下顺序执行：

```
初始化环境 → 拉取 LEDE 源码 → 缓存 → 加载自定义源(configure.sh) → 更新/安装 feeds
→ 载入机型配置(x86_64.config) → 追加驱动(Driver.config，仅 Standard) → 应用插件配置(luci/*.config)
→ 拉取插件源码(package.sh) → 编译 → 上传 bin → 打包 Release
```

九处需要理解的设计：

**1. 旁路由配置为什么放在 `uci-defaults` 而不是改 `config_generate`。**
现行 LEDE 的 `package/base-files/files/bin/config_generate` 已重构为 `/etc/board.json` 驱动，内部只用 `uci -q batch` 生成配置，**不存在** `set network.lan.xxx` 这类字面行。向该文件末尾 `echo` 追加 `set ...` 只会被 shell 当作内建 `set` 命令执行，永远写不进 UCI。
因此 `configure.sh` 实际生成 `package/base-files/files/etc/uci-defaults/99-bypass-router`，在设备**首次启动**时（早于 network 服务）用 `uci batch` 写入接口、DHCP、时区配置，执行完由系统自动移除。该机制与源码实现解耦，不受上游重构影响。`config_generate` 内只保留一处兜底（`192.168.1.1` → `192.168.5.111`）。

**2. 无用的 feed 直接剔除，且判重必须按 feed 名而非整行。**
LEDE 自带 `feeds.conf.default` 默认启用 `helloworld`，构建脚本历史上还追加过 PassWall 与 iStore 源。这些源只为已移除的插件服务，`feeds update` 每次仍要完整同步，属纯耗时。`configure.sh` 的 `drop_feed` 按 feed 名正则匹配后注释掉对应行。不能按整行比对：上游条目 URL 带 `.git` 后缀，整行精确匹配会漏判——早期正是这一点导致同名源被重复追加，`scripts/feeds update -a` 以 `Duplicate feed name` 直接中断编译。

**3. 插件开关必须显式写 `is not set`。**
buildroot 对 `.config` 中**未出现**的符号会回落到 LEDE 默认值，仅删除 `CONFIG_PACKAGE_xxx=y` 行等于没有关闭。因此被移除的插件在 `configs/luci/*.config` 中逐条写了 `# CONFIG_PACKAGE_xxx is not set`。

**4. 构建依赖清单放在仓库内，不引用外部 URL。**
`Initialization environment` 步骤现在从仓库根目录的 `openwrt-env` 读取 apt 包清单（内容即 LEDE 官方 README 的 Ubuntu 依赖）。此前该步骤用 `curl` 拉取一个远程 raw 地址，而那个地址指向的分支并不存在，请求返回 404，命令替换结果为空，`apt-get install` 在无包名状态下执行——依赖到底有没有装上，日志里看不出来。清单收进仓库后，构建期的外部依赖只剩 `coolsnowwolf/lede` 一处。

**5. 内核参数分两处落地：`sysctl.d` 管全局，首启脚本补接口级。**
`/etc/init.d/sysctl` 是 `START=11`，早于 `network`（`START=20`），文件按名排序加载，`99-` 前缀保证覆盖 LEDE 的 `10-default.conf`。关键在于 `all` / `default` **只决定新建接口的默认值，对已存在的 `eth0` 不追溯**：`send_redirects`、`accept_redirects` 的实际判定只看接口级，`rp_filter` 取 `max(all, 接口)`。所以仅写 `net.ipv4.conf.all.send_redirects=0` 并不能阻止单臂形态下发 redirect——实测 `eth0.send_redirects` 仍为 `1`，终端一旦收到 redirect 就会改走主路由，流量整段绕开本机。`99-bypass-router.conf` 现在显式写入 `net.ipv4.conf.eth0.send_redirects/accept_redirects/rp_filter`（接口名由 `LAN_DEV` 模板替换），首启脚本再兜底一次。

**6. LuCI 运行链在配置里显式写死，不依赖 Kconfig 的 `select` 传播。**
LEDE 当前的 `luci` 集合 `DEPENDS:=+luci-light +luci-app-package-manager`，正常情况下由 Kconfig 的 `select` 自动拉入整条依赖。但 feeds 里存在一处递归依赖环（`firewall4 ← openwrt-fttr ← fttr-zte-mesh → rpcd ← attendedsysupgrade-common ← luci-app-attendedsysupgrade → luci → firewall → iptables ← passwall`），`make defconfig` 撞到它会以 `recursive dependency detected!` 中止符号求解，`select` 传播出的依赖整段丢失：`CONFIG_PACKAGE_luci=y` 被保留，而 `luci-light`、`luci-app-package-manager`、`uhttpd` 全部回落成 `n`。此时前 13 个编译步骤全绿，直到 `package/install` 才报 `luci-light (no such package)`，前面一小时的编译全部作废。
因此 `configs/luci/*.config` 中显式列出了 LuCI 运行链（`luci`、`luci-light`、`luci-mod-admin-full`、`uhttpd`、`rpcd`、`ucode` 共 25 项），代价几百 KB，换来确定性。工作流在 `make defconfig` 之后还加了一道硬校验：缺任一关键符号就以 `::error::` 立即失败，不再等到一小时后。

**7. 构建期预置 `erofs-utils` 源码，绕开上游失效的下载地址。**
`tools-y` 里的工具不归 `.config` 管（`tools/Makefile` 写死 `tools-y += erofs-utils`），而 LEDE 的 `tools/erofs-utils/Makefile` 把源指向 `git.kernel.org` 的 cgit 快照：tag 名是 `v1.8.10`，拼出来的文件名却是 `erofs-utils-1.8.10.tar.gz`。cgit 对该 ref 返回 **HTTP 200 + 空响应**，`buildroot` 算出的 sha256 是空文件哈希（`e3b0c442…`），与 `PKG_HASH` 不符；转去 `sources.cdn.openwrt.org` / `sources.openwrt.org` / `mirror2.openwrt.org` 又都是 404，于是 `ERROR: tools/erofs-utils failed to build`。
`configure.sh` 因此在配置阶段按 tag 从 GitHub 取同一份源码写入 `dl/`——其 sha256 与 Makefile 里的 `PKG_HASH` **完全一致**，`buildroot` 校验通过后不再联网。上游修好 URL 或换版本时该段自动跳过（以 `Makefile` 里是否仍有 `erofs-utils.git/snapshot` 为判据）。先前几轮构建能过，是因为 `dl/` 由 Actions 缓存恢复，源码根本没有联网下载（旧日志里搜不到对 `git.kernel.org` 的请求）；本次 Cache 步骤报 `Cache mode: write`（只写不读，未命中），`dl/` 为空，潜伏问题才暴露出来。

**8. `bbr` 靠 `/etc/modules.d/` 常驻，不是「包里选了就会加载」。**
`kmod-tcp-bbr` 只负责把 `tcp_bbr.ko` 打进镜像；模块何时加载由 `AUTOLOAD` 决定——内核在**首次使用该拥塞算法时**才拉起它，而 `/etc/init.d/sysctl`（`START=11`）跑在任何 TCP 连接之前。于是写 `net.ipv4.tcp_congestion_control = bbr` 时模块尚不存在，内核返回 `ENOENT`，`sysctl -e` 静默跳过，系统继续用 `cubic`。`default_qdisc = fq` 不受影响（赋值 qdisc 会顺带拉起 `sch_fq`），所以这个错误非常隐蔽：`fq` 生效、`bbr` 不生效，日志里也无线索。
对策是让模块在 boot 阶段常驻：`configure.sh` 在源码树内写 `package/base-files/files/etc/modules.d/99-tcp-bbr`（内容 `tcp_bbr`、`sch_fq`），`/etc/init.d/boot` 会在 `sysctl` 之前加载；首启脚本再 `modprobe` 一次并回写，作为上游时序变更后的兜底。

**9. 关闭 DHCP 不能只写 `ignore`，且必须在每次启动复核。**
24.10 起，接口 DHCP 多了一个显式字段 `dhcpv4`（`server` / `relay` / `disabled`，缺省 `server`）。它与旧的 `ignore` 是两条独立路径：`ignore=1` 让 `dnsmasq` 给该接口加 `--no-dhcp-interface` 并直接 `return`，不再生成 `--dhcp-range`；`dhcpv4=disabled` 则只抑制 `--dhcp-range`。**只写 `ignore` 时，实际不会分配地址，但 LuCI 的「DHCPv4 模式」仍显示「服务器」**——用户在界面上看到的就是「DHCP 开着」，且他一旦点了保存，LuCI 会按当前表单回写 `dhcpv4`，`ignore` 可能被一并覆盖，DHCP 真正复活。所以两个字段必须同时写，地址池字段（`start` / `limit` / `leasetime`）一并删除。
另一层问题在于**时机**：`uci-defaults` 只在首次启动执行一次。升级时保留 `/etc/config`、或在 LuCI 里误改，配置不会自己纠回。因此 `configure.sh` 另生成 `/etc/init.d/bypass-guard`（`START=18`，晚于 `sysctl` 的 11、早于 `dnsmasq` 的 19 与 `network` 的 20），每次启动检查 DHCPv4/DHCPv6/RA/NDP/NDP 代理、`odhcpd.maindhcp`、`flow_offloading`，不符即改写并 `commit`，同时重写 `bbr`/`fq` 与接口级 `send_redirects`/`rp_filter`。首启脚本末尾执行 `bypass-guard enable` 建立 `S18` 链接。守卫只纠正上述固定项，幂等：值已正确时不写配置、不打日志。
守卫另留了一个逃生开关：`/etc/config/bypass` 里 `guard.ipv6=1` 时，它不再改写 `ra` / `dhcpv6` / `ndp`，只保留 DHCPv4 与 offload 的纠正。将来启用 IPv6 分发时按这个顺序做即可，配置不会被下次重启打回：

```sh
uci set bypass.guard.ipv6='1'
uci commit bypass
# 之后按需设置 dhcp.lan.ra / dhcpv6 / ndp（如 ra=server、dhcpv6=server、ndp=relay）
```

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

configure.sh                 固件参数：网络、密码、时区、feeds、内核参数、首启脚本与固化守卫
package.sh                   插件源码拉取（当前仅 OpenClash）
```

`Standard.config` 与 `Lite.config` 的插件集逐行相同，仅 `CONFIG_TARGET_ROOTFS_PARTSIZE` 一处数值不同（900 / 800），保留两份是为将来按需分化。两个变体在编译期的真实差异还有 `EXTEND_DRIVER`：Standard 为 `true`，会把 `Driver.config` 追加到 `.config`；Lite 为 `false`，不追加任何驱动。

<br>

## 常见改动点

| 需求 | 改动位置 |
|---|---|
| 改管理地址 / 网关 / DNS / 网卡 / 密码 | `configure.sh` 顶部可调参数区 |
| 改默认网卡模型（VirtIO / E1000） | 两份 `configs/luci/*.config` 网卡驱动段；同时改两个工作流的 `missing` 与 `CONFIG_VIRTIO_NET` / `kmod-e1000` 断言 |
| 增删插件 | `configs/luci/Lite.config` 与 `Standard.config`（两处同改） |
| 新增需从源码编译的插件 | 在 `package.sh` 追加 `git clone`，并在配置中置 `=y` |
| 驱动 / 文件系统支持 | `configs/Driver.config`；要让 Lite 也生效，改 `x86_64Lite.yml` 的 `EXTEND_DRIVER` 为 `true` |
| 镜像格式（ISO / VMDK 开关） | `configs/x86_64.config` |
| 根分区大小 | 两份 `configs/luci/*.config` 的 `CONFIG_TARGET_ROOTFS_PARTSIZE` |
| 内核参数（转发 / 拥塞控制 / conntrack） | `configure.sh` 的 `SYSCTL_FILE` 段落 |
| 防火墙的 flow offloading 开关 | `configure.sh` 首启脚本里的 firewall 段落 |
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
| `x86_64`（Standard） | 900MB | **包含**（`EXTEND_DRIVER: true`） | `openwrt-x86-64-generic-squashfs-{combined,combined-efi,rootfs}.img.gz` |
| `x86_64Lite`（Lite） | 800MB | **不包含**（`EXTEND_DRIVER: false`） | 同上 |

`ext4`、`ISO`、`VMDK` 均已关闭（`configs/luci/*.config` 中 `# CONFIG_TARGET_ROOTFS_EXT4FS is not set`，`configs/x86_64.config` 中 `CONFIG_ISO_IMAGES=n`、`CONFIG_VMDK_IMAGES=n`）。只保留 squashfs 的理由：其 `/overlay` 支持 `sysupgrade` 保留配置与 `firstboot` 恢复出厂，出问题能回到干净状态；ext4 根写满后只能重刷，且两套镜像使发布体积翻倍。

根分区大小由 `CONFIG_TARGET_ROOTFS_PARTSIZE` 决定（Standard 900 / Lite 800）。若需要更大的可用空间，在 `configs/luci/*.config` 中调大该值后重新编译，而不是刷机后再扩容。

### Release 发布权限

发布步骤（`softprops/action-gh-release`）要写 Release，需要 `contents: write`。两个编译工作流都已显式声明：

```yaml
permissions:
  contents: write
```

此前缺这段，当仓库的 workflow 默认权限为只读时，编译全部通过、只在上传阶段以 `GitHub release failed with status: 403` 失败（重试后 `##[error]Too many retries`）。**这属于发布失败而非编译失败**：镜像当时已经生成，`Upload firmware to release` 之前的步骤全为 success，产物仍可在该次运行的 Artifacts 里取到。

token 写作 `${{ secrets.RELEASE_TOKEN || secrets.GITHUB_TOKEN }}`：仓库里配了 PAT（`RELEASE_TOKEN`）就用它，没配则回落到内置 `GITHUB_TOKEN`。若声明了 `permissions` 仍报 403，检查 Settings → Actions → General → Workflow permissions 是否为「Read and write permissions」，以及组织策略是否禁止 workflow 自行提权。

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
- **默认 root 密码为 `password`**哈希格式为 `$6$`（SHA-512），已在目标机 musl `crypt` 上实测可登录，不再是可秒破的 `$1$` MD5。**这是公开发布的默认值，刷机后第一件事就是改**：在 LuCI「系统 → 管理权」改，或配仓库 **Settings → Secrets → Actions → `ROOT_PASSWORD_HASH`**（`openssl passwd -6 '你的密码'` 生成），两个工作流会在执行 `configure.sh` 前替换该行，不改代码即可换密码。构建期会校验 `/etc/shadow` 的 root 字段与 `ROOT_PASSWORD_HASH` 一致且非空——否则 `sed` 未命中时固件会以**空密码**出厂。
- **`eth0` 假设**：多网口 x86 机器的首个网口不一定是 `eth0`。若刷机后无法连通，改 `LAN_DEV` 重新编译。
- **Lite 变体不含 USB 驱动**：`EXTEND_DRIVER` 为 `false`，`configs/Driver.config` 完全不会追加到 `.config`。靠 USB 网卡 / USB 存储联网或取数据的机器请刷 Standard；已刷 Lite 的机器若需补驱动，只能改开关重新编译，装 ipk 逐项补齐不现实（涉及 20 余个内核模块）。
- **v2rayA 与 OpenClash 的透明代理二选一**：两者都通过 nftables tproxy 接管流量，同时开启会互相覆盖规则。使用 v2rayA 时先在 OpenClash 停止运行，再在 v2rayA 面板（`:2017`）里开启透明代理。
- **代理与 DNS**：DNS 由 dnsmasq 与 OpenClash 接管，镜像内没有第三方 DNS 加速组件，不存在三方争抢 53 端口。
- **不要重新打开 firewall 的 flow offloading**：在 LuCI → 防火墙 → 常规设置 里勾选「软件流量分载」或「硬件流量分载」后，OpenClash 会出现「部分站点不走代理」——flow offload 让已建立连接绕过 netfilter 钩子，tproxy 规则不再命中。BBR 与它无关，可以保留。
- **`luci-light (no such package)` 属于符号求解被打断，不是插件问题**：这类报错出现在 `package/install`，此时编译已全部完成。先 `grep CONFIG_PACKAGE_luci-light .config` 确认取值；若为 `n`，说明 Kconfig 的递归依赖又导致依赖链丢失，配置里的显式 LuCI 运行链需要补齐，而不是去改插件源码。
- **`tools/*` 失败与 `.config` 无关**：`tools-y` 是写死的宿主工具链，改插件配置无法关闭。日志出现 `Download failed` + `Hash of the downloaded file does not match` 时，先看记录的两个 sha256——`e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` 是**空文件**的哈希，等于上游地址返回了空响应，与本地配置无关。
- **PVE 下务必关闭网卡防火墙**：VM 网卡勾选 Firewall 后，PVE 会用 nftables 过滤该 VM 的转发流量，表现为「管理页能打开、终端却上不了网」。
- **固件默认网卡是 VirtIO，PVE 建机时要先把默认的 E1000 改掉**：PVE 新建虚拟机默认 Intel E1000（模拟 82540EM），而本固件已移除 `kmod-e1000`，用 E1000 模型会认不到网口（只剩 `lo`）。请在 PVE 里把网卡模型改为 **VirtIO (paravirtualized)**，Multiqueue 设为 vCPU 数；改模型不用重编固件，VirtIO 与 E1000 在单网卡下都注册为 `eth0`。
- **内核下载**：OpenClash 首次启动需要联网拉取 mihomo 内核；旁路由必须先能经主路由出网。
- **无本地编译验证**：所有改动只能通过 Actions 构建验证，本地无 LEDE 源码树。

<br>

## 版权说明

本仓库为**独立项目**，遵循 MIT 授权许可，详情见 [LICENSE](https://github.com/lunseils/OpenWrts/blob/main/LICENSE)。构建期的源码来源只有 [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede) 一处，配置、插件清单、依赖清单与工作流均在本仓库内自持。

依赖与致谢：

- [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede) — 固件源码，构建时 `git clone`
- [vernesong/OpenClash](https://github.com/vernesong/OpenClash) — 插件源码，由 `package.sh` 拉取
- [jerrykuku/luci-theme-argon](https://github.com/jerrykuku/luci-theme-argon) — 主题，经 LEDE feeds 引入
- [stupidloud/cachewrtbuild](https://github.com/stupidloud/cachewrtbuild) — ccache 缓存
- [dev-drprasad/delete-older-releases](https://github.com/dev-drprasad/delete-older-releases) — Release 清理
- 工作流骨架早期参考 [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)

<!-- links -->
[issues-shield]: https://img.shields.io/github/issues/lunseils/OpenWrts?style=flat-square
[issues-url]: https://github.com/lunseils/OpenWrts/issues
[license-shield]: https://img.shields.io/github/license/lunseils/OpenWrts?style=flat-square
[license-url]: https://github.com/lunseils/OpenWrts/blob/main/LICENSE
