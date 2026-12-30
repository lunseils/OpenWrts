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
LAN_DEV='eth0'                      # 连接主路由的网卡（默认 VirtIO 单网卡下为 eth0）
LAN_IP='192.168.5.111'              # 旁路由自身地址
LAN_NETMASK='255.255.255.0'
LAN_GATEWAY='192.168.5.1'           # 主路由（上游网关）
LAN_DNS='192.168.5.1'               # 交主路由解析，避免 DNS 泄漏与污染
ROOT_PASSWORD_HASH='$6$wbBypass2026$2mQWh7wDU79.XhsEekDCMNkBYIchzwE4ty7US5CoQF8UGNSAjEpTPjMase8W2c0RNzL3GYCftVRckH0PONJcv0'
                                    # 明文：password（便于分发的国际惯例默认值，刷机后应立即修改）
                                    # 换密码：openssl passwd -6 '新密码'，替换上面整行
                                    # 或配仓库 Secret ROOT_PASSWORD_HASH 覆盖，无需改代码
                                    # $6$ = SHA-512，已在目标机 musl crypt 上实测可登录
CONFIG_GENERATE='package/base-files/files/bin/config_generate'
SHADOW_FILE='package/base-files/files/etc/shadow'
UCI_DEFAULTS='package/base-files/files/etc/uci-defaults/99-bypass-router'
SYSCTL_FILE='package/base-files/files/etc/sysctl.d/99-bypass-router.conf'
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
#   IPv4 需两个字段同时写，缺一不可：
#     ignore='1'         → dnsmasq 加 --no-dhcp-interface，不监听该接口的 67 端口
#     dhcpv4='disabled'  → 24.10 起新增的显式模式（server/relay/disabled），决定是否
#                          生成 --dhcp-range。缺此字段时 LuCI 的「DHCPv4 模式」仍显示
#                          「服务器」，虽然 ignore 已让 dnsmasq 不应答，界面与实际不符，
#                          且用户一旦在 LuCI 保存一次就可能把 ignore 顶掉，DHCP 复活。
#   IPv6 : ra/dhcpv6/ndp   → 不发 RA、不响应 DHCPv6、不做 NDP 代理
# 地址池字段一并删除：既然不分发地址，start/limit/leasetime 只会让界面看起来仍像服务器。
uci -q delete dhcp.lan.dhcpv6
uci -q delete dhcp.lan.ra
uci -q delete dhcp.lan.start
uci -q delete dhcp.lan.limit
uci -q delete dhcp.lan.leasetime

uci -q batch <<-UCI_EOF
	set dhcp.lan.ignore='1'
	set dhcp.lan.dhcpv4='disabled'
	set dhcp.lan.ra='disabled'
	set dhcp.lan.dhcpv6='disabled'
	set dhcp.lan.ndp='disabled'
UCI_EOF

# odhcpd 不接管 DHCPv4（固件默认 0，此处显式固定，避免上游默认变更后旁路由抢答）
[ -n "$(uci -q get dhcp.odhcpd)" ] && uci -q set dhcp.odhcpd.maindhcp='0'

# --- 守卫开关：guard.ipv6=1 时守卫不再强制关闭 RA/DHCPv6/NDP ---
# 放 /etc/config 下，sysupgrade 保留配置时开关与用户改过的 IPv6 设置一起存活。
[ -f /etc/config/bypass ] || touch /etc/config/bypass
[ -n "$(uci -q get bypass.guard)" ] || uci -q set bypass.guard='guard'
[ -n "$(uci -q get bypass.guard.ipv6)" ] || uci -q set bypass.guard.ipv6='0'

# --- 时区与本地化时间（影响日志、证书校验）---
uci -q batch <<-UCI_EOF
	set system.@system[0].timezone='CST-8'
	set system.@system[0].zonename='Asia/Shanghai'
UCI_EOF

