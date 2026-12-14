#!/bin/bash
# =============================================================================
# 旁路由（Bypass Router）固件定制
# 由 GitHub Actions 在 LEDE 源码根目录（openwrt/）执行
#
# 设计要点：
#   1. 单臂旁路由：LAN 使用 br-lan 桥接（物理网卡为桥成员），静态地址并把网关
#      指向主路由，本机不承担 DHCP/DHCPv6/RA
#   2. br-lan 必须自行创建：LEDE 的 target/linux/x86/base-files/etc/board.d/02_network
#      只为少数品牌机型调用 ucidef_set_interfaces_*，通用机型走不到任何分支，
#      /etc/board.json 中没有 network 段，config_generate 不会生成 br-lan。
#   3. 现行 LEDE 的 config_generate 已改为由 /etc/board.json 驱动（内部仅使用
#      uci batch，不再存在 `set network.lan.xxx` 字面行），向其末尾追加
#      `echo "set ..."` 只会被 shell 当作内建 set 命令执行，不会写入 UCI。
#      因此实际配置改由 uci-defaults 脚本在首次启动时写入，与源码实现解耦。
#   4. 全部幂等：可重复执行，不产生重复 feeds 条目或重复桥段。
# =============================================================================

# ------------------------------- 可调参数 -------------------------------
LAN_DEV='br-lan'                    # LAN 接口使用的设备名：br- 前缀表示桥接
LAN_PORTS='eth0'                    # 桥成员（仅当 LAN_DEV 为 br-* 时生效）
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

echo "==> 旁路由配置：${LAN_IP}/${LAN_NETMASK} 网关 ${LAN_GATEWAY} 设备 ${LAN_DEV}（桥成员 ${LAN_PORTS}）"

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

# --- LAN：改为静态地址，使用 br-lan 桥接（物理网卡作为桥成员）---
# 为什么必须自行建桥：
#   LEDE 的 x86 板级脚本 target/linux/x86/base-files/etc/board.d/02_network
#   只为少数品牌机型调用 ucidef_set_interfaces_*，通用机型走不到任何分支，
#   因此 /etc/board.json 里没有 network 段，config_generate 不会生成 br-lan。
#   不显式建桥的话，network.lan 指向一个不存在的设备，接口无法 up。
#
# 逐条删除，避免 uci batch 因某条不存在而中断后续设置
uci -q delete network.lan.ifname
uci -q delete network.lan.type
uci -q delete network.lan.ip6assign
uci -q delete network.lan.ip6ifaceid
uci -q delete network.lan6

LAN_DEVICE='@LAN_DEV@'
LAN_PORTS='@LAN_PORTS@'
# 桥成员为空会导致 LAN 不可用，回落到 eth0
[ -z "$LAN_PORTS" ] && LAN_PORTS='eth0'

case "$LAN_DEVICE" in
br-*)
	# 先移除同名设备段再重建，保证端口列表准确且不重复
	_i=0
	while [ "$_i" -lt 64 ]; do
		[ -z "$(uci -q get "network.@device[${_i}]")" ] && break
		if [ "$(uci -q get "network.@device[${_i}].name")" = "$LAN_DEVICE" ]; then
			uci -q delete "network.@device[${_i}]"
			continue
		fi
		_i=$((_i + 1))
	done

	{
		printf '%s\n' \
			"add network device" \
			"set network.@device[-1].name='$LAN_DEVICE'" \
			"set network.@device[-1].type='bridge'"
		for _p in $LAN_PORTS; do
			printf "add_list network.@device[-1].ports='%s'\n" "$_p"
		done
	} | uci -q batch
	;;
esac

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
	-e "s|@LAN_PORTS@|${LAN_PORTS}|g" \
	-e "s|@LAN_IP@|${LAN_IP}|g" \
	-e "s|@LAN_NETMASK@|${LAN_NETMASK}|g" \
	-e "s|@LAN_GATEWAY@|${LAN_GATEWAY}|g" \
	-e "s|@LAN_DNS@|${LAN_DNS}|g" \
	"$UCI_DEFAULTS"
chmod 755 "$UCI_DEFAULTS"

# 4. 软件源：剔除旁路由用不到的 feed
#    按 feed 名匹配，而非整行匹配：LEDE 自带源存在同名条目但 URL 可能不同
#    （如 helloworld 自带 .git 后缀），整行比较会漏判。
#    helloworld 属 LEDE 默认启用，只能注释掉；passwall 两个源本脚本已不再追加，
#    一并 drop 以防上游默认值变更后又带回来。
drop_feed() {
	_feed_name="$1"
	_feed_re="^[[:space:]]*src-(git-full|git|branch|link)[[:space:]]+${_feed_name}([[:space:]]|\$)"
	if grep -qE "$_feed_re" feeds.conf.default 2>/dev/null; then
		# 用 awk 注释而非 sed：正则内含 | 交替符，与 sed 的 s||| 分隔符冲突
		awk -v re="$_feed_re" '$0 ~ re { print "#" $0; next } { print }' \
			feeds.conf.default > feeds.conf.default.new &&
			mv feeds.conf.default.new feeds.conf.default
		echo "    feeds: 移除 ${_feed_name}"
	else
		echo "    feeds: ${_feed_name} 不存在，跳过"
	fi
}

# helloworld：SSR Plus 等插件专属源，相关插件均已关闭
drop_feed helloworld
# PassWall 生态：PassWall2 已移除，其包与源码均无需拉取
drop_feed passwall_packages
drop_feed passwall2
# iStore：应用商店已移除

echo "==> 旁路由配置完成"
