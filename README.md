# Action Openwrt 云自动编译
⏰ **每周自动拉取最新源码自动编译**

[![Contributors][contributors-shield]][contributors-url]
[![Forks][forks-shield]][forks-url]
[![Stargazers][stars-shield]][stars-url]
[![Issues][issues-shield]][issues-url]
[![MIT License][license-shield]][license-url]

<br />

<p align="center">
  <a href="https://github.com/bigbugcc/OpenWrts">
    <img src="./assets/images/action1.jpg" alt="Logo" width="500" />
  </a>
  <h3 align="center">Openwrt/LEDE 云编译(带应用商店)</h3>
  <p align="center">
    👉 每周定时自动拉取Openwrt最新源码编译，自动发布到 [<a herf="https://github.com/bigbugcc/OpenWrts/releases"> Releases </a>]👈
    <br />
    <a href="https://github.com/bigbugcc/OpenWrts"><strong>探索本项目的文档 »</strong></a>
    <br />
    <br />
    <a href="https://github.com/bigbugcc/OpenWrts/releases">下载地址</a>
    ·
    <a href="https://github.com/bigbugcc/OpenWrts/actions">Action</a>
    ·
    <a href="https://github.com/bigbugcc/OpenWrts/issues">提出新特性</a>
  </p>

</p>

## 目录