# --- 转发路径：关闭 fw4 的 flow offloading，与 tproxy 共存 ---
# flow offload 一旦生效，已建立连接就不再经过 netfilter 钩子，OpenClash 的 nft tproxy
# 规则对这部分连接失效，典型表现是"部分站点时走代理时不走"。
# fw4 默认即为关闭，此处显式固定，避免上游默认值变更后静默打开。
if [ -n "$(uci -q get firewall.@defaults[0])" ]; then
	uci -q batch <<-UCI_EOF
	set firewall.@defaults[0].flow_offloading='0'
	set firewall.@defaults[0].flow_offloading_hw='0'
	UCI_EOF
	uci commit firewall
fi

# --- 队列与拥塞控制：运行期再确认一次 ---
# /etc/sysctl.d/99-bypass-router.conf 由 /etc/init.d/sysctl（START=11）加载，早于任何
# TCP 连接。而 kmod 的 AUTOLOAD 只在首次使用该特性时才拉起模块，此时尚未加载，
# 写 tcp_congestion_control=bbr 会被内核以 ENOENT 拒绝（sysctl -e 静默跳过），
# 实测结果就是 default_qdisc=fq 生效而拥塞控制仍停在 cubic。
# 因此模块必须常驻：源码树内写 /etc/modules.d/99-tcp-bbr，由 boot 阶段加载。
# 此处再 modprobe 一次并回写，作为时序变更后的兜底。
modprobe tcp_bbr 2>/dev/null
modprobe sch_fq 2>/dev/null
sysctl -w net.core.default_qdisc=fq >/dev/null 2>&1
sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null 2>&1

# --- 接口级 redirect / rp_filter 兜底 ---
# send_redirects、accept_redirects 的 all 只是"新建接口的默认值"，
# 对已存在的网卡不追溯生效。单臂形态下 eth0 一旦发 redirect，终端就会改走主路由，
# 流量整段绕过本机与代理，故必须对接口本身再写一次。
for _k in send_redirects accept_redirects rp_filter; do
	sysctl -w "net.ipv4.conf.@LAN_DEV@.${_k}=0" >/dev/null 2>&1
done

# --- 界面默认中文 ---
if [ -n "$(uci -q get luci.main)" ]; then
	uci -q set luci.main.lang='zh_cn'
	uci commit luci
fi

# --- NTP：国内源，避免首次校时超时导致订阅与证书校验失败 ---
if [ -n "$(uci -q get system.ntp)" ]; then
	uci -q delete system.ntp.server
	uci -q add_list system.ntp.server='ntp.aliyun.com'
	uci -q add_list system.ntp.server='cn.pool.ntp.org'
	uci -q add_list system.ntp.server='time.cloudflare.com'
	uci -q set system.ntp.enable_server='0'
fi

# --- v2rayA：默认启用服务，启动 Web 管理面板（2017 端口）---
# 仅拉起 v2rayA 服务本身，未在面板中开启透明代理前不会写入 nftables 规则，
# 可与 OpenClash 并存；两者同时开启透明代理会互相覆盖规则，使用时只留一个。
if [ -f /etc/config/v2raya ]; then
	uci -q set v2raya.config.enabled='1'
	uci -q commit v2raya
fi

uci commit network
uci commit dhcp
uci commit system
uci commit bypass

# --- 固化守卫：注册开机启动链接 ---
# 首启脚本只跑一次，而 sysupgrade 保留配置、或在 LuCI 里误改，都会让 DHCP/RA/offload
# 重新打开。守卫每次启动把这几项纠回，避免"刷好能用、用一阵又坏"。
if [ -x /etc/init.d/bypass-guard ]; then
	/etc/init.d/bypass-guard enable
fi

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

