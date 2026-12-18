'use strict';
'require baseclass';
'require fs';
'require ui';
'require view.zapret2.tools as tools';

const btn_style_neutral  = tools.BTN.neutral;
const btn_style_action   = tools.BTN.action;
const btn_style_positive = tools.BTN.positive;
const btn_style_negative = 'btn cbi-button-reset important';
const btn_style_warning  = tools.BTN.negative;
const btn_style_success  = tools.BTN.positive;

return baseclass.extend({

    appendLog: function(msg, end = '\n')
    {
        this.logArea.value += msg + end;
        this.logArea.scrollTop = this.logArea.scrollHeight;
    },

    setBtnMode: function(check, install, cancel)
    {
        this.btn_check.disabled   = check   ? false : true;
        this.btn_install.disabled = install ? false : true;
        this.btn_cancel.disabled  = cancel  ? false : true;
        this.btn_rollback.disabled = (check && this.backup_ver) ? false : true;
        this.btn_rollback.textContent = this.backup_ver
            ? _('Roll back to %s').format(this.backup_ver) : _('Roll back');
    },

    setStage: function(stage)
    {
        if (stage == 0) this.setBtnMode(1, 0, 1);
        if (stage == 1) this.setBtnMode(0, 0, 1);
        if (stage == 2) this.setBtnMode(1, 1, 1);
        if (stage == 3) this.setBtnMode(0, 0, 0);
        if (stage >= 9) this.setBtnMode(0, 0, 0);
        this.stage = stage;
    },

    checkUpdates: async function(ev)
    {
        this._action = 'checkUpdates';
        this.setStage(1);
        this.pkg_url = null;
        this.appendLog(_('Checking for updates...'));
        let cmd = [ tools.updatePkgPath, '-c' ];  // check for updates
        if (document.getElementById('cfg_exclude_prereleases').checked == false) {
            cmd.push('-p');  // include prereleases ZIP-files
        }
        this.forced_reinstall = document.getElementById('cfg_forced_reinstall').checked;
        return tools.execAndRead({
            cmd: cmd,
            log: tools.updCheckLogFN,
            logArea: this.logArea,
            callback: this.execAndReadCallback,
            ctx: this,
        });
    },

    installUpdates: async function(ev)
    {
        if (!this.pkg_url || this.pkg_url.length < 10) {
            this.appendLog('ERROR: pkg_url = null');
            this.setStage(9);
            return;
        }
        this._action = 'installUpdates';
        this.setStage(3);
        this.appendLog(_('Install updates...'));
        let cmd = [ tools.updatePkgPath, '-u', this.pkg_url ];  // update packages
        if (document.getElementById('cfg_forced_reinstall').checked == true) {
            cmd.push('-f');  // forced reinstall if same version
        }
        return tools.execAndRead({
            cmd: cmd,
            log: tools.updInstallLogFN,
            logArea: this.logArea,
            callback: this.execAndReadCallback,
            ctx: this,
        });
    },

    rollbackUpdate: async function(ev)
    {
        if (!this.backup_ver) {
            return;
        }
        if (!confirm(_('Restore zapret2 %s saved before the last update? Config, lists and custom.d stay as they are.').format(this.backup_ver))) {
            return;
        }
        this._action = 'rollback';
        this.setStage(3);
        this.appendLog(_('Rolling back...'));
        return tools.execAndRead({
            cmd: [ tools.updatePkgPath, '-r' ],
            log: tools.updInstallLogFN,
            logArea: this.logArea,
            callback: this.execAndReadCallback,
            ctx: this,
        });
    },

    execAndReadCallback: function(rc, txt = '')
    {
        if (rc == 0 && txt) {
            let code = txt.match(/^RESULT:\s*\(([^)]+)\)\s+.+$/m);
            let bk = txt.match(/^BACKUP:\s*(\S+)/m);
            if (bk) {
                this.backup_ver = bk[1];
            }
            if (this._action == 'rollback' && code && code[1] == 'R') {
                this.backup_ver = null;
                this.setStage(9);
                this.appendLog(_('Please reload this WEB-page (press F5)'));
                return;
            }
            if (this._action == 'checkUpdates') {
                this.appendLog('=========================================================');
                if (code && code[1] == 'E') {
                    this.btn_install.textContent = _('Reinstall');
                } else {
                    this.btn_install.textContent = _('Install');
                }
                let pkg_url = txt.match(/^ZAP_PKG_URL\s*=\s*(.+)$/m);
                if (code && pkg_url) {
                    if (!this.forced_reinstall) {
                        if (code[1] == 'E' || code[1] == 'G') {
                            this.setStage(0);  // install not needed
                            return;
                        }
                    }
                    this.pkg_url = pkg_url[1].trim();
                    this.setStage(2);  // enable all buttons
                    return;  // install allowed
                }
            }
            if (this._action == 'installUpdates') {
                if (code && code[1] == '+') {
                    this.setStage(9);
                    this.appendLog(_('Please reload this WEB-page (press F5)'));
                    return;
                }
            }
        }
        this.setStage(0);
        if (rc >= 500) {
            if (txt) {
                this.appendLog(txt.startsWith('ERROR') ? txt : 'ERROR: ' + txt);
            } else {
                this.appendLog('ERROR: ' + this._action + ': Terminated with error code = ' + rc);
            }
        } else {
            this.appendLog('ERROR: Process finished with retcode = ' + rc);
        }
        this.appendLog('=========================================================');
    },

    openUpdateDialog: function(pkg_arch, backup_ver = null)
    {
        if (tools.checkUnsavedChanges()) {
            ui.addNotification(null, E('p', _('You have unapplied changes')));
            return;
        }
        this.stage = 0;
        this.pkg_arch = pkg_arch;
        this.pkg_url = null;
        this.backup_ver = backup_ver || null;

        let exclude_prereleases = E('label', [
            E('input', { type: 'checkbox', id: 'cfg_exclude_prereleases', checked: true }),
            ' ', _('Exclude PreReleases')
        ]);

        let forced_reinstall = E('label', [
            E('input', { type: 'checkbox', id: 'cfg_forced_reinstall'}),
            ' ', _('Forced reinstall packages')
        ]);

        this.logArea = E('textarea', {
            'id': 'widget.modal_content',
            'readonly': true,
            'style': 'width:100% !important; font-family: monospace;',
            'rows': 20,
            'wrap': 'off',
        });

        this.btn_cancel = E('button', {
            'id': 'btn_cancel',
            'name': 'btn_cancel',
            'class': btn_style_neutral,
        }, _('Cancel'));
        this.btn_cancel.onclick = ui.hideModal;

        this.btn_check = E('button', {
            'id': 'btn_check',
            'name': 'btn_check',
            'class': btn_style_action,
        }, _('Check'));
        this.btn_check.onclick = ui.createHandlerFn(this, this.checkUpdates);

        this.btn_install = E('button', {
            'id': 'btn_install',
            'name': 'btn_install',
            'class': btn_style_positive,
        }, _('Install'));
        this.btn_rollback = E('button', {
            'id': 'btn_rollback',
            'name': 'btn_rollback',
            'class': btn_style_warning,
        }, _('Roll back'));
        this.btn_rollback.onclick = ui.createHandlerFn(this, this.rollbackUpdate);

        this.btn_install.onclick = ui.createHandlerFn(this, async () => {
            await this.installUpdates();
            setTimeout(() => {
                this.btn_install.disabled = true;
            }, 0);
        });

        this.setStage(0);

        ui.showModal(_('Check for upgrades and installation'), [
            E('div', { 'class': 'cbi-section' }, [
                E('div', { 'class': 'cbi-section-descr' }, [
                    _('zapret2 is updated from its upstream releases: '),
                    E('a', { 'href': 'https://github.com/bol-van/zapret2/releases', 'target': '_blank' },
                      'github.com/bol-van/zapret2/releases'),
                    E('br'),
                    _('The openwrt-embedded tarball of the release is unpacked over /opt/zapret2. Your config, host lists and custom.d scripts are kept, and this LuCI application is never replaced.'),
                    E('br'),
                    _('"Check" shows the upstream changelog since the installed version. Before installing, the current version is saved and can be restored with "Roll back".'),
                ]),
                exclude_prereleases,
                E('br'), E('br'),
                forced_reinstall,
                E('br'), E('br'),
                E('hr'),
                this.logArea,
            ]),
            E('div', { 'style': 'display:flex; justify-content:space-between; align-items:center; margin-top:1px;' }, [
                tools.btnRow(this.btn_check, this.btn_install, this.btn_rollback),
                E('div', { 'class': 'right' }, [ this.btn_cancel ]),
            ]),
        ]);
    },

    selfParse: function(txt)
    {
        let kv = { };
        (txt || '').split('\n').forEach(l => {
            let i = l.indexOf('|');
            if (i > 0) kv[l.slice(0, i)] = l.slice(i + 1).split('|');
        });
        return kv;
    },

    selfNewer: function(a, b)
    {
        let key = v => { let m = (v || '').match(/^(\d+)\.(\d+)(?:\.(\d+))?(?:\.(\d+))?-r(\d+)$/); return m ? m.slice(1).map(x => +x || 0) : null; };
        let x = key(a), y = key(b);
        if (!x || !y) return false;
        for (let i = 0; i < 5; i++) if (x[i] != y[i]) return x[i] > y[i];
        return false;
    },

    selfCall: function(args)
    {
        return L.resolveDefault(fs.exec(tools.selfUpdatePath, args), null).then(r => this.selfParse(r && r.stdout));
    },

    selfText: function(kv)
    {
        let inst = (kv.inst || [ ])[0] || '';
        let chk = kv.check, last = kv.last, out = [ ];
        out.push(inst ? _('installed %s').format(inst) : _('the package is not installed'));
        if (chk && chk[1]) {
            out.push(this.selfNewer(chk[1], inst) ? _('available: %s').format(chk[1])
                : _('the latest release, checked %s').format(new Date(+chk[0] * 1000).toLocaleString()));
        } else if (chk) {
            out.push(_('the release list is not available (%s)').format(chk[2] || '?'));
        }
        if (kv.test) out.push(_('TEST MODE: releases are taken from %s').format(kv.test[1] || '?'));
        if (kv.skip && kv.skip[0]) out.push(_('not installed by itself: %s (taken back before)').format(kv.skip[0]));
        let warn = '';
        if (last && last[4]) {
            let code = last[4].split(':')[0];
            if (code == 'back') warn = _('%s did not work after its install: %s was put back.').format(last[3], last[2]);
            else if (code == 'stuck') warn = _('%s did not work after its install and %s could not be put back: install a package by hand.').format(last[3], last[2]);
            else if (code == 'busy') warn = _('Not now: a strategy selection or Blockcheck is running.');
            else if (code == 'deps') warn = _('Missing package dependencies. Check the OpenWrt feeds, update lists in System → Software and retry.');
            else if (code == 'pm' || code == 'get') warn = _('%s was not installed: see the log.').format(last[3]);
        }
        return { line: out.join('; '), warn: warn };
    },

    selfDraw: function(kv)
    {
        this.self_kv = kv;
        let inst = (kv.inst || [ ])[0] || '';
        let latest = (kv.check || [ ])[1] || '';
        let prev = (kv.prev || [ ])[0] || '';
        let running = this.self_busy || (kv.job || [ ])[0] == 'run';
        let auto = (kv.auto || [ 'on' ])[0];
        let at = (kv.auto || [ ])[1] || '';
        let can = !running && latest && this.selfNewer(latest, inst);
        let b = (cls, text, fn, on, title) => {
            let e = E('button', { 'class': cls, 'click': ui.createHandlerFn(this, fn) }, text);
            e.disabled = !on;
            if (title) e.title = title;
            return e;
        };
        let t = this.selfText(kv);
        let kids = [
            tools.btnRow(
                b(btn_style_action, _('Check'), this.selfCheck, !running),
                b(btn_style_positive, latest && can ? _('Install %s').format(latest) : _('Install'), this.selfInstall, can,
                  can ? '' : _('Nothing newer is known: press Check.')),
                prev ? b(btn_style_warning, _('Roll back to %s').format(prev), this.selfBack, !running) : null,
                b(btn_style_neutral, _('Log'), this.selfLog, true),
                E('span', { 'class': running ? 'spinning' : '' }, running ? _('installing…') : t.line)),
            E('div', { 'style': 'display: flex; flex-wrap: wrap; gap: .5em; align-items: center; margin-top: .4em;' }, [
                tools.seg(this, auto, (m) => this.selfAuto(m), !running),
                E('span', { }, auto == 'on' ? (at ? _('by itself every night at %s').format(at) : _('by itself every night')) : _('by hand only')) ]),
        ];
        if (t.warn && !running) kids.push(E('div', { 'style': 'color:#c77700; margin-top: .3em;' }, t.warn));
        L.dom.content(this.self_box, kids);
    },

    selfCheck: async function()
    {
        this.self_busy = true;
        this.selfDraw(this.self_kv || { });
        let kv = await this.selfCall([ 'check' ]);
        this.self_busy = false;
        this.selfDraw(kv);
    },

    selfAuto: async function(mode)
    {
        this.selfDraw(await this.selfCall([ mode == 'on' ? 'on' : 'off' ]));
    },

    selfRun: async function(args, target)
    {
        this.self_busy = true;
        this.selfDraw(this.self_kv || { });
        let res = await L.resolveDefault(fs.exec(tools.selfUpdatePath, args), null);
        let kv = null;
        if (res && res.code == 0) {
            for (let i = 0; i < 300; i++) {
                await new Promise(r => window.setTimeout(r, 2000));
                let now = await this.selfCall([ 'status' ]);
                if (now.last && (now.job || [ ])[0] != 'run') { kv = now; break; }
            }
        } else {
            ui.addNotification(null, E('p', (res && (res.stdout || res.stderr) || _('Unable to run selfupdate.sh')).trim()), 'warning');
        }
        this.self_busy = false;
        if (!kv) kv = await this.selfCall([ 'status' ]);
        if (kv.last && kv.last[4] == 'ok') {
            ui.addNotification(null, E('p', _('The plugin is now %s. The page reloads.').format(kv.last[3])), 'info');
            window.setTimeout(() => location.reload(), 1500);
        }
        this.selfDraw(kv);
    },

    selfInstall: function()
    {
        return this.selfRun([ 'start' ]);
    },

    selfBack: function()
    {
        let kv = this.self_kv || { };
        let prev = (kv.prev || [ ])[0], inst = (kv.inst || [ ])[0];
        if (!prev) return;
        if (!confirm(_('Return to %s? The settings stay; the nightly update will not install %s again.').format(prev, inst))) return;
        return this.selfRun([ 'start', 'v' + prev ]);
    },

    selfLog: function()
    {
        return L.resolveDefault(fs.exec(tools.selfUpdatePath, [ 'log' ]), null).then(res => {
            let content = (res && res.stdout) || '';
            ui.showModal(_('Plugin update log'), [
                E('div', { 'class': 'cbi-section' }, [
                    E('textarea', {
                        'readonly': true,
                        'style': 'width:100% !important; font-family: monospace;',
                        'rows': 24,
                        'wrap': 'off',
                    }, content ? content : _('No update has run yet.')),
                ]),
                E('div', { 'class': 'right' },
                    E('button', { 'class': btn_style_neutral, 'click': ui.hideModal }, _('Dismiss'))
                ),
            ]);
        });
    },

    zapAutoDraw: function(txt)
    {
        let kv = this.selfParse(txt);
        let on = (kv.auto || [ 'off' ])[0] == 'on', at = (kv.auto || [ ])[1] || '';
        L.dom.content(this.zap_box, [
            tools.seg(this, on ? 'on' : 'off', (m) => this.zapAutoSet(m)),
            E('span', { }, on ? (at ? _('by itself every night at %s').format(at) : _('by itself, on its schedule')) : _('by hand only')) ]);
    },

    zapAutoSet: async function(mode)
    {
        let r = await L.resolveDefault(fs.exec(tools.autoUpdatePath, [ mode == 'on' ? 'on' : 'off' ]), null);
        this.zapAutoDraw(r && r.stdout);
    },

    zapAutoBox: function()
    {
        this.zap_box = E('div', { 'id': 'zap_auto', 'style': 'display: flex; flex-wrap: wrap; gap: .5em; align-items: center; margin-top: .4em;' });
        L.resolveDefault(fs.exec(tools.autoUpdatePath, [ 'status' ]), null).then(r => this.zapAutoDraw(r && r.stdout));
        return this.zap_box;
    },

    selfRow: function()
    {
        this.self_box = E('div', { 'id': 'self_update' }, E('em', { }, _('Loading')));
        this.self_busy = false;
        this.selfCall([ 'status' ]).then(kv => this.selfDraw(kv));
        return E('div', { 'class': 'cbi-value' }, [
            E('label', { 'class': 'cbi-value-title' }, [ _('Update of zapret2-luci'), ' ', tools.tip(
                _('This LuCI application is updated from the releases of github.com/dyadf/zapret2-luci. zapret2 itself is not touched or restarted and the settings stay. On: the router looks for a newer release every night and installs it by itself; a release that does not work after its install is taken back and is not installed by itself again. Off: only the buttons here.')) ]),
            E('div', { 'class': 'cbi-value-field' }, this.self_box),
        ]);
    },

    openAutoUpdateLogDialog: function()
    {
        ui.showModal(null, E('p', { 'class': 'spinning' }, _('Loading')));
        L.resolveDefault(fs.read_direct(tools.autoUpdateLogFN), '')
        .then(content => {
            ui.hideModal();
            ui.showModal(_('Auto update log'), [
                E('div', { 'class': 'cbi-section' }, [
                    E('div', { 'class': 'cbi-section-descr' }, tools.autoUpdateLogFN),
                    E('textarea', {
                        'readonly': true,
                        'style': 'width:100% !important; font-family: monospace;',
                        'rows': 24,
                        'wrap': 'off',
                    }, content ? content : _('The scheduled auto update has not run yet.')),
                ]),
                E('div', { 'class': 'right' },
                    E('button', { 'class': btn_style_neutral, 'click': ui.hideModal }, _('Dismiss'))
                ),
            ]);
        });
    },
});
