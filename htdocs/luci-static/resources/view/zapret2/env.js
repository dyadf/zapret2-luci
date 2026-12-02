'use strict';
'require baseclass';

const APP_NAME = 'zapret2';
const APP_DIR  = '/opt/zapret2';
const LUCI_DIR = '/usr/libexec/zapret2-luci';

return baseclass.extend({
    packager          : { },
    appName           : APP_NAME,
    AppName           : 'Zapret2',
    execPath          : '/etc/init.d/' + APP_NAME,
    appDir            : APP_DIR,
    luciDir           : LUCI_DIR,

    syncCfgPath       : LUCI_DIR + '/sync_config.sh',
    defCfgPath        : LUCI_DIR + '/def-cfg.sh',
    defaultCfgPath    : LUCI_DIR + '/restore-def-cfg.sh',
    scriptExecPath    : LUCI_DIR + '/script-exec.sh',
    updatePkgPath     : LUCI_DIR + '/update-pkg.sh',
    selfUpdatePath    : LUCI_DIR + '/selfupdate.sh',
    autoUpdatePath    : LUCI_DIR + '/autoupdate.sh',
    checkOptPath      : LUCI_DIR + '/check-opt.sh',
    safeApplyPath     : LUCI_DIR + '/safe-apply.sh',
    diagPath          : LUCI_DIR + '/diag.sh',
    blockcheckPath    : LUCI_DIR + '/blockcheck.sh',
    customdPath       : LUCI_DIR + '/customd.sh',
    statusInfoPath    : LUCI_DIR + '/status-info.sh',
    autotunePath      : LUCI_DIR + '/autotune.sh',
    hostlistExtPath   : LUCI_DIR + '/hostlist-ext.sh',
    uiHelperPath      : LUCI_DIR + '/ui-helper.sh',
    devicesPath       : LUCI_DIR + '/devices.sh',
    podkopKillPath    : LUCI_DIR + '/podkop-kill.sh',
    litePath          : LUCI_DIR + '/lite.sh',
    uninstallPath     : LUCI_DIR + '/uninstall.sh',
    uninstallLogFN    : '/tmp/zapret2.d/uninstall.log',
    watchStateFN      : '/tmp/zapret2.d/watch.state',
    catalogPath       : LUCI_DIR + '/catalog.sh',
    catalogExtFN      : '/etc/zapret2-luci/catalog-ext.txt',
    catalogRejFN      : '/etc/zapret2-luci/catalog-ext.rejected',
    hostsExtFN        : APP_DIR + '/ipset/zapret-hosts-ext.txt',

    optCheckFN        : '/tmp/zapret2.d/optcheck.txt',
    diagLogFN         : '/tmp/zapret2.d/diag.log',
    bcLogFN           : '/tmp/zapret2.d/blockcheck.log',
    atLogFN           : '/tmp/zapret2.d/autotune.log',
    atResFN           : '/tmp/zapret2.d/autotune.res',
    safeApplyDefault  : 60,

    hostsGoogleFN     : APP_DIR + '/ipset/zapret-hosts-google.txt',
    hostsUserFN       : APP_DIR + '/ipset/zapret-hosts-user.txt',
    hostsUserExcludeFN: APP_DIR + '/ipset/zapret-hosts-user-exclude.txt',
    iplstExcludeFN    : APP_DIR + '/ipset/zapret-ip-exclude.txt',
    iplstUserFN       : APP_DIR + '/ipset/zapret-ip-user.txt',
    iplstUserExcludeFN: APP_DIR + '/ipset/zapret-ip-user-exclude.txt',
    custFileMax       : 4,
    custFileTemplate  : APP_DIR + '/ipset/cust%s.txt',
    customdPrefixList : [ 10, 20, 50, 60, 90 ],
    customdFileFormat : APP_DIR + '/init.d/openwrt/custom.d/%s-script.sh',
    discord_num       : 50,
    discord_url       : [ 'https://github.com/bol-van/zapret2/tree/master/init.d/custom.d.examples.linux' ],
    nfqws_opt_url     : 'https://github.com/bol-van/zapret2/blob/master/docs/manual.md',

    versionFN         : APP_DIR + '/.zapret2-version',

    autoHostListFN    : APP_DIR + '/ipset/zapret-hosts-auto.txt',
    autoHostListDbgFN : APP_DIR + '/ipset/zapret-hosts-auto-debug.log',

    updCheckLogFN     : '/tmp/' + APP_NAME + '.d/pkg_check.log',
    updInstallLogFN   : '/tmp/' + APP_NAME + '.d/pkg_install.log',
    autoUpdateLogFN   : '/tmp/' + APP_NAME + '.d/autoupdate.log',

    load_env: function(ctx)
    {
        let env_proto = Object.getPrototypeOf(this);
        Object.getOwnPropertyNames(env_proto).forEach(function(key) {
            if (key === 'constructor' || key.startsWith('__')) {
                return;
            }
            if (key === 'load_env' || key === 'load_feat_env') {
                return;
            }
            ctx[key] = env_proto[key];
        });
        ctx.skey_pkg_dict = APP_NAME + '-pkg-dict';
        ctx.skey_deffered_action = APP_NAME + '-deffered-action';
        try {
            L.hasSystemFeature('opkg');
            this.load_feat_env(ctx);
        } catch(e) {
        }
    },

    load_feat_env: function(ctx)
    {
        ctx.packager = { };
        if (L.hasSystemFeature('apk')) {
            ctx.packager.name = 'apk';
        } else {
            ctx.packager.name = 'opkg';
        }
    },
});