# 3b. 固化守卫：每次启动纠正会被"静默改回默认"的旁路由关键项
#     背景：首启脚本只跑一次。sysupgrade 保留 /etc/config、或用户在某次 LuCI 保存后，
#     DHCPv4（24.10 里是独立的 dhcpv4 字段，默认 server）会重新打开，表现为
#     「刷好当时正常，用一阵子 DHCP 又开始发地址」。守卫在每次启动把它纠回。
GUARD_FILE='package/base-files/files/etc/init.d/bypass-guard'
mkdir -p "$(dirname "$GUARD_FILE")"
cat > "$GUARD_FILE" <<'GUARD_EOF'
#!/bin/sh /etc/rc.common
# 旁路由固化守卫（由 configure.sh 生成，勿手改）
# START=18：晚于 sysctl(11)，早于 dnsmasq(19) 与 network(20)。
# 在 dnsmasq 启动前把配置纠正好，dnsmasq 读到的就是纠正后的值，不需要 reload。

START=18

start() {
	local changed=0 opt dev allow6=0

	# --- IPv6 分发的逃生开关 ---
	# 本固件当前定位是纯 IPv4 旁路由（不发 RA）。将来要启用 IPv6 时，把
	# /etc/config/bypass 的 guard.ipv6 设为 1，守卫就只保留 DHCPv4 与 offload 的纠正，
	# 不再改写 ra / dhcpv6 / ndp，用户在 LuCI 或命令行改的 IPv6 配置能持久保留。
	# 放在 /etc/config 下而非标记文件，是为了跟随 sysupgrade 的配置保留白名单。
	[ "$(uci -q get bypass.guard.ipv6)" = "1" ] && allow6=1

	# --- DHCP：IPv4 一律不由本机提供 ---
	# ignore 与 dhcpv4 必须同时为关闭态：
	#   ignore='1'         → dnsmasq 对该接口加 --no-dhcp-interface
	#   dhcpv4='disabled'  → 24.10 的显式模式字段，决定 --dhcp-range 是否生成、LuCI 显示什么
	# 只写 ignore 时，实际不应答但界面显示「服务器」，用户再保存一次就可能把 ignore 顶掉。
	[ "$(uci -q get dhcp.lan.ignore)" = "1" ] || { uci -q set dhcp.lan.ignore='1'; changed=1; }
	[ "$(uci -q get dhcp.lan.dhcpv4)" = "disabled" ] || { uci -q set dhcp.lan.dhcpv4='disabled'; changed=1; }
	if [ "$allow6" = "0" ]; then
		[ "$(uci -q get dhcp.lan.ra)" = "disabled" ] || { uci -q set dhcp.lan.ra='disabled'; changed=1; }
		[ "$(uci -q get dhcp.lan.dhcpv6)" = "disabled" ] || { uci -q set dhcp.lan.dhcpv6='disabled'; changed=1; }
		[ "$(uci -q get dhcp.lan.ndp)" = "disabled" ] || { uci -q set dhcp.lan.ndp='disabled'; changed=1; }
	fi
	if [ -n "$(uci -q get dhcp.odhcpd)" ] && [ "$(uci -q get dhcp.odhcpd.maindhcp)" != "0" ]; then
		uci -q set dhcp.odhcpd.maindhcp='0'
		changed=1
	fi

	# --- flow offloading：开启后已建立连接绕过 netfilter，tproxy 规则失效 ---
	for opt in flow_offloading flow_offloading_hw; do
		[ "$(uci -q get "firewall.@defaults[0].$opt")" = "0" ] || {
			uci -q set "firewall.@defaults[0].$opt=0"
			changed=1
		}
	done

	if [ "$changed" = "1" ]; then
		uci -q commit dhcp
		uci -q commit firewall
		logger -t bypass-guard "已纠正旁路由配置（DHCP/RA/offload）"
	fi

	# --- 拥塞控制 ---
	# sysctl 服务是 START=11，早于本脚本，那一轮写 bbr 时模块可能尚不存在
	# （kmod 的 AUTOLOAD 只在首次使用该特性时触发），内核以 ENOENT 拒绝且静默跳过。
	# 这里模块已由 /etc/modules.d/ 在 boot 早期加载，重写一次确保落到 bbr。
	modprobe tcp_bbr 2>/dev/null
	modprobe sch_fq 2>/dev/null
	sysctl -q -w net.core.default_qdisc=fq 2>/dev/null
	sysctl -q -w net.ipv4.tcp_congestion_control=bbr 2>/dev/null

	# --- 单臂形态的接口级参数 ---
	# all/default 只决定新建接口的默认值，对已存在的网卡不追溯；send_redirects、
	# accept_redirects 实际只看接口级，rp_filter 取 max(all, 接口)。
	sysctl -q -w net.ipv4.conf.default.send_redirects=0 2>/dev/null
	sysctl -q -w net.ipv4.conf.default.accept_redirects=0 2>/dev/null
	sysctl -q -w net.ipv4.conf.default.rp_filter=0 2>/dev/null
	for dev in /sys/class/net/*; do
		dev="${dev##*/}"
		[ "$dev" = "lo" ] && continue
		sysctl -q -w "net.ipv4.conf.${dev}.send_redirects=0" 2>/dev/null
		sysctl -q -w "net.ipv4.conf.${dev}.accept_redirects=0" 2>/dev/null
		sysctl -q -w "net.ipv4.conf.${dev}.rp_filter=0" 2>/dev/null
	done

	return 0
}
GUARD_EOF
chmod 755 "$GUARD_FILE"

