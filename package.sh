#!/bin/bash
# =============================================================================
# 仅拉取旁路由实际使用的插件源码：OpenClash（mihomo 内核）。
#
# 已移除：
#   - FlClash（sing-box 内核 + Rust 后端）——需 CI 交叉编译 flclash-api 并把
#     sing-box 提到 1.15 beta，风险与体积不划算，改由 OpenClash 单独承担代理
#   - OpenAppFilter（应用过滤）、luci-app-pushbot（推送）、MentoHUST（校园网认证）、
#     UnblockNeteaseMusic（音乐解锁）——对应插件已在 configs/luci/*.config 中关闭
# =============================================================================

git clone --depth 1 https://github.com/vernesong/OpenClash.git package/luci-app-openclash
