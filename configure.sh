#!/bin/bash
# =============================================================================
# 旁路由（Bypass Router）固件定制
# 由 GitHub Actions 在 LEDE 源码根目录（openwrt/）执行
#
# 设计要点：
#   1. 单臂旁路由：LAN 静态地址指向主路由作为网关，本机不承担 DHCP/DHCPv6/RA
#   2. 现行 LEDE 的 config_generate 已改为由 /etc/board.json 驱动（内部仅使用
#      uci batch，不再存在 `set network.lan.xxx` 字面行），向其末尾追加
#      `echo "set ..."` 只会被 shell 当作内建 set 命令执行，不会写入 UCI。
#      因此实际配置改由 uci-defaults 脚本在首次启动时写入，与源码实现解耦。
#   3. 全部幂等：可重复执行，不产生重复 feeds 条目。
# =============================================================================

# ------------------------------- 可调参数 -------------------------------
LAN_DEV='eth0'                      # 连接主路由的物理网卡
LAN_IP='192.168.5.111'              # 旁路由自身地址
LAN_NETMASK='255.255.255.0'
LAN_GATEWAY='192.168.5.1'           # 主路由（上游网关）
LAN_DNS='192.168.5.1'               # 交主路由解析，避免 DNS 泄漏与污染
ROOT_PASSWORD_HASH='$1$WgVsVujy$JeMWApgBJ.HfKcAjfJlJz1'
                                    # 可用 openssl passwd -1 生成替换
CONFIG_GENERATE='package/base-files/files/bin/config_generate'
SHADOW_FILE='package/base-files/files/etc/shadow'
UCI_DEFAULTS='package/base-files/files/etc/uci-defaults/99-bypass-router'
# -----------------------------------------------------------------------

echo "==> 旁路由配置：${LAN_IP}/${LAN_NETMASK} 网关 ${LAN_GATEWAY} 网卡 ${LAN_DEV}"

# 1. config_generate 内置缺省地址
#    仅当 board.json 未提供 ipaddr 时生效；作为兜底，与 uci-defaults 双保险
if [ -f "$CONFIG_GENERATE" ]; then
	sed -i "s|192\.168\.1\.1|${LAN_IP}|g" "$CONFIG_GENERATE"
fi

# 2. root 密码
#    匹配整行密码字段替换，不再依赖原 shadow 中密码为空这一前提
if [ -f "$SHADOW_FILE" ]; then
	sed -i "s|^root:[^:]*:|root:${ROOT_PASSWORD_HASH}:|" "$SHADOW_FILE"
fi

# 3. 首次启动初始化（旁路由核心配置，真正生效的位置）
mkdir -p "$(dirname "$UCI_DEFAULTS")"
cat > "$UCI_DEFAULTS" <<'BYPASS_EOF'
#!/bin/sh
# 单臂旁路由初始化：首次启动执行一次，执行成功后由系统自动移除

[ -f /etc/config/network ] || exit 0

# --- LAN：改为静态地址并直接绑定物理网卡，取消 br-lan 桥接 ---
# 逐条删除，避免 uci batch 因某条不存在而中断后续设置
uci -q delete network.lan.ifname
uci -q delete network.lan.type
uci -q delete network.lan.ip6assign
uci -q delete network.lan.ip6ifaceid
uci -q delete network.lan6

uci -q batch <<-UCI_EOF
	set network.lan.proto='static'
	set network.lan.device='@LAN_DEV@'
	set network.lan.ipaddr='@LAN_IP@'
	set network.lan.netmask='@LAN_NETMASK@'
	set network.lan.gateway='@LAN_GATEWAY@'
	set network.lan.dns='@LAN_DNS@'
	set network.lan.delegate='0'
UCI_EOF

# --- LAN：本机不提供任何 DHCP 服务，地址分配完全由主路由负责 ---
#   IPv4 : ignore=1        → dnsmasq 不在该接口监听 DHCP
#   IPv6 : ra/dhcpv6/ndp   → 不发 RA、不响应 DHCPv6、不做 NDP 代理
uci -q delete dhcp.lan.dhcpv6
uci -q delete dhcp.lan.ra

uci -q batch <<-UCI_EOF
	set dhcp.lan.ignore='1'
	set dhcp.lan.ra='disabled'
	set dhcp.lan.dhcpv6='disabled'
	set dhcp.lan.ndp='disabled'
UCI_EOF

# odhcpd 不接管 DHCPv4（固件默认 0，此处显式固定，避免上游默认变更后旁路由抢答）
[ -n "$(uci -q get dhcp.odhcpd)" ] && uci -q set dhcp.odhcpd.maindhcp='0'

# --- 时区与本地化时间（影响日志、证书校验）---
uci -q batch <<-UCI_EOF
	set system.@system[0].timezone='CST-8'
	set system.@system[0].zonename='Asia/Shanghai'
UCI_EOF

uci commit network
uci commit dhcp
uci commit system

exit 0
BYPASS_EOF

sed -i \
	-e "s|@LAN_DEV@|${LAN_DEV}|g" \
	-e "s|@LAN_IP@|${LAN_IP}|g" \
	-e "s|@LAN_NETMASK@|${LAN_NETMASK}|g" \
	-e "s|@LAN_GATEWAY@|${LAN_GATEWAY}|g" \
	-e "s|@LAN_DNS@|${LAN_DNS}|g" \
	"$UCI_DEFAULTS"
chmod 755 "$UCI_DEFAULTS"

# 4. 软件源（幂等追加）
#    按 feed 名判重，而非整行匹配：LEDE 自带源可能已存在同名条目但 URL 不同
#    （如 helloworld 自带 .git 后缀），整行比较会漏判并在 update 时报
#    "Duplicate feed name 'xxx'" 而中断编译。
add_feed() {
	_feed_name="$1"
	_feed_line="$2"
	if grep -qE "^[[:space:]]*src-(git-full|git|branch|link)[[:space:]]+${_feed_name}([[:space:]]|$)" feeds.conf.default 2>/dev/null; then
		echo "    feeds: ${_feed_name} 已存在，保留原有条目"
	else
		printf '%s\n' "$_feed_line" >> feeds.conf.default
		echo "    feeds: 追加 ${_feed_name}"
	fi
}

add_feed helloworld 'src-git helloworld https://github.com/fw876/helloworld'
add_feed passwall_packages 'src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git;main'
add_feed passwall2 'src-git passwall2 https://github.com/Openwrt-Passwall/openwrt-passwall2.git;main'
add_feed istore 'src-git istore https://github.com/linkease/istore;main'

echo "==> 旁路由配置完成"
