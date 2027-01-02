'use strict';
'require fs';
'require uci';
'require ui';
'require view';
'require view.zapret2.tools as tools';
'require view.zapret2.updater as updater';

const btn_style_neutral  = tools.BTN.neutral;
const btn_style_action   = tools.BTN.action;
const btn_style_positive = tools.BTN.positive;
const btn_style_warning  = tools.BTN.negative;
const btn_style_success  = tools.BTN.positive;

return view.extend({
    POLL: new tools.POLLER( { } ),

    get_svc_buttons: function(elems = { }) {
        return {
            "enable"  : elems.btn_enable  || document.getElementById('btn_enable'),
            "disable" : elems.btn_disable || document.getElementById('btn_disable'),
            "start"   : elems.btn_start   || document.getElementById('btn_start'),
            "restart" : elems.btn_restart || document.getElementById('btn_restart'),
            "stop"    : elems.btn_stop    || document.getElementById('btn_stop'),
            "reset"   : elems.btn_reset   || document.getElementById('btn_reset'),
            "update"  : elems.btn_update  || document.getElementById('btn_update'),
            "updlog"  : elems.btn_updlog  || document.getElementById('btn_updlog'),
            "rollback": elems.btn_rollback || document.getElementById('btn_rollback'),
        };
    },

    disableButtons: function(flag, button, elems = { }) {
        let error_code = 0;
        if (Number.isInteger(button) && button < 0) {
            error_code = button;
        }
        let btn = this.get_svc_buttons(elems);
        btn.enable.disabled  = flag;
        btn.disable.disabled = flag;
        btn.start.disabled   = flag;
        btn.restart.disabled = flag;
        btn.stop.disabled    = flag;
        btn.reset.disabled   = (error_code == 0) ? flag : false;
        btn.update.disabled  = (error_code == 0) ? flag : false;
        if (btn.rollback) btn.rollback.disabled = flag || btn.rollback.dataset.empty == '1';
    },

    getAppStatus: function()
    {
        if (!this.fixed) this.fixed = tools.promiseAllDict({
            pkg_dict   : tools.getPackageDict(),
            strat_list : tools.getStratList(),
            sys_info   : fs.exec(tools.uiHelperPath, [ 'release' ]),
        }).catch(e => { this.fixed = null; throw e; });
        return Promise.all([ this.fixed, tools.promiseAllDict({
            svc_boot   : tools.getInitState(tools.appName),
            svc_en     : fs.exec(tools.execPath, [ 'enabled' ]),
            svc_info   : tools.getSvcInfo(),
            proc_list  : fs.exec(tools.uiHelperPath, [ 'ps' ]),
            zap_ver    : L.resolveDefault(fs.read_direct(tools.versionFN), ''),
            uci_data   : uci.load(tools.appName),
            ext_info   : this.getExtInfo(),
        }) ]).then(([ fixed, now ]) => Object.assign(now, fixed)).catch(e => {
            ui.addNotification(null, E('p', _('Unable to execute or read contents')
                + ': %s [ %s | %s | %s ]'.format(
                    e.message, tools.execPath, 'tools.getInitState', 'uci.' + tools.appName
            )));
        });
    },

    getExtInfo: function()
    {
        let now = Date.now();
        if (this.ext_info && now - (this.ext_ts || 0) < 30000) {
            return Promise.resolve(this.ext_info);
        }
        return L.resolveDefault(fs.exec(tools.statusInfoPath, [ 'refresh' ]), null).then(res => {
            if (res && res.code == 0) {
                this.ext_info = tools.parseStatusInfo(res.stdout);
                this.ext_ts = now;
                if (this.ext_info.LATEST_CHECKING) {
                    this.ext_ts = now - 25000;  // look again soon
                }
            }
            return this.ext_info || null;
        });
    },

    setAppStatus: function(data, elems = { }, force_app_status = 0)
    {
        let pending = tools.execDefferedAction();
        if (pending) pending.then(() => this.refreshStatus());
        let cfg = uci.get(tools.appName, 'config');
        let elem_status = elems.status || document.getElementById("status");
        if (!data || cfg == null || typeof(cfg) !== 'object') {
            elem_status.innerHTML = tools.makeStatusString(null, '', null, null, null, null, 'main');
            ui.addNotification(null, E('p', _('Unable to read the contents') + ': setAppStatus()'));
            this.disableButtons(true, -1, elems);
            return;
        }
        this.nfqws_strat_list = data.strat_list || [ ];
        this.pkg_arch = tools.getConfigPar(data.sys_info.stdout, 'DISTRIB_ARCH', 'unknown');
        this.pkg_dict = data.pkg_dict;
        let svc_en = (data.svc_en.code == 0) ? true : false;

        if (typeof(data.svc_info) !== 'object') {
            ui.addNotification(null, E('p', _('Unable to read the service info') + ': setAppStatus()'));
            this.disableButtons(true, -1, elems);
            return;
        }
        if (data.proc_list.code != 0) {
            ui.addNotification(null, E('p', _('Unable to read process list') + ': setAppStatus()'));
            this.disableButtons(true, -1, elems);
            return;
        }
        let svcinfo;
        if (force_app_status) {
            svcinfo = force_app_status;
        } else {
            svcinfo = tools.decode_svc_info(svc_en, data.svc_info, data.proc_list, cfg);
        }
        let btn = this.get_svc_buttons(elems);
        btn.reset.disabled = false;
        btn.update.disabled = false;

        if (Number.isInteger(svcinfo)) {
            ui.addNotification(null, E('p', _('Error')
                + ' %s: return code = %s'.format('decode_svc_info', svcinfo + ' ')));
            this.disableButtons(true, -1, elems);
        } else {
            btn.enable.disabled  = (svc_en) ? true : false;
            btn.disable.disabled = (svc_en) ? false : true;
            if (!svcinfo.dmn.inited) {
                btn.start.disabled = false;
                btn.restart.disabled = true;
                btn.stop.disabled = true;
            } else {
                btn.start.disabled = true;
                btn.restart.disabled = false;
                btn.stop.disabled = false;
            }
        }
        elem_status.innerHTML = tools.makeStatusString(svcinfo, this.pkg_arch, data.pkg_dict,
                                                       cfg.AUTOUPDATE_ENABLE, data.zap_ver, data.ext_info, 'main');
        let elem_more = elems.status_more || document.getElementById('status_more');
        if (elem_more) elem_more.innerHTML = tools.makeStatusString(svcinfo, this.pkg_arch, data.pkg_dict,
                                                       cfg.AUTOUPDATE_ENABLE, data.zap_ver, data.ext_info, 'more');
        this.updateDebugButton(cfg.DAEMON_LOG_ENABLE == '1', elems);
        this.POLL.running = false;
    },

    serviceActionEx: async function(action, button, args = [ ], hide_modal = false)
    {
        let btn = document.getElementById(button);
        if (btn?.create_args) {
            args = btn.create_args();
        }
        if (action == 'reset') {
            hide_modal = true;
        }
        await this.POLL.stopAndWait();
        this.disableButtons(true, btn);
        try {
            if (action == 'start' || action == 'restart') {
                let apply_exec = tools.checkUnsavedChanges();
                if (apply_exec) {
                    ui.changes.apply(true);  // apply_rollback
                    await new Promise(resolve => setTimeout(resolve, 1000));
                    tools.setDefferedAction(action, null, true);
                    return;
                }
            }
            await tools.serviceActionEx(action, args, false);
            if (hide_modal) {
                ui.hideModal();
            }
        } catch(e) {
        }
    },

    refreshStatus: function()
    {
        this.ext_ts = 0;
        this.POLL.start(150);
    },

    serviceActionExCallback: function(btn, result, error)
    {
        this.refreshStatus();
    },

    createServiceHandlerFn: function(action, btn_name)
    {
        let opt = { keepDisabled: true, callback: this.serviceActionExCallback };
        return tools.createHandlerFnEx(this, 'serviceActionEx', opt, action, btn_name);
    },

    updateDebugButton: function(enabled, elems = { })
    {
        let btn = elems.btn_debug || document.getElementById('btn_debug');
        if (!btn) return;
        btn.textContent = enabled ? _('Turn debug log off') : _('Turn debug log on');
        btn.dataset.enabled = enabled ? '1' : '0';
        let fold = document.getElementById('maint_fold');
        if (enabled && fold && !fold.dataset.shown) { fold.open = true; fold.dataset.shown = '1'; }
    },

    toggleDebugLog: async function(ev)
    {
        let btn = document.getElementById('btn_debug');
        if (tools.checkUnsavedChanges()) {
            ui.addNotification(null, E('p', _('You have unapplied changes')));
            return;
        }
        let enable = (btn.dataset.enabled != '1');
        await this.POLL.stopAndWait();
        return tools.applyOnRouter(tools.safeApplyPath, [ 'debug', enable ? '1' : '0' ]);
    },

    statusPoll: function()
    {
        if (tools.isModalActive()) {
            this.POLL.running = false;
            return;  // not update page when any modal dialog is active
        }
        this.getAppStatus().then(
            L.bind(this.setAppStatus, this)
        );
    },

    dialogRemove: async function(ev)
    {
        ev.target.blur();
        let purge = E('input', { 'type': 'checkbox' });
        let planBox = E('pre', { 'style': 'white-space: pre-wrap; max-height: 40vh; overflow: auto;' }, '...');
        let showPlan = async () => {
            let res = await L.resolveDefault(fs.exec(tools.uninstallPath, [ 'plan' ].concat(purge.checked ? [ 'purge' ] : [ ])), null);
            planBox.textContent = (res && res.code == 0) ? res.stdout.trim() : _('Cannot read what is installed');
        };
        purge.onchange = showPlan;
        let go = async () => {
            let res = await L.resolveDefault(fs.exec(tools.uninstallPath, [ 'start', purge.checked ? 'purge' : 'keep' ]), null);
            if (!res || res.code != 0) {
                ui.hideModal();
                ui.addNotification(null, E('p', ((res && (res.stdout || res.stderr)) || 'ERROR').trim()));
                return;
            }
            ui.showModal(_('Remove zapret2'), [
                E('p', { 'class': 'spinning' }, _('Removing... The zapret2 pages disappear from the menu; the log is %s.').format(tools.uninstallLogFN)),
            ]);
            window.setTimeout(() => { window.location.href = L.url('admin/status/overview'); }, 15000);
        };
        ui.showModal(_('Remove zapret2'), [
            E('p', _('This will be removed:')),
            planBox,
            E('p', {}, E('label', {}, [ purge, ' ', _('Also remove the settings, the config history and the downloaded catalogs') ])),
            E('div', { 'class': 'right' }, [
                E('button', { 'class': btn_style_neutral, 'click': ui.hideModal }, _('Cancel')), ' ',
                E('button', { 'class': btn_style_warning, 'click': ui.createHandlerFn(this, go) }, _('Remove')),
            ]),
        ]);
        return showPlan();
    },

    dialogResetCfg: function(ev)
    {
        if (tools.checkUnsavedChanges()) {
            ui.addNotification(null, E('p', _('You have unapplied changes')));
            return;
        }
        ev.target.blur();

        let reset_base = E('label', [
            E('input', { type: 'checkbox', id: 'cfg_reset_base',  checked: true }),
            ' ', _('Restore all base settings')
        ]);

        let reset_ipset = E('label', [
            E('input', { type: 'checkbox', id: 'cfg_reset_ipset',  checked: true }),
            ' ', _('Restore ipset configs')
        ]);

        let set_autohostlist = E('label', [
            E('input', { type: 'checkbox', id: 'cfg_autohostlist',  checked: true }),
            ' ', _('Set AutoHostList mode')
        ]);

        let erase_autohostlist = E('label', [
            E('input', { type: 'checkbox', id: 'cfg_erase_autohostlist' }),
            ' ', _('Erase AutoHostList (ipset)')
        ]);

        let enable_custom_d = E('label', [
            E('input', { type: 'checkbox', id: 'cfg_enable_custom_d' }),
            ' ', _('Use custom.d scripts')
        ]);

        let strat_list = [ ];
        strat_list.push( E('option', { value: 'strat__skip__' }, [ _('do not change') ] ) );
        for (let id = 0; id < this.nfqws_strat_list.length; id++) {
            let strat = '' + this.nfqws_strat_list[id];
            strat_list.push( E('option', { value: 'strat_' + id }, [ strat ] ) );
        }
        let nfqws_strat = E('label', [
            _('NFQWS2_OPT strategy: '),
            E('select', { id: 'cfg_nfqws_strat' }, strat_list)
        ]);

        let cancel_button = E('button', {
            'click': ui.hideModal,
            'class': btn_style_neutral,
        }, _('Cancel'));

        let resetcfg_btn = E('button', {
            'id': 'resetcfg_btn',
            'name': 'resetcfg_btn',
            'class': btn_style_warning,
        }, _('Reset settings'));
        resetcfg_btn.create_args = () => {
            let opt_flags = '';
            if (document.getElementById('cfg_reset_base').checked == false) {
                opt_flags += '(skip_base)';
            }
            if (document.getElementById('cfg_reset_ipset').checked) {
                opt_flags += '(reset_ipset)';
            }
            if (document.getElementById('cfg_autohostlist').checked) {
                opt_flags += '(set_mode_autohostlist)';
            }
            if (document.getElementById('cfg_erase_autohostlist').checked) {
                opt_flags += '(erase_autohostlist)';
            }
            if (document.getElementById('cfg_enable_custom_d').checked) {
                opt_flags += '(enable_custom_d)';
            }
            let sel_strat = document.getElementById('cfg_nfqws_strat');
            let opt_strat = (sel_strat.value == 'strat__skip__') ? '-' : sel_strat.options[sel_strat.selectedIndex].text;
            opt_flags += '(sync)';
            return [ opt_flags, opt_strat ];
        };
        resetcfg_btn.onclick = this.createServiceHandlerFn('reset', 'resetcfg_btn');

        ui.showModal(_('Reset settings to default'), [
            E('div', { 'class': 'cbi-section' }, [
                reset_base,
                E('br'), E('br'),
                reset_ipset,
                E('br'), E('br'),
                set_autohostlist,
                E('br'), E('br'),
                erase_autohostlist,
                E('br'), E('br'),
                enable_custom_d,
                E('br'), E('br'),
                nfqws_strat,
                E('br'), E('br')
            ]),
            E('div', { 'style': 'display:flex; justify-content:space-between; align-items:center; margin-top:1px;' }, [
                E('div', { 'class': 'left' }, [
                    resetcfg_btn,
                ]),
                E('div', { 'class': 'right' }, [
                    cancel_button,
                ]),
            ]),
        ]);
    },

    load: function()
    {
        return tools.baseLoad(this, (data) => {
            tools.load_feat_env();
            return Promise.all([ this.getAppStatus(), tools.getSafeApplyState(),
                                 L.resolveDefault(fs.exec(tools.safeApplyPath, [ 'saved' ]), null) ]).then(([ st, sa, sv ]) => {
                if (st) {
                    st.safe_apply = sa;
                    st.saved = ((sv && sv.stdout) || '').split('\n').filter(l => l).map(l => l.split('|'));
                }
                return st;
            });
        });
    },

    render: function(data)
    {
        if (!data) {
            return;
        }
        let pkgdict = data.pkg_dict || { };

        let status_string = E('div', {
            'id'   : 'status',
            'name' : 'status',
            'class': 'cbi-section-node',
        });

        let status_more = E('div', { 'id': 'status_more', 'class': 'cbi-section-node' });

        let control = E('div', { 'class': 'cbi-section-node' });
        let maint = E('div', { 'class': 'cbi-section-node' });
        let layout = control;
        function layout_append(title, descr, elems) {
            let vlist = [ tools.btnRow(elems) ];
            for (let i = 0; i < elems.length; i++) {
                vlist.push(E('input', {
                    'id'  : elems[i].id + '_hidden',
                    'type': 'hidden',
                }));
            }
            let elem_name = (elems.length == 1) ? elems[0].id + '_hidden' : null;
            layout.append(
                E('div', { 'class': 'cbi-value' }, [
                    E('label', { 'class': 'cbi-value-title', 'for': elem_name }, descr ? [ title, ' ', tools.tip(descr) ] : title),
                    E('div', { 'class': 'cbi-value-field' }, vlist),
                ])
            );
        }

        let create_btn = function(name, _class, locname) {
            return E('button', {
                'id'   : name,
                'name' : name,
                'class': _class,
            }, locname);
        };

        let btn_start       = create_btn('btn_start',   btn_style_action, _('Start'));
        btn_start.onclick   = this.createServiceHandlerFn('start', 'btn_start');
        let btn_restart     = create_btn('btn_restart', btn_style_action, _('Restart'));
        btn_restart.onclick = this.createServiceHandlerFn('restart', 'btn_restart');
        let btn_stop        = create_btn('btn_stop',    btn_style_warning, _('Stop'));
        btn_stop.onclick    = this.createServiceHandlerFn('stop', 'btn_stop');
        layout_append(_('Service daemons control'), null, [ btn_start, btn_restart, btn_stop ] );

        let btn_enable      = create_btn('btn_enable',  btn_style_success, _('Enable'));
        btn_enable.onclick  = this.createServiceHandlerFn('enable', 'btn_enable');
        let btn_disable     = create_btn('btn_disable', btn_style_warning, _('Disable'));
        btn_disable.onclick = this.createServiceHandlerFn('disable', 'btn_disable');
        layout_append(_('Service autorun control'), null, [ btn_enable, btn_disable ] );

        let btn_update      = create_btn('btn_update', btn_style_action, _('Upgrade…'));
        btn_update.onclick  = ui.createHandlerFn(this, () => {
            updater.openUpdateDialog(this.pkg_arch, this.ext_info ? this.ext_info.BACKUP : null);
        });
        let btn_updlog      = create_btn('btn_updlog', btn_style_neutral, _('Auto update log'));
        btn_updlog.onclick  = ui.createHandlerFn(this, () => { updater.openAutoUpdateLogDialog() });
        layout_append(_('Update of bol-van/zapret2'),
                      _('zapret2 itself, from the releases of github.com/bol-van/zapret2. On: the router looks for a newer release every night and installs it by itself. Off: only the button here.'),
                      [ btn_update, btn_updlog ] );
        control.lastChild.querySelector('.cbi-value-field').appendChild(updater.zapAutoBox());
        control.append(updater.selfRow());

        let sa = data.safe_apply || { };
        let saved = data.saved || [ ];
        let prev = saved.find(f => f[0] == 'prev');
        let mine = saved.filter(f => f[0] == 'saved');
        let run = async (args, question) => {
            if (question && !confirm(question)) return;
            let res = await L.resolveDefault(fs.exec(tools.safeApplyPath, args), null);
            let out = res ? ((res.stdout || '') + (res.stderr || '')).trim() : _('Unable to run safe-apply.sh');
            ui.addNotification(null, E('p', out), (res && res.code == 0) ? 'info' : 'warning');
            if (res && res.code == 0) window.setTimeout(() => location.reload(), 1200);
        };
        let btn_rollback    = create_btn('btn_rollback', btn_style_action, _('Roll back'));
        btn_rollback.dataset.empty = prev ? '0' : '1';
        btn_rollback.disabled = !prev;
        if (!prev) btn_rollback.title = _('Nothing saved yet');
        btn_rollback.onclick = ui.createHandlerFn(this, () => run([ 'rollback' ],
            _('Return to the config saved %s? zapret2 restarts with it.').format(prev ? prev[2] : '')));
        let td = (x, st) => E('td', { 'class': 'td', 'style': st || '' }, x);
        let rows = [ E('tr', { 'class': 'tr' }, [
            td(E('b', _('Previous config'))),
            td(prev ? prev[2] + (sa.history > 1 ? ' ' + _('(%d steps back available)').format(sa.history) : '') : _('none yet')),
            td(tools.btnRow(btn_rollback)) ]) ];
        mine.forEach(f => {
            rows.push(E('tr', { 'class': 'tr' }, [
                td(f[3] || f[1], 'word-break: break-all;'),
                td(f[2]),
                td(tools.btnRow(
                    E('button', { 'class': btn_style_action, 'click': ui.createHandlerFn(this, () => run([ 'restore', f[1] ],
                        _('Restore "%s"? zapret2 restarts with it; the config in use can be rolled back.').format(f[3]))) }, _('Restore')),
                    E('button', { 'class': btn_style_warning, 'click': ui.createHandlerFn(this, () => run([ 'delete', f[1] ],
                        _('Delete the saved config "%s"?').format(f[3]))) }, _('Delete')))),
            ]));
        });
        let in_name = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'maxlength': 40,
                                   'placeholder': _('name, e.g. before autotune') });
        let btn_save = E('button', { 'class': btn_style_positive }, _('Save the current config'));
        btn_save.disabled = mine.length >= 5;
        if (btn_save.disabled) btn_save.title = _('5 configs are saved, delete one first');
        btn_save.onclick = ui.createHandlerFn(this, () => {
            let n = in_name.value.trim();
            if (!/^[A-Za-z0-9 _.,:+()-]{1,40}$/.test(n)) {
                ui.addNotification(null, E('p', _('The name: 1-40 letters, digits, spaces and _.,:+-()')));
                return;
            }
            return run([ 'save', n ]);
        });
        let saved_section = E('div', { 'class': 'cbi-section fade-in' }, [
            E('h3', { }, [ _('Saved configs'), ' ',
                tools.tip(_('Every apply that changes the settings keeps the config it replaced (Previous config). Up to 5 configs can be kept by name: %d of 5 used.').format(mine.length)) ]),
            E('table', { 'class': 'table' }, rows),
            tools.btnRow(in_name, btn_save) ]);

        layout = maint;
        let btn_debug       = create_btn('btn_debug', btn_style_neutral, _('Turn debug log on'));
        btn_debug.onclick   = ui.createHandlerFn(this, this.toggleDebugLog);
        layout_append(_('Debug log'),
                      _('Starts every nfqws2 with --debug (restart). Read it on the Log Viewer page. Leave it off for normal use.'),
                      [ btn_debug ] );

        let btn_reset       = create_btn('btn_reset', btn_style_warning, _('Reset settings'));
        btn_reset.onclick   = L.bind(this.dialogResetCfg, this);
        layout_append(_('Reset settings to default'), null, [ btn_reset ] );

        let btn_remove      = create_btn('btn_remove', btn_style_warning, _('Remove…'));
        btn_remove.onclick  = L.bind(this.dialogRemove, this);
        layout_append(_('Remove zapret2'),
                      _('Stops zapret2 and removes it together with this application. Nothing else on the router is changed.'),
                      [ btn_remove ] );

        let elems = {
            "status": status_string,
            "status_more": status_more,
            "btn_enable": btn_enable,
            "btn_disable": btn_disable,
            "btn_start": btn_start,
            "btn_restart": btn_restart,
            "btn_stop": btn_stop,
            "btn_reset": btn_reset,
            "btn_update": btn_update,
            "btn_updlog": btn_updlog,
            "btn_debug": btn_debug,
            "btn_rollback": btn_rollback,
        };
        this.setAppStatus(data, elems);
        tools.checkPendingApply();

        this.POLL.mode = 1;
        this.POLL.init( L.bind(this.statusPoll, this), 2000, status_string );  // interval 2 sec; not while the browser tab is hidden
        this.POLL.start(500);  // first step after 500 ms

        let zap_ver = (data.zap_ver || '').trim();
        let pkg_ver = (pkgdict[tools.appName] || '').replace(/-r\d+$/, '');
        let page_title = tools.AppName + ' ';
        if (zap_ver) {
            page_title += 'v' + zap_ver;
        } else if (pkg_ver) {
            page_title += 'v' + pkg_ver;
        } else {
            page_title += _('unknown version');
        }

        let url1 = 'https://github.com/bol-van/zapret2';
        let url2 = 'https://github.com/remittor/zapret-openwrt';

        let fold = (id, summary, content) => { let d = tools.fold(summary, content); d.id = id; return d; };
        return E([
            E('h2', { 'class': 'fade-in' }, page_title),
            E('div', { 'class': 'cbi-section fade-in' }, [
                status_string,
                fold('status_fold', _('Details'), [ status_more,
                E('div', { 'class': 'cbi-section-descr fade-in' }, [
                E('a', { 'href': url1, 'target': '_blank' }, 'bol-van/zapret2'), ' · ',
                E('a', { 'href': url2, 'target': '_blank' }, 'remittor/zapret-openwrt') ]) ]),
            ]),
            E('div', { 'class': 'cbi-section fade-in' }, control),
            saved_section,
            E('div', { 'class': 'cbi-section fade-in' }, fold('maint_fold', _('Maintenance'), [ maint ])),
        ]);
    },

    handleSave     : null,
    handleSaveApply: null,
    handleReset    : null,
});
