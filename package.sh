#!/bin/bash
git clone --depth 1 https://github.com/destan19/OpenAppFilter package/otherapp/OpenAppFilter
git clone --depth 1 https://github.com/zzsj0928/luci-app-pushbot package/otherapp/luci-app-pushbot

# Mentohust
git clone --depth 1 https://github.com/KyleRicardo/MentoHUST-OpenWrt-ipk.git package/otherapp/mentohust

# UnblockNeteaseMusic
git clone --depth 1 -b master  https://github.com/UnblockNeteaseMusic/luci-app-unblockneteasemusic.git package/unblockneteasemusic

# OpenClash
git clone --depth 1 https://github.com/vernesong/OpenClash.git package/luci-app-openclash

# =============================================================================
# FlClash（sing-box 内核 + Rust 后端 + 原生 LuCI 五视图）
#
# 两点与常规插件不同：
#   1. 上游仓库的 root/usr/bin 只有 .gitkeep，flclash-api 二进制由 CI 编译产生，
#      因此必须在本流程内交叉编译，否则包内无后端、装上只有界面。
#   2. 依赖 sing-box >= 1.15.0-alpha13，而 feed 内为 1.14.9（上游最新正式版），
#      需覆盖为 1.15.0-beta.1。
# =============================================================================
FLCLASH_SRC="$(pwd)/.flclash-src"
FLCLASH_PKG="$(pwd)/package/luci-app-flclash"

rm -rf "$FLCLASH_SRC"
git clone --depth 1 https://github.com/LianXia233/luci-app-flclash "$FLCLASH_SRC"

# 包定义位于仓库的 luci-app-flclash/ 子目录，需展开到 package/ 下一级才被 buildroot 扫描
rm -rf "$FLCLASH_PKG"
cp -a "$FLCLASH_SRC/luci-app-flclash" "$FLCLASH_PKG"
mkdir -p "$FLCLASH_PKG/root/usr/bin"

echo "==> 交叉编译 flclash-api（x86_64-unknown-linux-musl，静态链接）"
(
	cd "$FLCLASH_SRC/flclash-api" || exit 1
	# ring（rustls 依赖）需要 C 交叉工具链，musl-gcc 由 workflow 安装
	export CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER=musl-gcc
	export CC_x86_64_unknown_linux_musl=musl-gcc
	export AR_x86_64_unknown_linux_musl=ar
	cargo build --release --locked --target x86_64-unknown-linux-musl || exit 1
	install -m 0755 target/x86_64-unknown-linux-musl/release/flclash-api \
		"$FLCLASH_PKG/root/usr/bin/flclash-api"
)

# 复核产物：缺失即中止，避免编译出只有界面的半成品包
if [ ! -s "$FLCLASH_PKG/root/usr/bin/flclash-api" ]; then
	echo "!! flclash-api 编译失败或产物为空" >&2
	exit 1
fi
file "$FLCLASH_PKG/root/usr/bin/flclash-api" || true

# sing-box 覆盖到 1.15.0-beta.1
# 包版本写 1.15.0_beta1 以通过 opkg 版本比较（>= 1.15.0_alpha13），
# 内核自报版本保持 1.15.0-beta.1（合法 semver，插件按此校验）。
SINGBOX_MK='feeds/packages/net/sing-box/Makefile'
if [ -f "$SINGBOX_MK" ]; then
	echo "==> sing-box 覆盖为 1.15.0-beta.1"
	sed -i \
		-e 's|^PKG_VERSION:=.*|PKG_VERSION:=1.15.0_beta1|' \
		-e 's|^PKG_SOURCE:=.*|PKG_SOURCE:=sing-box-1.15.0-beta.1.tar.gz|' \
		-e 's|^PKG_SOURCE_URL:=.*|PKG_SOURCE_URL:=https://codeload.github.com/SagerNet/sing-box/tar.gz/v1.15.0-beta.1?|' \
		-e 's|^PKG_HASH:=.*|PKG_HASH:=skip|' \
		-e 's|^GO_PKG_LDFLAGS_X:=.*|GO_PKG_LDFLAGS_X:=$(GO_PKG)/constant.Version=1.15.0-beta.1|' \
		"$SINGBOX_MK"
	grep -E '^PKG_VERSION|^GO_PKG_LDFLAGS_X' "$SINGBOX_MK"
else
	echo "!! 未找到 $SINGBOX_MK，sing-box 版本未覆盖" >&2
fi