- [Action Openwrt 云自动编译](#action-openwrt-云自动编译)
  - [目录](#目录)
  - [支持的设备](#支持的设备)
    - [🎯固件默认设置](#固件默认设置)
  - [固件特性](#固件特性)
  - [自带插件](#自带插件)
  - [文件目录说明](#文件目录说明)
  - [定制固件](#定制固件)
    - [注意事项](#注意事项)
  - [固件预览](#固件预览)
  - [版权说明](#版权说明)
  - [项目支持](#项目支持)
  - [Stargazers over time](#stargazers-over-time)

<br>


## 支持的设备
|           支持的设备        |         固类别         |        Action         |            状态          |              下载页          |
| :------------------------: | :---------------------: | :-------------------: | :-------------------: | :--------------------------: |
|             x86_64                    |  [LEDE](https://github.com/coolsnowwolf/lede) |[🍕](https://github.com/bigbugcc/OpenWrts/actions/workflows/x86_64.yml) | ![x86_64](https://github.com/bigbugcc/openwrts/actions/workflows/x86_64.yml/badge.svg) |  [✔](https://github.com/bigbugcc/OpenWrts/releases) |
| x86_64Lite | [LEDE](https://github.com/coolsnowwolf/lede) |[🍕](https://github.com/bigbugcc/OpenWrts/actions/workflows/x86_64Lite.yml) | ![x86_64Lite](https://github.com/bigbugcc/openwrts/actions/workflows/x86_64Lite.yml/badge.svg) | [✔](https://github.com/bigbugcc/OpenWrts/releases) |

> 本仓库已裁剪为仅编译 x86_64 平台，树莓派与 Rockchip 机型的工作流及配置文件已移除。

<br>

### 🎯固件默认设置（单臂旁路由）

- 管理地址: `192.168.5.111`（网卡 `eth0`）
- 上游网关: `192.168.5.1`，DNS 同网关
- 默认用户名: `root`
- 默认密码  : `password`（哈希在 `configure.sh` 的 `ROOT_PASSWORD_HASH` 中替换）
- DHCP 服务: 已关闭（`dhcp.lan.ignore=1`），地址由主路由分配
- IPv6: 不分配前缀、不发 RA（`delegate=0`、`ra/dhcpv6/ndp=disabled`）

> 刷机后需将终端网关指向 `192.168.5.111` 才能经旁路由出网；旁路由本身通过 `192.168.5.1` 出网。

<br>

## 固件特性
⏰ 固件编译改为`周更`(稳定为主，减少资源浪费)

✨ iStore应用商店 [AppStore](./assets/images/appstore.png)

✨ 自带常用的插件

✨ 集成全量 USB 与文件系统驱动

✨ ~~集成Python3.x(带pip)环境~~

✨ 集成Docker-CE

✨ ~~集成Node.js(14.xLTS 带npm、yarn)~~

✨ 全新的 [Them](https://github.com/jerrykuku/luci-theme-argon)

✨ x86_64 vmdk固件集成vm-tools

✨ x86_64 iso格式镜像

✨ x86_64 Lite版本(必要插件&应用商店)

<br>

## 自带插件

固件已按旁路由用途收敛，只保留转发、代理与局域网激活相关能力。

| 类别 | 插件 |
|---|---|
| 透明代理 | `luci-app-openclash`（mihomo 内核）、`luci-app-flclash`（sing-box 内核） |
| KMS 激活 | `luci-app-vlmcsd`、`kmsd`、`luci-app-kms`、中文语言包 |
| 转发加速 | `luci-app-turboacc`（流量分载 / BBR / FullCone，DNS 加速子项已关闭） |
| 运维 | `luci-app-ttyd`、`luci-app-autoreboot`、`luci-app-poweroff`、`luci-app-firewall` |
| 协议 | `luci-proto-wireguard`（仅 protocol，不含 LuCI 应用） |

> OpenClash 与 FlClash 默认端口重叠（7892 mixed / 7893 redir），同一时间只能启用其一。

已移除与旁路由无关的插件：PassWall2、SSR Plus、AdGuard Home、SmartDNS、MentoHUST、
UnblockNeteaseMusic、应用过滤（OAF / AppFilter）、Docker / Dockerman、Samba / NFS / CIFS /
vsftpd、qBittorrent、USB 打印、DDNS、UPnP、WOL、多拨（mwan3 / syncdial）、QoS、Netdata、
nlbwmon、onliner、pushbot、serverchan、frpc / nps / n2n、OpenVPN / IPSec / SoftEther /
ZeroTier、插件商店（iStore）、rclone、filebrowser 等。

<br>

## FlClash 说明

FlClash 由 [LianXia233/luci-app-flclash](https://github.com/LianXia233/luci-app-flclash) 提供，本仓库在编译期做了两项有区别于常规插件的处理：

**1. 后端二进制在 CI 内编译。** 上游仓库的 `root/usr/bin/` 只有 `.gitkeep`，`flclash-api`（Rust/Tokio）由 CI 交叉编译产生。`package.sh` 会用 `rustup` + `musl-gcc` 编译出 `x86_64-unknown-linux-musl` 静态二进制，置入包内；产物缺失时构建直接失败，避免产出只有界面没有后端的包。工作流为此增加了 `musl-tools` 依赖与 Rust 工具链安装步骤。

**2. sing-box 升级为 1.15.0-beta.1。** 插件要求内核 `>= 1.15.0-alpha13`，而 LEDE feed 内为 1.14.9（上游最新正式版），故 `package.sh` 覆盖 feed 的 `net/sing-box/Makefile`：包版本记为 `1.15.0_beta1`（满足 opkg 版本比较），内核自报版本保持合法的 `1.15.0-beta.1`。

使用步骤：LuCI → **服务 → FlClash** → 启动内核 → 导入订阅 → 选择接管模式（redirect / tproxy / tun）→ 保存并应用。WebUI 位于 `http://<IP>:9098/flclash/`。

需要注意：

| 项 | 说明 |
|---|---|
| 端口冲突 | FlClash 占用 `7892` mixed / `7893` redir / `7894` tproxy / `1053`、`1055` DNS / `9098` 后端，与 OpenClash 的 `7892`、`7893` 重叠。**两者不能同时启用**，Lite 配置已关闭 OpenClash，Standard 配置两者都装但需手动二选一 |
| 内核属性 | `1.15.0` 尚处 beta，非稳定版；若出现问题可回退至 1.14.9，但 FlClash 将拒绝启动核心 |
| PassWall2 | Standard 配置同时启用了 PassWall2，若其 `sing-box` 后端在 1.15 下行为异常，可在 `configs/luci/Standard.config` 中关闭 PassWall2 |
| 固件体积 | `flclash-api` 约 3.6 MB，`sing-box` 静态二进制约 25 MB，Lite 版镜像会明显增大 |

<br>

## 文件目录说明
eg:

```
filetree
├── .github/workflows
│  ├── ActionTrigger.yml (定时触发编译)
│  ├── x86_64.yml
│  ├── x86_64Lite.yml
├── /configs/ (配置文件目录)   
│  ├── /luci/ (app插件配置)   
│  |  ├── Lite.config (简洁配置)   
│  |  ├── Standard.config (标准配置 大量插件)
│  ├── Driver.config (USB/文件系统等驱动)
│  ├── x86_64.config
├── configure.sh (固件参数修改)
├── package.sh (luci-app)

Tips:
x86_64.config - 该类型配置文件主要为机型配置文件
Standard.conf / Lite.conf - 主要用于配置固件插件应用 
```
<br>

## 定制固件
1. Fork 此项目
2. 按需修改 ```configure.sh``` 和 ```package.sh``` 文件
3. 上传你自己的 ```xx.config``` 配置文件到configs目录
4. 添加或修改自己的``````xx.yml``````文件
5. 最后根据个人喜好修改 ```update-checker.yml``` 需自行添加 ```Actions secrets``` (触发自动编译)

### 注意事项：
📌 修改默认系统参数 👉 ```configure.sh```   
📌 添加其它Luci插件 👉 ```package.sh```   
📌 插件 / 应用配置文件 👉 ```configs/Standard.config```   
<br>

## 固件预览
**主界面(主题一)：**
![主界面](./assets/images/openwrt.png)

**应用商店/插件**
![应用商店/插件](./assets/images/appstore.png)

**服务/插件：**
![服务/插件](./assets/images/service.png)

**网络：**
![网络](./assets/images/network.png)

**经典主题二：**
![登录页](./assets/images/infinityfreedom-theme.png)

**主界面：**
![主界面](./assets/images/infinityfreedom-theme-main.png)


## 版权说明

该项目签署了MIT 授权许可，详情请参阅 [LICENSE](https://github.com/bigbugcc/OpenWrts/blob/main/LICENSE)


## 项目支持
- [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)
- [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede)
- [luci-theme-argon](https://github.com/jerrykuku/luci-theme-argon)
- [istore](https://github.com/linkease/istore)

## Stargazers over time
[![Stargazers over time](https://starchart.cc/bigbugcc/OpenWrts.svg)](https://starchart.cc/bigbugcc/OpenWrts)

<!-- links -->
[your-project-path]:https://github.com/bigbugcc/OpenWrts/
[contributors-shield]: https://img.shields.io/github/contributors/bigbugcc/OpenWrts?style=flat-square
[contributors-url]: https://github.com/bigbugcc/OpenWrts/graphs/contributors
[forks-shield]: https://img.shields.io/github/forks/bigbugcc/OpenWrts?style=flat-square
[forks-url]: https://github.com/bigbugcc/OpenWrts/network/members
[stars-shield]: https://img.shields.io/github/stars/bigbugcc/OpenWrts?style=flat-square
[stars-url]: https://github.com/bigbugcc/OpenWrts/stargazers
[issues-shield]: https://img.shields.io/github/issues/bigbugcc/OpenWrts?style=flat-square
[issues-url]: https://img.shields.io/github/issues/bigbugcc/OpenWrts
[license-shield]: https://img.shields.io/github/license/bigbugcc/OpenWrts?style=flat-square
[license-url]: https://github.com/bigbugcc/OpenWrts/blob/master/LICENSE