# 4. 内核参数预置
#    /etc/init.d/sysctl 为 START=11，早于 network（START=20）执行，按文件名顺序加载
#    /etc/sysctl.d/*.conf。99- 前缀保证在 10-default.conf 之后生效。此时 eth0 尚未创建，
#    因此只写 all / default：default 是新建接口的模板，eth0 创建时自动继承。
mkdir -p "$(dirname "$SYSCTL_FILE")"
cat > "$SYSCTL_FILE" <<'SYSCTL_EOF'
# 单臂旁路由预置内核参数（由 configure.sh 生成，勿手改）
# 99- 前缀用于在 10-default.conf 之后加载，以下值覆盖 LEDE 默认。

# 1) 不向终端发 ICMP 重定向
#    单臂形态进出同为 eth0，内核会判定"终端可直连主路由"而发 redirect，
#    终端据此改走主路由，流量整段绕过旁路由与代理。必须关闭。
#    all 只作用于新建接口的默认值，已存在的 eth0 需单独写接口级（@LAN_DEV@）。
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.@LAN_DEV@.send_redirects = 0

# 2) 不接受 ICMP 重定向，避免自身路由表被对端改写
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.@LAN_DEV@.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0

# 3) 关闭反向路径过滤
#    rp_filter=1 时，从 eth0 进入而路由出口也是 eth0 的包会被判为源地址异常并丢弃，
#    而这正是单臂旁路由的常规转发形态。内核取 max(all, 接口级)，接口级必须一并置 0。
net.ipv4.conf.all.rp_filter = 0
net.ipv4.conf.default.rp_filter = 0
net.ipv4.conf.@LAN_DEV@.rp_filter = 0

# 4) 转发（与 10-default.conf 一致，显式固定）
net.ipv4.ip_forward = 1

# 5) 拥塞控制与队列
#    sch_fq.ko 由 kmod-sched 提供，tcp_bbr.ko 由 kmod-tcp-bbr 提供。
#    仅"选中"这两个包不等于模块会被加载：kmod 的 AUTOLOAD 只在首次使用该特性时触发，
#    而 sysctl（START=11）跑在任何 TCP 连接之前。因此固件内固定放置
#    /etc/modules.d/99-tcp-bbr，由 /etc/init.d/boot 在 sysctl 之前显式加载。
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_slow_start_after_idle = 0

# 6) 代理场景的出站连接规模
net.ipv4.ip_local_port_range = 1024 65535
net.netfilter.nf_conntrack_max = 131072

