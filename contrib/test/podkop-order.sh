#!/bin/sh
# Run as root on the test host with the two prepared rootfs archives.
# For a disposable VM, use --isolated with a LAN client probing TCP 5222.
set -e
if [ "$1" != --isolated ]; then
	cd "$(dirname "$0")/../.."
	if [ "$1" != --client ]; then
		for v in 23.05.5 25.12.5; do
			echo "OpenWrt $v"
			unshare -npf --mount-proc --propagation private sh contrib/test/podkop-order.sh --client "$v"
		done
		exit 0
	fi
	[ "$$" = 1 ] || exit 2
	v=$2
	l=root/usr/libexec/zapret2-luci
	t=tools/$l
	r=$(mktemp -d /root/podkop-order.XXXXXX)
	trap 'rm -rf "$r"' EXIT
	tar -xzf contrib/test/cache/openwrt-$v-prepared.tar.gz -C "$r"
	mkdir -p "$r/dev" "$r/tmp" "$r/usr/libexec/zapret2-luci"
	mknod "$r/dev/urandom" c 1 9
	mknod "$r/dev/random" c 1 8
	mknod "$r/dev/null" c 1 3
	cp "$l/podkop-srv.sh" "$t/diag.sh" "$t/tg.sh" "$r/usr/libexec/zapret2-luci/"
	cp contrib/test/podkop-order.sh "$r/tmp/"
	ip link set lo up
	unshare -n sh -c 'touch "$1/ready"; sleep 30' sh "$r" & n=$!
	while [ ! -e "$r/ready" ]; do kill -0 "$n"; sleep 0.05; done
	ip link add lan type veth peer name client
	ip link set client netns "$n"
	ip addr add 192.168.1.1/24 dev lan
	ip link set lan up
	nsenter -t "$n" -n ip addr add 192.168.1.20/24 dev client
	nsenter -t "$n" -n ip link set client up
	nsenter -t "$n" -n bash -c "while true; do curl -s --max-time 0.2 http://192.168.1.1:5222/ >/dev/null; sleep 0.1; done" &
	chroot "$r" /bin/sh /tmp/podkop-order.sh --isolated
	exit 0
fi
L=/usr/libexec/zapret2-luci
WORK=$(mktemp -d)
PK_PODKOP=$WORK/podkop
touch "$PK_PODKOP"
sed -n '/^TG_T=/,/^TG_NFT_SIG=/p; /^tg_rule()/p; /^tg_nft_ok()$/,/^}/p; /^tg_nft_hooks()$/,/^}/p; /^tg_nft_up()$/,/^}/p' "$L/tg.sh" > "$WORK/lib"
sed -n '/^PS_T=/p; /^PS_PRIO=/p; /^ps_on()/p; /^do_apply()$/,/^}/p' "$L/podkop-srv.sh" >> "$WORK/lib"
sed -n '/^pod_audit()$/,/^}/p' "$L/diag.sh" >> "$WORK/lib"
. "$WORK/lib"
TG_NFT_SIG=$WORK/tg.sig
PS_SIG=$WORK/ps.sig
TG_NETS=192.168.1.1
ps_dm() { echo 0x40000000; }
ps_resolve() { echo 127.0.0.3; }
tg_want_exact() { [ "$mode" = exact ]; }
probe() { curl -s --max-time 1 -o /dev/null "http://$1:443/" || :; }
hit() { nft list chain inet "$1" "$2" | grep -Eq 'counter packets [1-9]'; }
for table in "$TG_T" "$PS_T" PodkopTable z235observer; do
	if nft list table inet "$table" >/dev/null 2>&1; then exit 2; fi
done
if [ -n "$(ip route show table 251 2>/dev/null)" ]; then exit 2; fi
if ip rule | grep -q 'lookup 251'; then exit 2; fi
cleanup() {
	for table in z235observer PodkopTable "$TG_T" "$PS_T"; do
		nft delete table inet "$table" 2>/dev/null || :
	done
	ip rule del fwmark 0x10000000/0x10000000 lookup 251 2>/dev/null || :
	ip route del local default dev lo table 251 2>/dev/null || :
	rm -rf "$WORK"
}
trap cleanup EXIT
for mode in ports exact; do
	nft -f - <<'END'
table inet PodkopTable {
	chain mangle {
		type filter hook prerouting priority -150; policy accept;
		ip daddr 192.168.1.1 tcp dport 5222 meta mark set 0x00100000
	}
	chain proxy {
		type filter hook prerouting priority -100; policy accept;
		ip daddr 192.168.1.1 tcp dport 5222 meta mark 0x00100000 counter
	}
	chain source {
		type filter hook output priority -155; policy accept;
		ip daddr 127.0.0.3 meta mark set 0x00200000
	}
	chain mangle_output {
		type route hook output priority -150; policy accept;
		meta mark 0x00200000 counter return
		ip daddr 127.0.0.3 meta mark set 0x00100000
	}
}
table inet z235observer {
	chain server_check {
		type filter hook output priority -140; policy accept;
		ip daddr 127.0.0.3 meta mark 0x40200000 counter
	}
}
END
	tg_nft_up
	tg_nft_ok
	nft add element inet "$TG_T" wks4 '{ 192.0.2.77 }'
	if [ "$mode" = exact ]; then
		nft delete chain inet "$TG_T" luci_tgtp
		nft 'add chain inet zapret2_luci_tg luci_tgtp { type filter hook prerouting priority -150; }'
	fi
	rm -f "$TG_NFT_SIG"
	if tg_nft_ok; then exit 1; fi
	tg_nft_up
	tg_nft_ok
	nft list set inet "$TG_T" wks4 | grep -q 192.0.2.77
	if [ "$mode" = ports ]; then
		nft 'add table inet zapret2_luci_pksrv'
		nft 'add chain inet zapret2_luci_pksrv luci_pksrv { type filter hook output priority -150; }'
		echo '0x40000000 127.0.0.3' > "$PS_SIG"
	fi
	do_apply
	nft -y list chain inet "$PS_T" luci_pksrv | grep -q 'priority -148;'
	probe 127.0.0.3
	hit PodkopTable mangle_output
	hit z235observer server_check
	sleep 1
	hit PodkopTable proxy
	chain=luci_tgnat
	[ "$mode" != exact ] || chain=luci_tgtp
	if hit "$TG_T" "$chain"; then exit 1; fi
	nft -y list ruleset > "$WORK/nft"
	ip rule > "$WORK/routes"
	ip route show table 251 >> "$WORK/routes" 2>/dev/null || :
	touch "$WORK/excluded" "$WORK/poddevices"
	pod_audit > "$WORK/report"
	cat "$WORK/report"
	if grep -Eq '^risk[|](mark|chain|route)[|]' "$WORK/report"; then exit 1; fi
	nft delete table inet PodkopTable
	nft delete table inet z235observer
	sleep 1
	hit "$TG_T" "$chain"
	echo "PASS $mode: Podkop path, server mark, audit and Telegram fallback"
done
