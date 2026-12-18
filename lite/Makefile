include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-zapret2-lite
PKG_VERSION:=1.0.20261014
PKG_RELEASE:=223
PKG_LICENSE:=MIT

LUCI_TITLE:=LuCI support for zapret2, Lite (service, settings, logs; luci-app-zapret2-tools adds the strategy tools)
LUCI_PKGARCH:=all
LUCI_MINIFY_JS:=0
LUCI_MINIFY_CSS:=0
LUCI_MINIFY_LUA:=0
RSTRIP:=:
PKG_PROVIDES:=zapret2-luci-core

LUCI_DEPENDS:=+curl +unzip +jshn +usign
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
	rm -f /tmp/luci-index*
	/usr/libexec/zapret2-luci/selfupdate.sh cron >/dev/null 2>&1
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
		sed -i '/zapret2-luci-watch/d' /etc/crontabs/root
		sed -i '/zapret2-luci-skipcache/d' /etc/crontabs/root
		sed -i "/-name 'zapret2+\*.log' -size /d" /etc/crontabs/root
		/etc/init.d/cron restart 2>/dev/null
	fi
	nft delete table inet zapret2_luci_dev 2>/dev/null
	nft delete table inet zapret2_luci_pksrv 2>/dev/null
fi
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