# 7) 套接字缓冲区
#    转发本身不占 socket 缓冲，但 OpenClash 在内核态与用户态各持一份连接，
#    大带宽单流（BDP 高）需要更大的收发窗口才能跑满链路。
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 131072 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
SYSCTL_EOF

# SYSCTL_FILE 用引号 heredoc 写入（保留 $ 与反引号原样），变量占位符在此替换
sed -i "s|@LAN_DEV@|${LAN_DEV}|g" "$SYSCTL_FILE"

# 4b. 模块常驻清单
#     见上方第 5 段说明：不落这个文件，bbr 在首启时必然写不进去
MODULES_D='package/base-files/files/etc/modules.d'
mkdir -p "$MODULES_D"
printf 'tcp_bbr\nsch_fq\n' > "$MODULES_D/99-tcp-bbr"

# 5. 软件源：剔除旁路由用不到的 feed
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
drop_feed istore

# 6. 预置 erofs-utils 源码（绕开上游失效的下载地址）
#    LEDE 的 tools/erofs-utils/Makefile 把源指向 git.kernel.org 的 cgit 快照，而快照文件名
#    取决于 ref 名：仓库 tag 是 v1.8.10，PKG_SOURCE 拼出来的却是 erofs-utils-1.8.10.tar.gz。
#    cgit 对不存在的 ref 返回 HTTP 200 + 空响应（0 字节），buildroot 算出的 sha256 是空文件的
#    哈希，与 PKG_HASH 不符 → 转去三个 OpenWrt 镜像，而它们都没有该版本 → 404 →
#    "ERROR: tools/erofs-utils failed to build"。tools-y 在 tools/Makefile 里是写死的，
#    无法用 .config 关闭，因此只能在下载环节补洞。
#    对策：按 tag 从 GitHub 取同一份源码（sha256 与 Makefile 的 PKG_HASH 完全一致）放进 dl/，
#    buildroot 校验通过后不再联网。上游修正 URL 或换版本后，本段自动跳过。
EROFS_MK='tools/erofs-utils/Makefile'
if [ -f "$EROFS_MK" ] && grep -q 'erofs-utils\.git/snapshot' "$EROFS_MK"; then
	_erofs_ver=$(sed -n 's/^PKG_VERSION:=//p' "$EROFS_MK" | tr -d ' \t\r' | head -1)
	_erofs_sum=$(sed -n 's/^PKG_HASH:=//p' "$EROFS_MK" | tr -d ' \t\r' | head -1)
	_erofs_tgz="dl/erofs-utils-${_erofs_ver}.tar.gz"
	_erofs_ok=''
	if [ -f "$_erofs_tgz" ] && [ "$(sha256sum "$_erofs_tgz" | cut -d' ' -f1)" = "$_erofs_sum" ]; then
		_erofs_ok=1
	fi
	if [ -n "$_erofs_ver" ] && [ -z "$_erofs_ok" ]; then
		mkdir -p dl
		_erofs_url="https://codeload.github.com/erofs/erofs-utils/tar.gz/refs/tags/v${_erofs_ver}"
		if curl -fsSL --retry 3 --connect-timeout 20 -o "$_erofs_tgz" "$_erofs_url"; then
			if [ "$(sha256sum "$_erofs_tgz" | cut -d' ' -f1)" = "$_erofs_sum" ]; then
				echo "    erofs-utils: 已预置 ${_erofs_tgz}（sha256 与 PKG_HASH 一致）"
			else
				echo "    erofs-utils: 预置文件哈希不符，已删除，交由 buildroot 自行下载"
				rm -f "$_erofs_tgz"
			fi
		else
			echo "    erofs-utils: 预置下载失败，交由 buildroot 自行下载"
			rm -f "$_erofs_tgz"
		fi
	fi
fi

echo "==> 旁路由配置完成"
