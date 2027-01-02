include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-zapret2
PKG_VERSION:=1.0.20261014
PKG_RELEASE:=237
PKG_LICENSE:=MIT

LUCI_TITLE:=LuCI support for zapret2 (Full: service, settings, logs and the strategy tools)
LUCI_PKGARCH:=all
LUCI_MINIFY_JS:=0
LUCI_MINIFY_CSS:=0
LUCI_MINIFY_LUA:=0
RSTRIP:=:
PKG_PROVIDES:=zapret2-luci-core

LUCI_DEPENDS:=+curl +unzip +jshn +usign +stunnel +ca-bundle
LUCI_EXTRA_DEPENDS:=kmod-nft-queue (>=5)

# @PREINST@

define Package/$(PKG_NAME)/postinst
#!/bin/sh
if [ -z "$${IPKG_INSTROOT}" ]; then
	chmod 755 /usr/libexec/zapret2-luci/*.sh 2>/dev/null
	mkdir -p /etc/zapret2-luci
	( . /usr/libexec/zapret2-luci/comfunc.sh; tmp_migrate ) >/dev/null 2>&1
	if uci -q get zapret2.config.DEV_GROUP >/dev/null; then
		/usr/libexec/zapret2-luci/devices.sh migrate >/dev/null 2>&1
		/usr/libexec/zapret2-luci/safe-apply.sh apply 0 auto >/dev/null 2>&1
	fi
	/usr/libexec/zapret2-luci/devices.sh apply >/dev/null 2>&1
	/etc/init.d/zapret2-luci enable 2>/dev/null
	/etc/init.d/zapret2-luci restart 2>/dev/null
	/usr/libexec/zapret2-luci/gv-cleanup.sh >/dev/null 2>&1
	if [ -f /etc/crontabs/root ] && grep -q zapret2-luci-skipcache /etc/crontabs/root; then
		sed -i '/zapret2-luci-skipcache/d' /etc/crontabs/root
		/etc/init.d/cron restart 2>/dev/null
	fi
	rm -f /etc/zapret2-luci/skipcache.auto /etc/zapret2-luci/skipcache.nohide /tmp/zapret2.d/sc.samples
	[ -x /usr/libexec/zapret2-luci/diag.sh ] && /usr/libexec/zapret2-luci/diag.sh skipcache apply >/dev/null 2>&1
	rm -f /etc/zapret2-luci/fastfail.reqon /tmp/zapret2.d/fastfail.req /etc/zapret2-luci/fastfail.idle /tmp/zapret2.d/fastfail.idle /tmp/zapret2.d/fastfail.idab /etc/zapret2-luci/fastfail.winoff /etc/zapret2-luci/gvports.on /etc/zapret2-luci/gvports.list /etc/zapret2-luci/gvports.srv /etc/zapret2-luci/gvports.auto
	rm -f /tmp/zapret2.d/gvp.pid /tmp/zapret2.d/gvp.log /tmp/zapret2.d/gvp.stat /tmp/zapret2.d/gvp.val /tmp/zapret2.d/gvp.bad /tmp/zapret2.d/gvp.fl /tmp/zapret2.d/gvp.acc /tmp/zapret2.d/gvp.next
	[ -x /usr/libexec/zapret2-luci/diag.sh ] && /usr/libexec/zapret2-luci/diag.sh fastfail refresh >/dev/null 2>&1
	/usr/libexec/zapret2-luci/catalog.sh install-snapshot >/dev/null 2>&1
	/usr/libexec/zapret2-luci/selfupdate.sh cron >/dev/null 2>&1
	/usr/libexec/zapret2-luci/curl-h3.sh unxz-setup >/dev/null 2>&1
	/usr/libexec/zapret2-luci/encrypted-dns.sh resume >/dev/null 2>&1
	/usr/libexec/zapret2-luci/curl-h3.sh ensure >/dev/null 2>&1
	/usr/libexec/zapret2-luci/ucsock.sh bg >/dev/null 2>&1
	[ -x /usr/libexec/zapret2-luci/tg.sh ] && /usr/libexec/zapret2-luci/tg.sh upgraded >/dev/null 2>&1
	[ -x /usr/libexec/zapret2-luci/diag.sh ] && /usr/libexec/zapret2-luci/diag.sh gvn clean >/dev/null 2>&1
	rm -f /tmp/luci-index*
	rm -rf /tmp/luci-modulecache/
	/etc/init.d/rpcd reload
	[ -f "/sbin/luci-reload" ] && /sbin/luci-reload
	[ -f "/etc/init.d/uhttpd" ] && /etc/init.d/uhttpd reload
# @VERIFY@
fi
exit 0
endef

define Package/$(PKG_NAME)/prerm
#!/bin/sh
if [ -z "$${IPKG_INSTROOT}" ]; then
	if [ -f /etc/crontabs/root ]; then
		sed -i '/zapret2-luci-autoupdate/d' /etc/crontabs/root
		sed -i '/zapret2-luci-hostlists/d' /etc/crontabs/root
		sed -i '/zapret2-luci-selfupdate/d' /etc/crontabs/root
		sed -i '/zapret2-luci-pkill/d' /etc/crontabs/root
		sed -i '/zapret2-luci-pksrv/d' /etc/crontabs/root
		sed -i '/zapret2-luci-catalogs/d' /etc/crontabs/root
		sed -i '/zapret2-luci-encrypted-dns/d' /etc/crontabs/root
		sed -i '/zapret2-luci-watch/d' /etc/crontabs/root
		sed -i '/zapret2-luci-skipcache/d' /etc/crontabs/root
		sed -i "/-name 'zapret2+\*.log' -size /d" /etc/crontabs/root
		/etc/init.d/cron restart 2>/dev/null
	fi
	nft delete table inet zapret2_luci_dev 2>/dev/null
	nft delete table inet zapret2_luci_pksrv 2>/dev/null
	rm -f /opt/zapret2/init.d/openwrt/custom.d/50-luci-fastfail /etc/zapret2-luci/lua/fastfail.lua /tmp/zapret2-fastfail.stat /tmp/zapret2-fastfail.rate /tmp/zapret2.d/yt231.cpu /tmp/zapret2.d/yt231.load /tmp/zapret2.d/yt231.latest /tmp/zapret2.d/yt231.history /tmp/zapret2.d/yt231.flows /tmp/zapret2.d/yt231.trials /tmp/zapret2.d/yt231.retry /tmp/zapret2.d/yt231.rules237 /tmp/zapret2.d/c6.stat.clients /tmp/zapret2.d/c6.stat.clients.new
	nft delete chain inet zapret2 luci_ff 2>/dev/null
	nft delete table inet zapret2_luci_skipcache 2>/dev/null
	nft delete table inet zapret2_luci_ffdev 2>/dev/null
	if [ "$${PKG_UPGRADE}" != 1 ]; then
		/usr/libexec/zapret2-luci/diag.sh gvn remove >/dev/null 2>&1
	fi
	/usr/libexec/zapret2-luci/diag.sh pairs clean >/dev/null 2>&1
	# opkg runs the previous package's prerm during an upgrade.
	if [ "$${PKG_UPGRADE}" != 1 ] && [ -x /usr/libexec/zapret2-luci/tg.sh ]; then
		/usr/libexec/zapret2-luci/tg.sh clean >/dev/null 2>&1
	fi
	rm -f /etc/zapret2-luci/skipcache.devices /etc/zapret2-luci/fastfail.devices /etc/zapret2-luci/skipcache.modes /etc/zapret2-luci/skipcache.gnets /tmp/zapret2.d/sc.built /etc/zapret2-luci/fastfail.modes /etc/zapret2-luci/fastfail.hold /etc/zapret2-luci/fastfail.win /tmp/zapret2-fastfail.win /tmp/zapret2-fastfail.ab /tmp/zapret2.d/ff.try /tmp/zapret2.d/ff.why /tmp/zapret2-fastfail.dev /tmp/zapret2.d/ff.built
	rm -f /etc/zapret2-luci/skipcache.nets /etc/zapret2-luci/skipcache.hide /etc/zapret2-luci/skipcache.auto /tmp/zapret2.d/sc.samples /tmp/zapret2.d/sc.last
	rm -rf /etc/zapret2-luci/fastfail.winoff /etc/zapret2-luci/fastfail.winon /etc/zapret2-luci/fastfail.synon /etc/zapret2-luci/fastfail.self /etc/zapret2-luci/fastfail.byhand /etc/zapret2-luci/fastfail.ws /etc/zapret2-luci/fastfail.ws109 /etc/zapret2-luci/fastfail.method /etc/zapret2-luci/fastfail.cutoff /etc/zapret2-luci/fastfail.ratemode /etc/zapret2-luci/fastfail.wsoff /etc/zapret2-luci/ytauto.off /etc/zapret2-luci/ytauto.last /etc/zapret2-luci/skipcache.base /etc/zapret2-luci/skipcache.saved /tmp/zapret2.d/sc.saved /tmp/zapret2.d/sc.saveat /tmp/zapret2.d/sc.keys /etc/zapret2-luci/gvn.off /etc/zapret2-luci/gvn.conf /etc/zapret2-luci/gvfilt.on /etc/zapret2-luci/gvfilt.state /etc/zapret2-luci/gvports.on /etc/zapret2-luci/gvports.list /etc/zapret2-luci/gvports.srv /etc/zapret2-luci/gvports.auto /tmp/zapret2.d/gvp.pid /tmp/zapret2.d/gvp.log /tmp/zapret2.d/gvp.stat /tmp/zapret2.d/gvp.val /tmp/zapret2.d/gvp.fl /tmp/zapret2.d/gvp.acc /tmp/zapret2.d/gvp.next /tmp/zapret2.d/gvp.bad /tmp/zapret2.d/gvf.min /tmp/zapret2.d/gvf.cnt /tmp/zapret2.d/gvf.refused /tmp/zapret2.d/gvn.stamp /tmp/zapret2.d/gvn.chains /tmp/zapret2.d/gvn.refused /tmp/zapret2.d/gvn.names /tmp/zapret2.d/gvn.feed /tmp/zapret2.d/gvn.dban /tmp/zapret2-fastfail.syn /tmp/zapret2.d/fastfail.names /tmp/zapret2.d/yt-all /tmp/zapret2.d/ytauto.st /tmp/zapret2.d/ytauto.log /tmp/zapret2.d/yt.lock /tmp/zapret2.d/ucsock.log /tmp/zapret2.d/ucsock.pid /tmp/zapret2.d/tick.st /tmp/zapret2.d/tick.hour /tmp/zapret2.d/tick.warned /tmp/zapret2.d/tick.since /tmp/zapret2.d/tick.pid /tmp/zapret2.d/tick.cur /tmp/zapret2.d/tick.new /tmp/zapret2.d/tick.out
	rm -rf /opt/zapret2-luci
fi
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
