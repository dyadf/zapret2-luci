'use strict';
'require form';
'require fs';
'require uci';
'require ui';
'require view';
'require view.zapret2.tools as tools';

document.head.appendChild(E('link', {
    rel: 'stylesheet',
    href: L.resource('view/zapret2/styles.css')
}));

let tipHtml = function(short, long) {
    let a = String(long).replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    return (short ? short + ' ' : '') + '<span title="' + a + '" style="' + tools.TIP_STYLE + '">ⓘ</span>';
};

return view.extend({
    svc_info: null,

    load: function()
    {
        return tools.baseLoad(this, (data) => {
            tools.load_feat_env();
            return Promise.all([
                L.resolveDefault(fs.exec(tools.customdPath, [ 'list' ]), null),
                L.resolveDefault(fs.exec(tools.hostlistExtPath, [ 'status' ]), null),
                L.resolveDefault(fs.exec(tools.devicesPath, [ 'hosts' ]), null),
                L.resolveDefault(fs.exec(tools.podkopKillPath, [ 'status' ]), null),
                L.resolveDefault(fs.exec(tools.statusInfoPath, [ 'dns-platform' ]), null),
            ]).then(([ res, hl, dv, pk, platform ]) => {
                data.dnsPlatform = platform && platform.code == 0 ? (platform.stdout || '').trim() : '';
                data.pkill = ((pk && pk.code == 0 && pk.stdout) || '').split(String.fromCharCode(10)).filter(l => l).map(l => l.split('|'));
                data.hosts = ((dv && dv.code == 0 && dv.stdout) || '').split('\n')
                    .filter(l => l.startsWith('host|')).map(l => l.split('|'))
                    .map(f => ({ mac: f[1], name: f[2], ip4: f[3] ? f[3].split(',') : [], ip6: f[4] ? f[4].split(',') : [], seen: f[5] == '1' }));
                data.customd = (res && res.code == 0) ? res.stdout : null;
                data.hlext = (hl && hl.code == 0) ? tools.parseStatusInfo(hl.stdout) : null;
                if (data.hlext && hl.stdout) {
                    data.hlext.sources = hl.stdout.split('\n').filter(l => l.startsWith('SRC='))
                        .map(l => l.substring(4).split('|'));
                }
                return data;
            });
        });
    },

    render: function(data)
    {
        if (!data) {
            return;
        }
        this.svc_info = data.svc_info;
        tools.execDefferedAction(this.svc_info);
        tools.checkPendingApply();

        let m, s, o, tabname;

        m = new form.Map(tools.appName, tools.AppName + ' - ' + _('Settings'));

        s = m.section(form.NamedSection, 'config');
        s.anonymous = true;
        s.addremove = false;

        let rx = (re, msg) => function(section_id, value) {
            let v = (value == null) ? '' : ('' + value).trim();
            return (v === '' || re.test(v)) ? true : msg;
        };
        let vMark  = rx(/^0x[0-9a-fA-F]{1,8}$/, _('A mark like 0x40000000'));
        let vPorts = rx(/^[0-9]{1,5}(-[0-9]{1,5})?(,[0-9]{1,5}(-[0-9]{1,5})?)*$/, _('Ports and ranges, e.g. 80,443,50000-50099'));
        let vCron  = rx(/^[0-9*\/,-]+( [0-9*\/,-]+){4}$/, _('Five cron fields, e.g. 30 3 * * *'));

        let add_delim = function(sec, tab, url = null) {
            let o = sec.taboption(tab, form.DummyValue, '_hr_' + tab);
            o.rawhtml = true;
            o.default = '<hr style="width: 620px; height: 1px; margin: 1px 0 1px; border-top: 1px solid;">';
            if (url) {
                o.default += '<br/>' + _('Help') + ': <a target=_blank href=%s>%s</a>'.format(url, url);
            }
        };

        tabname = 'main_settings';
        s.tab(tabname, _('Main settings'));

        o = s.taboption(tabname, form.ListValue, 'FWTYPE', _('FWTYPE'));
        o.value('nftables', 'nftables');

        o = s.taboption(tabname, form.Flag, 'POSTNAT', _('POSTNAT'));
        o.rmempty = false;
        o.default = 1;

        o = s.taboption(tabname, form.ListValue, 'FLOWOFFLOAD', _('FLOWOFFLOAD'));
        o.value('donttouch', 'donttouch');
        o.value('none',      'none');
        o.value('software',  'software');
        o.value('hardware',  'hardware');

        o = s.taboption(tabname, form.Flag, 'INIT_APPLY_FW', _('INIT_APPLY_FW'));
        o.rmempty = false;
        o.default = 1;

        o = s.taboption(tabname, form.Flag, 'DISABLE_IPV4', _('DISABLE_IPV4'));
        o.rmempty = false;
        o.default = 0;

        o = s.taboption(tabname, form.Flag, 'DISABLE_IPV6', _('DISABLE_IPV6'));
        o.rmempty = false;
        o.default = 1;

        let pkl = data.pkill || [ ];
        if (pkl.some(f => f[0] == 'kill')) {
            let pv = k => pkl.find(f => f[0] == k) || [ ];
            let parts = [ _('Names taken from the Podkop settings: %d.').format(+pv('names')[1] || 0) ];
            if (pv('stopped').length)
                parts.push(_('Connections stopped since zapret2 started: %d (QUIC: %d).').format(+pv('stopped')[1] || 0, +pv('stopped')[2] || 0));
            let top = pkl.filter(f => f[0] == 'name').slice(0, 5).map(f => f[1].replace(/[^A-Za-z0-9._-]/g, '') + ' ' + (+f[2] || 0));
            if (top.length) parts.push(_('Most often: %s.').format(top.join(', ')));
            if (pv('proxy')[1] == 'stopped') parts.push('<b style="color:#c00">' + _('sing-box is not running: these names do not open at all until Podkop is back.') + '</b>');
            let bad = pkl.filter(f => f[0] == 'failed').length;
            if (bad) parts.push('<span style="color:#c00">' + _('Lists that could not be read: %d (they are tried again every day).').format(bad) + '</span>');
            o = s.taboption(tabname, form.Flag, 'PODKOP_KILL', _('Podkop kill switch'),
                tipHtml(parts.join(' '), _('The names Podkop sends through its proxy must never leave the router any other way. A device that reaches such a name at its real address (its own DNS in the browser, an address remembered from before, Podkop stopped) has the connection ended at the first packet that carries the name: a reset to the device, nothing goes out - neither directly nor through the zapret2 bypass. HTTPS and QUIC on port 443, by the name in the request; plain HTTP, requests with a hidden name (ECH) and devices excluded from zapret2 are not covered. The connections of the proxy itself and of the router are left alone.')));
            o.rmempty = false;
            o.default = 0;
        }

        o = s.taboption(tabname, form.Flag, 'FILTER_TTL_EXPIRED_ICMP', 'FILTER_TTL_EXPIRED_ICMP');
        o.rmempty = false;
        o.default = 1;

        o = s.taboption(tabname, form.Value, 'WS_USER', _('WS_USER'));
        o.rmempty  = false;
        o.validate = rx(/^[A-Za-z_][A-Za-z0-9_.-]{0,31}$/, _('A user name of the router, e.g. nobody'));

        o = s.taboption(tabname, form.Flag, 'DAEMON_LOG_ENABLE', _('DAEMON_LOG_ENABLE'));
        o.rmempty = false;
        o.default = 0;
        o.description = _('Per-daemon debug logs. Requires a zapret2 build with daemon log support.');

        let current_size = uci.get(tools.appName, 'config', 'DAEMON_LOG_SIZE_MAX') || '0';
        let has_valid_value = false;
        let size_list = [ 500, 1000, 1500, 2000, 2500, 3000, 4000, 5000, 7000 ];
        if (current_size && current_size != '0') {
            current_size = parseInt(current_size, 10);
            if (!isNaN(current_size) && current_size > 0) {
                has_valid_value = true;
                if (!size_list.includes(current_size)) {
                    size_list.push(current_size);
                    size_list.sort((a, b) => a - b);
                }
            }
        }
        o = s.taboption(tabname, form.ListValue, 'DAEMON_LOG_SIZE_MAX', _('DAEMON_LOG_SIZE_MAX'));
        o.rmempty = false;
        if (!has_valid_value) {
            o.value('', '');
            o.default = '';
        }
        for (let idx = 0; idx < size_list.length; idx++) {
            let fsize = size_list[idx];
            o.value('' + fsize, fsize + ' KB');
            if (has_valid_value && fsize === current_size) {
                o.default = '' + fsize;
            }
        }
        o.validate = function(section_id, value) {
            if (!value || value === '') {
                return _('Please select maximum log size');
            }
            return true;
        };

        if (data.dnsPlatform == 'stock' || data.dnsPlatform == 'lite') {
            s.tab('dns', 'DNS');
            const dns = s.taboption('dns', form.DummyValue, '_encrypted_dns');
            dns.render = function() {
                const panel = E('div', { 'class': 'z2-dns', 'aria-label': _('Encrypted DNS') });
                if (data.dnsPlatform == 'lite') {
                    panel.textContent = _('Install luci-app-zapret2-tools to configure encrypted DNS.');
                    return Promise.resolve(panel);
                }
                let loaded = false;
                const mount = async () => {
                    if (loaded || !tools.shown(panel)) return;
                    loaded = true;
                    panel.textContent = _('Loading DNS settings…');
                    try {
                        const picker = await L.require('view.zapret2.encrypted_dns');
                        await picker.open(null, panel);
                    } catch (e) {
                        loaded = false;
                        panel.textContent = e.message;
                    }
                };
                tools.onShow(panel, mount);
                requestAnimationFrame(mount);
                return Promise.resolve(panel);
            };
        }

        tabname = 'nfqws_params';
        s.tab(tabname, _('NFQWS2 options'));

        let add_param = function(sec, tab, param, locname = null, rows = 10, multiline = false) {
            if (!locname)
                locname = param;
            let btn = sec.taboption(tab, form.Button, '_' + param + '_btn', locname);
            btn.inputtitle = _('Edit');
            btn.inputstyle = 'edit btn';
            let val = sec.taboption(tab, form.TextValue, '_' + param);
            val.readonly = true;
            val.rows = rows + 5;
            val.wrap = false;
            val.cfgvalue = function(section_id) {
                let value = uci.get(tools.appName, section_id, param);
                if (value == null) {
                    return "";
                }
                value = value.trim();
                if (multiline == 2) {
                    value = value.replace(/\n  --/g, "\n--");
                    value = value.replace(/\n --/g, "\n--");
                    value = value.replace(/ --/g, "\n--");
                }
                return value;
            };
            val.validate = function(section_id, value) {
                return true;
            };
            let desc = locname;
            if (multiline == 2) {
                desc += '<br/>' + _('Manual') + ': <a target=_blank href=%s>%s</a>'.format(
                            tools.nfqws_opt_url, tools.nfqws_opt_url);
            }
            btn.onclick = () => new tools.longstrEditDialog({
                cfgsec: 'config',
                cfgparam: param,
                title: param,
                desc: desc,
                rows: rows,
                multiline: multiline,
            }).show();
            return btn;
        };

        o = s.taboption(tabname, form.Flag, 'NFQWS2_ENABLE', _('NFQWS2_ENABLE'));
        o.rmempty = false;
        o.default = 1;

        let PORT_KEYS = [ 'NFQWS2_PORTS_TCP', 'NFQWS2_PORTS_UDP', 'NFQWS2_PORTS_TCP_KEEPALIVE', 'NFQWS2_PORTS_UDP_KEEPALIVE' ];
        let manualGet = function(section_id) {
            let m = (uci.get(tools.appName, section_id, 'NFQWS2_MANUAL') || '').split(/\s+/).filter(x => x && x != 'none');
            if (uci.get(tools.appName, section_id, 'NFQWS2_PORTS_SYNC') == '0')
                PORT_KEYS.forEach(k => { if (!m.includes(k)) m.push(k); });
            return m;
        };
        let manualPut = function(section_id, m) {
            let v = m.length ? m.join(' ') : 'none';
            if ((uci.get(tools.appName, section_id, 'NFQWS2_MANUAL') || '') != v)
                uci.set(tools.appName, section_id, 'NFQWS2_MANUAL', v);
            if (uci.get(tools.appName, section_id, 'NFQWS2_PORTS_SYNC') == '0')
                uci.set(tools.appName, section_id, 'NFQWS2_PORTS_SYNC', '1');
        };
        let autoField = function(name, validate, empty, tip) {
            let o = s.taboption(tabname, form.Value, name, name, tip || null);
            o.rmempty  = true;
            o.optional = true;
            if (typeof(validate) == 'string') o.datatype = validate;
            else o.validate = validate;
            let sel = null;
            o.cfgvalue = function(section_id) {
                return (uci.get(tools.appName, section_id, name) || '').trim();
            };
            o.renderWidget = function(section_id, option_index, cfgvalue) {
                let node = form.Value.prototype.renderWidget.apply(this, arguments);
                let inp = node.querySelector('input');
                let auto = !manualGet(section_id).includes(name);
                let was = cfgvalue == null ? '' : '' + cfgvalue;
                sel = E('select', { 'class': 'cbi-input-select', 'style': 'width: auto; min-width: 0; flex: 0 0 auto;' }, [
                    E('option', { 'value': 'auto' }, _('Automatic')),
                    E('option', { 'value': 'hand' }, _('By hand'))
                ]);
                sel.value = auto ? 'auto' : 'hand';
                let paint = function() {
                    if (!inp) return;
                    inp.readOnly = (sel.value == 'auto');
                    inp.style.opacity = inp.readOnly ? '.6' : '';
                };
                sel.addEventListener('change', function() {
                    if (inp && sel.value == 'auto') {
                        inp.value = was;
                        inp.dispatchEvent(new Event('change', { bubbles: true }));
                    }
                    paint();
                    if (inp && sel.value == 'hand') inp.focus();
                });
                paint();
                if (inp) {
                    inp.style.width = '100%';
                    inp.style.maxWidth = 'none';
                    inp.style.boxSizing = 'border-box';
                }
                node.style.maxWidth = '40em';
                node.style.flex = '1 1 12em';
                node.style.minWidth = '0';
                return E('div', { 'style': 'display: flex; flex-wrap: wrap; gap: .5em; align-items: center;' }, [ sel, node ]);
            };
            o.formvalue = function(section_id) {
                if (sel && sel.value == 'auto') return '';
                return form.Value.prototype.formvalue.apply(this, arguments);
            };
            o.forcewrite = true;
            o.write = function(section_id, value) {
                let m = manualGet(section_id);
                if (!m.includes(name)) m.push(name);
                manualPut(section_id, m);
                value = ('' + value).trim();
                if ((uci.get(tools.appName, section_id, name) || '').trim() != value)
                    uci.set(tools.appName, section_id, name, value);
            };
            o.remove = function(section_id) {
                let m = manualGet(section_id);
                if (!m.includes(name)) return;
                manualPut(section_id, m.filter(k => k != name));
                if (empty != null) uci.set(tools.appName, section_id, name, empty);
            };
            return o;
        };

        autoField('DESYNC_MARK', vMark, null,
            tipHtml('', _('Automatic: 0x40000000; another free bit when a firewall table or a routing rule of other software on the router already uses that one.')));
        autoField('DESYNC_MARK_POSTNAT', vMark, null);
        autoField('FILTER_MARK', rx(/^0x[0-9a-fA-F]{1,8}(\/0x[0-9a-fA-F]{1,8})?$/, _('A mark like 0x10000000, optionally /mask')), "\t");

        autoField('NFQWS2_PORTS_TCP', vPorts, null, tipHtml('', _('On every apply NFQWS2_PORTS_TCP / NFQWS2_PORTS_UDP are set to the ports the profiles of NFQWS2_OPT filter on (--filter-tcp= / --filter-udp=): a profile on a port that is not intercepted never sees a packet, an intercepted port no profile uses only costs CPU. A protocol whose profile has no port filter is left as it is.')));
        autoField('NFQWS2_PORTS_UDP', vPorts, null);
        autoField('NFQWS2_TCP_PKT_OUT', 'uinteger', null,
            tipHtml('', _('How many first packets of a connection nfqws2 gets. Automatic: 20 out / 3 in for TCP and 5 / 3 for UDP, more when a profile of NFQWS2_OPT names a later packet (--out-range / --in-range up to 200) and 10 incoming for TCP when the automatic host list or an --in-range needs the answers.')));
        autoField('NFQWS2_TCP_PKT_IN', 'uinteger', null);
        autoField('NFQWS2_UDP_PKT_OUT', 'uinteger', null);
        autoField('NFQWS2_UDP_PKT_IN', 'uinteger', null);

        let vKeep = function(section_id, value) { return (value == null || value == '' || value == '0') ? true : vPorts.call(this, section_id, value); };
        autoField('NFQWS2_PORTS_TCP_KEEPALIVE', vKeep, null, tipHtml('', _('The ports where nfqws2 gets every packet of a connection (NFQWS2_PORTS_*_KEEPALIVE) follow as well: only the ports of a profile that acts past the first packets - HTTP requests (every request of a keep-alive connection carries its Host) or an --out-range that reaches past the limit. None = 0: every packet costs CPU.')));
        autoField('NFQWS2_PORTS_UDP_KEEPALIVE', vKeep, null);

        add_delim(s, tabname, tools.nfqws_opt_url);
        o = add_param(s, tabname, 'NFQWS2_OPT', null, 21, 2);
        o.onclick = () => new tools.strategyEditDialog({
            tools: tools,
            cfgsec: 'config',
            cfgparam: 'NFQWS2_OPT',
            title: 'NFQWS2_OPT',
            desc: _('One option per line is fine. "Insert..." adds templates; "Check" runs nfqws2 with these options without touching traffic.') +
                  '<br/>' + _('Manual') + ': <a target=_blank href=%s>%s</a>'.format(tools.nfqws_opt_url, tools.nfqws_opt_url),
            rows: 18,
        }).show();

        tabname = 'autohostlist_tab';
        s.tab(tabname, _('AutoHostList'));

        o = s.taboption(tabname, form.Flag, 'MODE_FILTER', _('Use AutoHostList mode'));
        o.rmempty = false;
        o.default = '0';
        o.validate = function(section_id, value) { return true; };
        o.load = function(section_id) {
            return uci.load(tools.appName).then(L.bind(function() {
                var v = uci.get(tools.appName, section_id, 'MODE_FILTER');
                return (v === 'autohostlist') ? '1' : '0';
            }, this));
        };
        o.write = function(section_id, value) {
            return uci.set(tools.appName, section_id, 'MODE_FILTER', value === '1' ? 'autohostlist' : 'hostlist');
        };

        o = s.taboption(tabname, form.Value, 'AUTOHOSTLIST_INCOMING_MAXSEQ', _('INCOMING_MAXSEQ'));
        o.rmempty     = false;
        o.datatype    = 'uinteger';

        o = s.taboption(tabname, form.Value, 'AUTOHOSTLIST_RETRANS_MAXSEQ', _('RETRANS_MAXSEQ'));
        o.rmempty     = false;
        o.datatype    = 'uinteger';

        o = s.taboption(tabname, form.Value, 'AUTOHOSTLIST_RETRANS_RESET', _('RETRANS_RESET'));
        o.rmempty     = false;
        o.datatype    = 'uinteger';

        o = s.taboption(tabname, form.Value, 'AUTOHOSTLIST_RETRANS_THRESHOLD', _('RETRANS_THRESHOLD'));
        o.rmempty     = false;
        o.datatype    = 'uinteger';

        o = s.taboption(tabname, form.Value, 'AUTOHOSTLIST_FAIL_THRESHOLD', _('FAIL_THRESHOLD'));
        o.rmempty     = false;
        o.datatype    = 'uinteger';

        o = s.taboption(tabname, form.Value, 'AUTOHOSTLIST_FAIL_TIME', _('FAIL_TIME'));
        o.rmempty     = false;
        o.datatype    = 'uinteger';

        o = s.taboption(tabname, form.Value, 'AUTOHOSTLIST_UDP_IN', _('UDP_IN'));
        o.rmempty     = false;
        o.datatype    = 'uinteger';

        o = s.taboption(tabname, form.Value, 'AUTOHOSTLIST_UDP_OUT', _('UDP_OUT'));
        o.rmempty     = false;
        o.datatype    = 'uinteger';

        o = s.taboption(tabname, form.Button, '_auto_host_btn', _('Auto host list entries'));
        o.inputtitle = _('Edit');
        o.inputstyle = 'edit btn';
        o.description = tools.autoHostListFN;
        o.onclick = () => new tools.fileEditDialog({
            file: tools.autoHostListFN,
            title: _('Auto host list'),
            desc: '',
            rows: 15,
        }).show();

        o = s.taboption(tabname, form.Flag, 'AUTOHOSTLIST_DEBUGLOG', _('DEBUGLOG'));
        o.rmempty     = false;
        o.default     = 0;

        o = s.taboption(tabname, form.Button, '_auto_host_debug_btn', _('Auto host debug list entries'));
        o.inputtitle = _('Edit');
        o.inputstyle = 'edit btn';
        o.description = tools.autoHostListDbgFN;
        o.onclick = () => new tools.fileEditDialog({
            file: tools.autoHostListDbgFN,
            title: _('Auto host debug list'),
            desc: '',
            rows: 15,
        }).show();

        tabname = 'hostlist_tab';
        s.tab(tabname, _('Host lists'));

        o = s.taboption(tabname, form.Button, '_google_entries_btn', _('Google hostname entries'));
        o.inputtitle = _('Edit');
        o.inputstyle = 'edit btn';
        o.description = tools.hostsGoogleFN;
        o.onclick = () => new tools.fileEditDialog({
            file: tools.hostsGoogleFN,
            title: _('Google hostname entries'),
            desc: _('One hostname per line.<br />Examples:'),
            aux: '<code>youtube.com<br />googlevideo.com</code>',
            rows: 15,
        }).show();

        o = s.taboption(tabname, form.Button, '_user_entries_btn', _('User hostname entries <HOSTLIST>'));
        o.inputtitle = _('Edit');
        o.inputstyle = 'edit btn';
        o.description = tools.hostsUserFN;
        o.onclick = () => new tools.fileEditDialog({
            file: tools.hostsUserFN,
            title: _('User entries'),
            desc: _('One hostname per line; subdomains are included (<code>^domain</code> = that name only). zapret2 1.0.7+: <code>!domain</code> takes a domain out of this list (e.g. <code>com</code> and <code>!vk.com</code>).<br />Examples:'),
            aux: '<code>domain.net<br />sub.domain.com<br />facebook.com</code>',
            rows: 15,
        }).show();

        o = s.taboption(tabname, form.Button, '_user_excluded_entries_btn', _('User excluded hostname entries'));
        o.inputtitle = _('Edit');
        o.inputstyle = 'edit btn';
        o.description = tools.hostsUserExcludeFN;
        o.onclick = () => new tools.fileEditDialog({
            file: tools.hostsUserExcludeFN,
            title: _('User excluded entries'),
            desc: _('One hostname per line.<br />Examples:'),
            aux: '<code>domain.net<br />sub.domain.com<br />gosuslugi.ru</code>',
            rows: 15,
        }).show();

        add_delim(s, tabname);

        o = s.taboption(tabname, form.Button, '_ip_exclude_filter_btn', _('Excluded IP entries'));
        o.inputtitle = _('Edit');
        o.inputstyle = 'edit btn';
        o.description = tools.iplstExcludeFN;
        o.onclick = () => new tools.fileEditDialog({
            file: tools.iplstExcludeFN,
            title: _('Excluded IP filter'),
            desc: _('One IP address or subnet per line (no regular expressions).<br />Examples:'),
            aux: '<code>128.199.0.0/16<br />34.217.90.52<br />162.13.190.77</code>',
            rows: 15,
        }).show();

        o = s.taboption(tabname, form.Button, '_user_ip_filter_btn', _('User IP entries'));
        o.inputtitle = _('Edit');
        o.inputstyle = 'edit btn';
        o.description = tools.iplstUserFN;
        o.onclick = () => new tools.fileEditDialog({
            file: tools.iplstUserFN,
            title: _('User IP filter'),
            desc: _('One IP address or subnet per line (no regular expressions).<br />Examples:'),
            aux: '<code>128.199.0.0/16<br />34.217.90.52<br />162.13.190.77</code>',
            rows: 15,
        }).show();

        o = s.taboption(tabname, form.Button, '_user_excluded_ip_filter_btn', _('User excluded IP entries'));
        o.inputtitle = _('Edit');
        o.inputstyle = 'edit btn';
        o.description = tools.iplstUserExcludeFN;
        o.onclick = () => new tools.fileEditDialog({
            file: tools.iplstUserExcludeFN,
            title: _('User excluded IP filter'),
            desc: _('One IP address or subnet per line (no regular expressions).<br />Examples:'),
            aux: '<code>128.199.0.0/16<br />34.217.90.52<br />162.13.190.77</code>',
            rows: 15,
        }).show();

        add_delim(s, tabname);

        for (let num = 1; num <= tools.custFileMax; num++) {
            let fn = tools.custFileTemplate.format(num.toString());
            let name = _('Custom file #%d').format(num);
            o = s.taboption(tabname, form.Button, '_cust_file%d_btn'.format(num), name);
            o.inputtitle = _('Edit');
            o.inputstyle = 'edit btn';
            o.description = fn;
            o.onclick = () => new tools.fileEditDialog({ file: fn, title: name, rows: 15}).show();
        }

        add_delim(s, tabname);

        o = s.taboption(tabname, form.DummyValue, '_hlext_hdr');
        o.rawhtml = true;
        o.default = '<b>' + _('External host lists') + '</b> ' +
            tipHtml('', _('The lists below are downloaded, cleaned up and merged into one hostlist: %s. Plain domains, hosts files (0.0.0.0 domain), AdGuard/adblock rules (||domain^), wildcards and URLs are understood; IPs, comments and broken lines are dropped, subdomains of listed domains are folded. A source that fails keeps its previous entries. nfqws2 picks up a changed file by itself.').format(tools.hostsExtFN)) +
            '<br/>' + _('Use it in a profile of NFQWS2_OPT with') + ' <code>--hostlist=' + tools.hostsExtFN + '</code>';

        o = s.taboption(tabname, form.DynamicList, 'HOSTLIST_EXT_URL', _('List URLs'));
        o.placeholder = 'https://example.com/list.txt';
        o.validate = function(section_id, value) {
            if (!value) return true;
            return /^https?:\/\/[A-Za-z0-9.-]+(:[0-9]+)?(\/[A-Za-z0-9._~%\/?=&+,;:@!*()-]*)?$/.test(value)
                ? true : _('Expecting an http:// or https:// URL without spaces or quotes');
        };

        o = s.taboption(tabname, form.Flag, 'HOSTLIST_EXT_ENABLE', _('Update automatically'));
        o.rmempty = false;
        o.default = '0';

        o = s.taboption(tabname, form.ListValue, 'HOSTLIST_EXT_SCHEDULE', _('Schedule'));
        o.value('0 4 * * *',   _('Every day at 04:00'));
        o.value('0 */6 * * *', _('Every 6 hours'));
        o.value('0 */12 * * *', _('Every 12 hours'));
        o.value('0 4 * * 1',   _('Every Monday at 04:00'));
        o.default = '0 4 * * *';
        o.rmempty = false;
        o.depends('HOSTLIST_EXT_ENABLE', '1');

        o = s.taboption(tabname, form.Value, 'HOSTLIST_EXT_CRONTAB', _('Custom cron expression'));
        o.rmempty = true;
        o.placeholder = '30 3 * * *';
        o.validate = vCron;
        o.depends('HOSTLIST_EXT_ENABLE', '1');

        o = s.taboption(tabname, form.DummyValue, '_hlext_status', _('State'));
        o.rawhtml = true;
        o.cfgvalue = function() {
            let h = data.hlext;
            if (!h) return _('unknown');
            let out = _('%s entries in the file').format(h.FILE_ENTRIES || 0);
            if (h.LAST) out += ', ' + _('last update %s').format(h.LAST);
            (h.sources || []).forEach(f => {
                let ok = f[1] == 'ok';
                out += '<br/>' + (ok ? '&#10004; ' : '&#9888; ') + '<code>' + (f[3] || '').replace(/</g, '&lt;') +
                       '</code> &mdash; ' + (ok ? _('%s domains').format(f[2]) : (f[1] || '').replace(/</g, '&lt;'));
            });
            return out;
        };

        o = s.taboption(tabname, form.Button, '_hlext_update_btn', _('Update now'));
        o.inputtitle = _('Update now');
        o.inputstyle = 'apply';
        o.onclick = ui.createHandlerFn(this, async () => {
            if (tools.checkUnsavedChanges()) {
                ui.addNotification(null, E('p', _('Save & Apply the URLs first')));
                return;
            }
            let logArea = E('textarea', { 'readonly': true, 'rows': 16, 'wrap': 'off',
                                          'style': 'width:100% !important; font-family: monospace;' });
            ui.showModal(_('External host lists'), [
                logArea,
                E('div', { 'class': 'right' }, E('button', { 'class': 'btn', 'click': () => location.reload() }, _('Close'))),
            ]);
            await tools.execAndRead({
                cmd: [ tools.hostlistExtPath, 'update' ],
                log: '/tmp/zapret2.d/hostlist_ext.log',
                logArea: logArea,
                callback: (rc, txt) => {
                    if (rc != 0 && rc < 500) logArea.value += '\n' + _('Some sources failed, see above.') + '\n';
                },
                ctx: this,
            });
        });

        o = s.taboption(tabname, form.Button, '_hlext_show_btn', _('Merged list'));
        o.inputtitle = _('Show');
        o.inputstyle = 'edit btn';
        o.description = tools.hostsExtFN;
        o.onclick = ui.createHandlerFn(this, async () => {
            let txt = await L.resolveDefault(fs.read_direct(tools.hostsExtFN), '');
            let lines = txt ? txt.split('\n') : [ ];
            let shown = lines.slice(0, 2000).join('\n');
            ui.showModal(_('Merged external host list'), [
                E('p', _('%d entries').format(txt ? lines.filter(l => l).length : 0) +
                    (lines.length > 2000 ? ' — ' + _('the first 2000 are shown') : '')),
                E('textarea', { 'readonly': true, 'rows': 20, 'wrap': 'off',
                                'style': 'width:100% !important; font-family: monospace;' }, shown),
                E('div', { 'class': 'right' }, E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Dismiss'))),
            ]);
        });

        tabname = 'devices_tab';
        s.tab(tabname, _('Devices'));

        let rxMac = /^([0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}$/;
        let devNorm = v => rxMac.test(v) ? v.toLowerCase().replace(/-/g, ':') : v;
        let devValidate = function(section_id, value) {
            if (!value) return true;
            return /^(\d{1,3}\.){3}\d{1,3}(\/\d{1,2})?$/.test(value) || rxMac.test(value) ||
                   /^[0-9a-fA-F:]*:[0-9a-fA-F:]*(\/\d{1,3})?$/.test(value) ||
                   _('An IPv4/IPv6 address or subnet, or a MAC address (aa:bb:cc:dd:ee:ff)');
        };
        let devLabel = h => {
            let ip = h.ip4.concat(h.ip6.slice(0, 1)).join(', ') + (h.ip6.length > 1 ? ' +' + (h.ip6.length - 1) : '');
            let priv = (parseInt(h.mac.substring(0, 2), 16) & 2) ? ', ' + _('private MAC') : '';
            return (h.name || _('no name')) + ' — ' + (ip ? ip + ' · ' : '') + h.mac + priv +
                   (h.seen ? '' : ' (' + _('not on the network now') + ')');
        };
        let devPick = _('Pick the device from the list: it shows the name, the addresses and the MAC address the router sees, and the MAC is what is kept - it covers both the IPv4 and every IPv6 address of the device, whatever address it gets. Phones use a private MAC address for each Wi-Fi network: pick them from this list, not from the address their settings show. An IP address or a subnet (192.168.1.64/28) can be typed as well.');

        o = s.taboption(tabname, form.DummyValue, '_dev_modes', _('Mode of each device'));
        o.renderWidget = function() {
            let hosts = data.hosts || [ ];
            let name = (e, brief) => { let h = hosts.find(x => x.mac == e); return h ? (brief ? (h.name || h.mac) + (h.ip4.length ? ' (' + h.ip4[0] + ')' : '') : devLabel(h)) : e; };
            let table = E('div', { }), strats = [ ], modes = [ ];
            let mk = (label, cls, fn, title) => E('button', { 'class': cls, 'title': title || '', 'click': ui.createHandlerFn(this, fn) }, label);
            let norm = v => (v || '').trim().split(/\s+/).filter(w => w).join(' ');
            let mono = 'font-family: monospace; font-size: .85em; word-break: break-all;';
            let ownOf = e => { let f = modes.find(x => x[0] == 'own' && x[1] == e); return f ? f.slice(3).join('|') : ''; };
            let modeOf = e => { let f = modes.find(x => x[1] == e); return f ? f[0] : 'default'; };
            let brief = st => { let t = st.split(' ').filter(w => w != '--payload=tls_client_hello' && w != '--payload=quic_initial').map(w => w.replace(/^--lua-desync=/, '')).join(' '); return t.length > 72 ? t.substring(0, 70) + '…' : t; };
            let short = h => (h.name || h.mac) + (h.ip4.length ? ' (' + h.ip4[0] + ')' : '');
            let KINDS = [ [ 'google', _('Google profile') ], [ 'tls', _('General TLS profile') ], [ 'quic', _('QUIC profile') ] ];
            let kindTitle = k => (KINDS.find(x => x[0] == k) || [ k, k ])[1];
            let parseSpec = sp => {
                let v = { };
                sp = (sp || '').trim();
                if (!sp) return v;
                if (/^--/.test(sp)) { v.tls = norm(sp); return v; }
                sp.split(';').forEach(p => { let i = p.indexOf('='); if (i > 0) v[p.substring(0, i)] = norm(p.substring(i + 1)); });
                return v;
            };
            let specText = sp => { let v = parseSpec(sp); return KINDS.filter(k => v[k[0]]).map(k => (k[0] == 'tls' ? 'TLS' : k[0] == 'quic' ? 'QUIC' : 'Google') + ': ' + brief(v[k[0]])).join(' · '); };
            let kindsHere = () => KINDS.map(k => k[0]).filter(k => k == 'tls' || strats.some(f => f[0] == 'curp' && f[1] == k));
            let SRCS = [ [ 'autotune', _('Autotune') ], [ 'catalog', _('Strategy catalogs') ], [ 'blockcheck', 'Blockcheck' ] ];
            let choices = (kind, from) => strats.filter(f => f[0] == 'found' && f[5] == kind && f[1] == from).map(f => {
                let st = norm(f.slice(6).join('|'));
                return { st: st, label: brief(st) + ' · ' + f[2] + ' · ' + _('%d ms').format(+f[3]) + (+f[4] ? ' ✓' : '') };
            });
            let openDev = (entry) => {
                let was = modeOf(entry), wasOwn = ownOf(entry);
                let vals = parseSpec(wasOwn), kinds = kindsHere();
                let mode = E('select', { 'class': 'cbi-input-select', 'style': 'width: auto' }, [
                    E('option', { 'value': 'own' }, _('its own strategy')), E('option', { 'value': 'exclude' }, _('without bypass')), E('option', { 'value': 'default' }, _('like the others')) ]);
                mode.value = was == 'default' ? 'own' : was;
                let prof = E('select', { 'class': 'cbi-input-select', 'style': 'width: auto' }, kinds.map(k => E('option', { 'value': k }, kindTitle(k))));
                let pick = E('select', { 'class': 'cbi-input-select', 'style': 'max-width: 100%' });
                let area = E('textarea', { 'class': 'cbi-input-textarea', 'rows': 4, 'wrap': 'off', 'spellcheck': 'false',
                    'style': 'width: 100% !important; font-family: monospace; margin-top: .4em;' });
                let total = E('textarea', { 'class': 'cbi-input-textarea', 'rows': 6, 'wrap': 'off', 'readonly': true, 'style': 'width: 100% !important; font-family: monospace; margin-top: .2em;' });
                let spec = () => kinds.filter(k => vals[k]).map(k => k + '=' + vals[k]).join(';');
                let ptimer = null;
                let preview = () => {
                    window.clearTimeout(ptimer);
                    ptimer = window.setTimeout(async () => {
                        let sp = spec();
                        if (!sp) { total.value = _('Every profile like the others: nothing of its own.'); return; }
                        let r = await L.resolveDefault(fs.exec(tools.devicesPath, [ 'preview', sp ]), null);
                        if (sp != spec()) return;
                        total.value = (r && r.code == 0) ? (r.stdout || '').trim().split('\n').map(l => l.replace(/ --/g, '\n  --')).join('\n\n') : ((r && (r.stdout || r.stderr)) || '').trim();
                    }, 300);
                };
                let from = 'autotune', list = [ ];
                let srcBox = E('span', { 'style': 'display: inline-flex; gap: 0; white-space: nowrap;' });
                let fillPick = () => {
                    let k = prof.value, t = norm(area.value);
                    let has = SRCS.filter(x => x[0] != 'blockcheck' || choices(k, x[0]).length);
                    if (!has.some(x => x[0] == from)) from = 'autotune';
                    while (srcBox.firstChild) srcBox.removeChild(srcBox.firstChild);
                    has.forEach((x, i) => {
                        let bt = E('button', { 'class': x[0] == from ? tools.BTN.positive : tools.BTN.neutral, 'aria-pressed': x[0] == from ? 'true' : 'false',
                            'style': 'margin: 0; padding: .15em .7em; border-radius: ' + (i == 0 ? '.4em 0 0 .4em' : (i == has.length - 1 ? '0 .4em .4em 0' : '0')) }, x[1]);
                        bt.onclick = (ev) => { ev.preventDefault(); if (from != x[0]) { from = x[0]; fillPick(); } };
                        srcBox.appendChild(bt);
                    });
                    list = choices(k, from);
                    while (pick.firstChild) pick.removeChild(pick.firstChild);
                    pick.appendChild(E('option', { 'value': '-' }, _('like the others')));
                    list.forEach((c, i) => pick.appendChild(E('option', { 'value': '' + i, 'title': c.st }, c.label)));
                    pick.appendChild(E('option', { 'value': '' }, _('changed by hand')));
                    let i = list.findIndex(c => c.st == t);
                    pick.value = !t ? '-' : i < 0 ? '' : '' + i;
                };
                let loadProf = () => {
                    let k = prof.value, t = vals[k] || '';
                    from = SRCS.map(x => x[0]).find(x => choices(k, x).some(c => c.st == t)) || from;
                    area.value = t.replace(/ --/g, '\n--');
                    area.placeholder = k == 'quic' ? '--payload=quic_initial\n--lua-desync=...' : '--payload=tls_client_hello\n--lua-desync=...';
                    fillPick();
                };
                let store = () => { vals[prof.value] = norm(area.value); fillPick(); preview(); };
                prof.addEventListener('change', loadProf);
                pick.addEventListener('change', () => {
                    if (pick.value == '') return;
                    area.value = pick.value == '-' ? '' : list[+pick.value].st.replace(/ --/g, '\n--');
                    store();
                });
                area.addEventListener('input', store);
                let hint = E('select', { 'class': 'cbi-input-select', 'style': 'max-width: 100%' }, [ E('option', { 'value': '' }, _('Insert...')) ].concat(
                    tools.nfqwsHints.filter(g => g.group != 'Filters').map(g => E('optgroup', { 'label': g.group }, g.items.map(it =>
                        E('option', { 'value': it[0], 'title': it[1] }, it[0] + '  —  ' + it[1]))))));
                hint.addEventListener('change', () => {
                    if (!hint.value) return;
                    let s = area.selectionStart, e = area.selectionEnd, before = area.value.substring(0, s);
                    let sep = (before.length && !/\n$/.test(before)) ? '\n' : '';
                    area.value = before + sep + hint.value + area.value.substring(e);
                    area.selectionStart = area.selectionEnd = s + sep.length + hint.value.length;
                    hint.value = '';
                    area.focus();
                    store();
                });
                let out = E('pre', { 'style': 'display: none; white-space: pre-wrap; max-height: 160px; overflow: auto;' });
                let say = (m, bad) => { out.textContent = m; out.style.color = bad ? '#c00' : ''; out.style.display = ''; out.scrollTop = out.scrollHeight; };
                let fail = m => say(m, true);
                let bad = s => /["`$\\;]/.test(s) || s.split(' ').some(w => !/^--(lua-desync|payload|in-range|out-range)=./.test(w)) || !s.split(' ').some(w => /^--lua-desync=./.test(w));
                let own = () => {
                    let k = kinds.find(k => vals[k] && bad(vals[k]));
                    if (k) { fail(kindTitle(k) + ': ' + _('A strategy of a device is nfqws2 actions only: --payload=, --lua-desync=, --in-range=, --out-range=, at least one --lua-desync. The filters are those of the general TLS profile.')); return null; }
                    let sp = spec();
                    if (!sp) { fail(_('Pick a strategy for at least one profile, or the mode "like the others".')); return null; }
                    return sp;
                };
                let check = mk(_('Check'), tools.BTN.action, async () => {
                    let s = vals[prof.value];
                    if (!s) return fail(_('Pick a strategy or type one.'));
                    if (bad(s)) { own(); return; }
                    say(_('Checking with nfqws2...'));
                    let r = await tools.checkNfqwsOpt(s.replace(/ --/g, '\n--'));
                    say(r.text, !r.ok);
                }, _('Runs nfqws2 with these options without touching traffic'));
                let ownBox = E('div', { 'style': 'margin-top: .6em;' }, [ tools.btnRow(prof, pick), area, E('div', { 'style': 'margin-top: .4em;' }, tools.btnRow(hint, check)),
                    E('div', { 'style': 'margin-top: .8em;' }, [ E('b', { }, _('What the device gets')), total ]) ]);
                let sync = () => { let own = mode.value == 'own'; ownBox.style.display = own ? '' : 'none'; srcBox.style.display = own ? 'inline-flex' : 'none'; };
                mode.addEventListener('change', sync); sync();
                prof.value = kinds.find(k => vals[k]) || kinds[0];
                loadProf(); preview();
                let apply = mk(_('Apply'), tools.BTN.positive, async () => {
                    let m = mode.value, s = '';
                    if (m == 'own') { s = own(); if (s == null) return; }
                    if (m == was && s == kinds.filter(k => parseSpec(wasOwn)[k]).map(k => k + '=' + parseSpec(wasOwn)[k]).join(';')) return ui.hideModal();
                    if ((m == 'own' || was == 'own') && !confirm(_('A running zapret2 restarts with the new profiles of the devices (a few seconds without bypass for everybody). Go on?'))) return;
                    let r = await L.resolveDefault(fs.exec(tools.devicesPath, [ 'set', entry, m ].concat(s ? [ s ] : [ ])), null);
                    if (!r || r.code != 0) return fail(((r && (r.stdout || r.stderr)) || _('The router did not answer.')).trim());
                    ui.hideModal();
                    return refresh();
                });
                ui.showModal(name(entry, true), [
                    E('div', { 'class': 'cbi-section' }, [ tools.btnRow(mode, srcBox), ownBox, out ]),
                    E('div', { 'class': 'right' }, [ E('button', { 'class': tools.BTN.neutral, 'click': ui.hideModal }, _('Dismiss')), ' ', apply ]),
                ], 'cbi-modal');
            };
            let show = (txt) => {
                modes = (txt || '').split('\n').map(l => l.split('|')).filter(f => f[0] == 'exclude' || f[0] == 'own');
                while (table.firstChild) table.removeChild(table.firstChild);
                if (!modes.length) return;
                table.appendChild(E('table', { 'class': 'table', 'style': 'margin-bottom: .6em;' }, modes.map(f => E('tr', { 'class': 'tr' }, [
                    E('td', { 'class': 'td' }, name(f[1], true)),
                    E('td', { 'class': 'td', 'title': f[0] == 'own' ? f.slice(3).join('|') : '' }, f[0] == 'own' ? E('span', { 'style': mono }, specText(f.slice(3).join('|'))) : _('without bypass')),
                    E('td', { 'class': 'td', 'style': 'text-align: right;' }, E('button', { 'class': tools.BTN.neutral, 'click': ev => { ev.preventDefault(); openDev(f[1]); } }, _('Set up'))),
                ]))));
            };
            let refresh = () => Promise.all([
                L.resolveDefault(fs.exec(tools.devicesPath, [ 'status' ]), null),
                L.resolveDefault(fs.exec(tools.devicesPath, [ 'strats' ]), null),
            ]).then(r => {
                strats = ((r[1] && r[1].stdout) || '').split('\n').map(l => l.split('|')).filter(f => f[0] == 'cur' || f[0] == 'curp' || f[0] == 'found');
                show((r[0] && r[0].stdout) || '');
            });
            let dev = E('select', { 'class': 'cbi-input-select' }, hosts.map(h => E('option', { 'value': h.mac, 'title': devLabel(h) }, short(h))).concat([ E('option', { 'value': '' }, _('another address...')) ]));
            let addr = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': '192.168.1.50', 'style': 'display: none' });
            dev.addEventListener('change', () => { addr.style.display = dev.value ? 'none' : ''; });
            addr.style.display = dev.value ? 'none' : '';
            let setup = E('button', { 'class': tools.BTN.action, 'click': ev => {
                ev.preventDefault();
                let e = (dev.value || addr.value || '').trim();
                if (!e) { ui.addNotification(null, E('p', { }, _('Pick a device or type its address.'))); return; }
                if (devValidate(null, e) !== true) { ui.addNotification(null, E('p', { }, _('An IPv4/IPv6 address or subnet, or a MAC address (aa:bb:cc:dd:ee:ff)'))); return; }
                openDev(devNorm(e));
            } }, _('Set up'));
            refresh();
            return E('div', { }, [
                table,
                tools.btnRow(dev, addr, setup),
                E('div', { 'class': 'cbi-value-description' }, [ _('Applied at once; up to 4 different strategies.'), ' ',
                    tools.tip(_('Without bypass: zapret2 does not touch the device (a TV box or a console the bypass breaks, a computer with its own VPN). Its own strategy: for a device that needs another strategy than the rest (a smart TV, a phone) - a strategy can be set for the Google, the general TLS and the QUIC profile, each one optional: its connections to the same sites as everybody else\'s get it instead of the general one; a profile left like the others stays as it is. The router marks the device\'s packets (one mark per strategy, so 4 different strategies at most; any number of devices can share one) and puts a profile per strategy into the config zapret2 reads - NFQWS2_OPT on this page does not show these profiles. A new strategy is checked by nfqws2 first: one it refuses leaves everything as it was.') + '\n\n' + devPick + '\n\n' +
                    _('The rules are a firewall table of their own (inet zapret2_luci_dev): the firmware and zapret2 are not changed, so it works the same on stock OpenWrt and on GL.iNet firmware. With flow offloading the first packets of a connection are still seen, which is what the rules need.')) ]) ]);
        };

        o = s.taboption(tabname, form.DummyValue, '_dev_pause', _('Leave a device alone for a while'));
        o.renderWidget = function() {
            let hosts = data.hosts || [ ];
            let sel = E('select', { 'class': 'cbi-input-select' }, hosts.map(h => E('option', { 'value': h.mac }, devLabel(h))));
            let mins = E('select', { 'class': 'cbi-input-select', 'style': 'width: auto; min-width: 8em;' },
                [ 15, 30, 60, 120 ].map(m => E('option', { 'value': m }, _('%d minutes').format(m))));
            mins.value = '30';
            let list = E('div', { });
            let name = (e) => { let h = hosts.find(x => x.mac == e); return h ? devLabel(h) : e; };
            let run = (args) => fs.exec(tools.devicesPath, args).then(r => {
                if (!r || r.code != 0) ui.addNotification(null, E('p', { }, ((r && (r.stdout || r.stderr)) || _('The router did not answer.')).trim()));
                return refresh();
            });
            let refresh = () => L.resolveDefault(fs.exec(tools.devicesPath, [ 'status' ]), null).then(r => {
                let ps = ((r && r.stdout) || '').split('\n').filter(l => l.startsWith('pause|')).map(l => l.split('|'));
                while (list.firstChild) list.removeChild(list.firstChild);
                ps.forEach(f => list.appendChild(E('div', { 'style': 'margin: .4em 0;' }, [
                    E('span', { }, name(f[1]) + ' — ' + _('%d min left').format(Math.max(1, Math.ceil(+f[3] / 60)))), ' ',
                    E('button', { 'class': tools.BTN.action, 'click': ui.createHandlerFn(this, () => run([ 'resume', f[1] ])) }, _('Handle again now')) ])));
            });
            refresh();
            let b = E('button', { 'class': tools.BTN.action, 'click': ui.createHandlerFn(this, () => run([ 'pause', sel.value, '' + mins.value ])) }, _('Leave alone'));
            if (!hosts.length) { b.disabled = true; b.title = _('The router reported no devices'); }
            return E('div', { }, [
                tools.btnRow(sel, mins, b),
                list,
                E('div', { 'class': 'cbi-value-description' }, [ _('Taken back by itself after that time.'), ' ',
                    tools.tip(_('zapret2 does not touch the device for that time and takes it back by itself - to see whether a problem on that device comes from the bypass, without switching zapret2 off for everybody. Applied at once, nothing is saved to the settings.')) ]) ]);
        };

        tabname = 'custom_d_tab';
        s.tab(tabname, 'custom.d');

        o = s.taboption(tabname, form.Flag, 'DISABLE_CUSTOM', _('Use custom.d scripts'));
        o.rmempty = false;
        o.default = '0';
        o.validate = function(section_id, value) { return true; };
        o.load = function(section_id) {
            return uci.load(tools.appName).then(L.bind(function() {
                var v = uci.get(tools.appName, section_id, 'DISABLE_CUSTOM');
                return (v === '1') ? '0' : '1';
            }, this));
        };
        o.write = function(section_id, value) {
            return uci.set(tools.appName, section_id, 'DISABLE_CUSTOM', value === '1' ? '0' : '1');
        };

        add_delim(s, tabname);

        if (data.customd != null) {
            const PRESETS = [
                [ '50-stun4all',      _('Voice and video calls (STUN)'),
                  _('Telegram, WhatsApp, Discord, Google Meet calls: the STUN packets every such call starts with, on any port.') ],
                [ '50-discord-media', _('Discord voice channels'),
                  _('The first packet of a Discord voice connection (UDP 50000-50099, 19294-19344).') ],
                [ '50-quic4all',      _('QUIC on any port'),
                  _('Games and applications that use QUIC on other ports than 443.') ],
                [ '50-wg4all',        _('WireGuard handshakes'),
                  _('WireGuard and WARP connections on any port: the handshake packet the provider recognises them by.') ],
            ];
            let state = { };
            data.customd.trim().split('\n').map(l => l.split('|')).filter(f => f.length >= 3).forEach(f => { state[f[0]] = f[1]; });
            let avail = PRESETS.filter(p => p[0] in state);
            if (avail.length) {
                o = s.taboption(tabname, form.DummyValue, '_customd_presets', _('Voice and games'));
                o.renderWidget = function() {
                    let sw = async (name, on) => {
                        if (tools.checkUnsavedChanges()) {
                            ui.addNotification(null, E('p', _('You have unapplied changes')));
                            return;
                        }
                        ui.showModal(_('Voice and games'), [ E('p', { 'class': 'spinning' }, _('Applying, the service restarts...')) ]);
                        let res = await L.resolveDefault(fs.exec(tools.customdPath, [ 'preset', on ? 'on' : 'off', name ]), { code: 1, stdout: 'ERROR' });
                        ui.hideModal();
                        ui.addNotification(null, E('pre', { 'style': 'white-space: pre-wrap;' }, ((res.stdout || '') + (res.stderr || '')).trim()),
                                           res.code == 0 ? 'info' : null);
                        if (res.code == 0) window.setTimeout(() => location.reload(), 800);
                    };
                    return E('div', { 'style': 'width: 100%;' }, [
                        E('table', { 'class': 'table' }, avail.map(p => E('tr', { 'class': 'tr' }, [
                            E('td', { 'class': 'td', 'style': 'white-space: nowrap;' }, [ E('b', p[1]) ]),
                            E('td', { 'class': 'td' }, [ p[2], state[p[0]] != 'off' ? E('b', ' - ' + (state[p[0]] == 'modified' ? _('enabled, edited locally') : _('enabled'))) : '' ]),
                            E('td', { 'class': 'td', 'style': 'white-space: nowrap;' }, tools.btnRow(E('button', {
                                'class': state[p[0]] == 'off' ? tools.BTN.action : tools.BTN.negative,
                                'click': ui.createHandlerFn(this, () => sw(p[0], state[p[0]] == 'off')),
                            }, state[p[0]] == 'off' ? _('Enable') : _('Disable')))),
                        ]))),
                        tools.fold(_('How these switches work'), E('div', { 'class': 'cbi-value-description' },
                            _('Each switch is a custom.d script of zapret2 with its own nfqws2 that takes only those packets, whatever port they use; the general profiles are not changed. Enabling one switches "Use custom.d scripts" on and restarts the service. A call that still fails is usually blocked by IP address, which no strategy changes.'))),
                    ]);
                };
                add_delim(s, tabname);
            }
        }

        if (data.customd != null) {
            let examples = data.customd.trim().split('\n').map(l => l.split('|')).filter(f => f.length >= 3);
            let enabled = examples.filter(f => f[1] != 'off').length;
            let toggle = async (name, state) => {
                let args = (state == 'off') ? [ 'enable', name ] : [ 'disable', name ];
                if (state == 'modified') {
                    if (!confirm(_('This copy was edited. Remove it anyway?'))) return;
                    args.push('-f');
                }
                let res = await fs.exec(tools.customdPath, args);
                ui.addNotification(null, E('p', ((res.stdout || '') + (res.stderr || '')).trim()),
                                   res.code == 0 ? 'info' : null);
                if (res.code == 0) {
                    window.setTimeout(() => location.reload(), 800);
                }
            };
            let show = async (name) => {
                let res = await fs.exec(tools.customdPath, [ 'show', name ]);
                ui.showModal(name, [
                    E('pre', { 'style': 'max-height: 60vh; overflow: auto; white-space: pre-wrap;' }, res.stdout || ''),
                    E('div', { 'class': 'right' }, E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Dismiss'))),
                ]);
            };
            o = s.taboption(tabname, form.DummyValue, '_customd_examples');
            o.renderWidget = function() {
                let rows = examples.map(f => {
                    let name = f[0], state = f[1], descr = f.slice(2).join('|');
                    let status = (state == 'modified') ? E('b', _('enabled, edited locally')) :
                                 (state == 'on') ? E('b', _('enabled')) : '';
                    return E('tr', { 'class': 'tr' }, [
                        E('td', { 'class': 'td', 'style': 'white-space: nowrap; font-family: monospace;' }, name),
                        E('td', { 'class': 'td' }, [ status, status ? ' — ' : '', descr ]),
                        E('td', { 'class': 'td', 'style': 'white-space: nowrap;' }, tools.btnRow(
                            E('button', { 'class': tools.BTN.neutral, 'click': ui.createHandlerFn(this, () => show(name)) }, _('Show')),
                            E('button', {
                                'class': (state == 'off') ? tools.BTN.action : tools.BTN.negative,
                                'click': ui.createHandlerFn(this, () => toggle(name, state)),
                            }, (state == 'off') ? _('Enable') : _('Disable')))),
                    ]);
                });
                return E('details', { 'style': 'width: 100%;' }, [
                    E('summary', { 'style': 'cursor: pointer; font-weight: bold;' },
                        _('Upstream examples') + ' (' + examples.length + (enabled ? ', ' + _('%d enabled').format(enabled) : '') + ')'),
                    E('div', { 'class': 'cbi-value-description', 'style': 'margin: .5em 0;' },
                        _('Enabling copies the example from init.d/custom.d.examples.linux into custom.d; it takes effect after a restart of the service with "Use custom.d scripts" switched on. Most examples read their options from the config file (see their text).')),
                    E('table', { 'class': 'table' }, rows),
                ]);
            };
            add_delim(s, tabname);
        }

        for (let i = 0; i < tools.customdPrefixList.length; i++) {
            let num = tools.customdPrefixList[i];
            let fn = tools.customdFileFormat.format(num.toString());
            let name = _('custom.d script #%d').format(num);
            o = s.taboption(tabname, form.Button, '_customd_file%d_btn'.format(num), name);
            o.inputtitle = _('Edit');
            o.inputstyle = 'edit btn';
            o.description = fn;
            let desc = '';
            if (num == tools.discord_num) {
                desc = _('Example') + ': ';
                for (let k = 0; k < tools.discord_url.length; k++) {
                    let url = tools.discord_url[k];
                    if (k > 0) desc += ' <br> ';
                    const filename = url.substring(url.lastIndexOf("/") + 1).split("?")[0];
                    desc += '<a target=_blank href=' + url + '>' + filename + '</a>';
                }
            }
            o.onclick = () => new tools.fileEditDialog({ file: fn, title: name, desc: desc, rows: 15}).show();
        }

        let map_promise = m.render();
        map_promise.then(node => node.classList.add('fade-in'));
        return map_promise;
    },

    handleSaveApply: function(ev, mode)
    {
        let before = Object.fromEntries(uci.sections('zapret2').map(s => [s['.name'], { ...s }]));
        return this.handleSave(ev).then(async () => {
            if (tools.checkUnsavedChanges()) {
                let pending = await uci.changes();
                let rows = pending && pending.zapret2;
                let apply = () => {
                    ui.changes.apply(mode == '0');
                    tools.setDefferedAction('auto');
                };
                if (!Array.isArray(rows) || !rows.length) return apply();
                let preview = rows.map(([op, section, option, value]) => {
                    let old = before[section]?.[option];
                    let hide = /key|password|token|secret/i.test(option || '');
                    return section + '.' + (option || '') + '  ' + (hide ? '•••' :
                        String(old ?? '—') + ' → ' + (op == 'delete' ? '—' : String(value ?? op)));
                });
                ui.showModal(_('Review changes'), [
                    E('pre', {style:'white-space:pre-wrap;overflow-wrap:anywhere;max-height:50vh;overflow:auto'},preview.join(String.fromCharCode(10))),
                    tools.btnRow(E('button',{class:tools.BTN.neutral,click:()=>ui.hideModal()},_('Cancel')),
                        E('button',{class:tools.BTN.action,click:()=>{ui.hideModal(); apply();}},_('Apply')))
                ]);
            } else {
                tools.serviceActionEx('auto');
            }
        });
    },
});
