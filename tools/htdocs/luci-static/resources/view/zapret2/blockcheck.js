'use strict';
'require fs';
'require ui';
'require baseclass';
'require view.zapret2.tools as tools';
'require view.zapret2.atui as atui';

const btn_style_action  = tools.BTN.action;
const btn_style_warning = tools.BTN.negative;

const AT = atui.viewDef('blockcheck');

return baseclass.extend({
    viewDef: function()
    {
        return {
            POLL: new tools.POLLER( { } ),

            readRun:        AT.readRun,
            fold:           AT.fold,
            renderResults:  AT.renderResults,
            applyStrategy:  AT.applyStrategy,

            load: function()
            {
                return tools.baseLoad(this, (data) => {
                    tools.load_feat_env();
                    return Promise.all([
                        L.resolveDefault(fs.exec(tools.blockcheckPath, [ 'status' ]), null),
                        L.resolveDefault(fs.exec(tools.autotunePath, [ 'status', 'blockcheck' ]), null),
                        tools.loadPrefs('blockcheck'),
                        L.resolveDefault(fs.exec(tools.autotunePath, [ 'actions' ]), null),
                    ]).then(([ res, at, prefs, act ]) => {
                        this.inuse = { };
                        ((act && act.stdout) || '').split('\n').forEach(l => { let i = l.indexOf('|'); if (i > 0) this.inuse[l.substring(0, i)] = 1; });
                        data.bc_state = (res && res.stdout) ? res.stdout.trim() : '';
                        data.at_state = (at && at.stdout) ? at.stdout.trim() : '';
                        data.prefs = prefs;
                        return data;
                    });
                });
            },

            fast: function()
            {
                return this.sel_method.value == 'fast';
            },

            extractSummary: function(log)
            {
                let pos = log.lastIndexOf('* SUMMARY');
                if (pos < 0) {
                    let found = [ ], cur = null;
                    log.split('\n').forEach(l => {
                        l = l.replace(/^\[[^\]]*\] /, '');
                        if (/^- curl_test\S* ipv[46] /.test(l)) cur = l.substring(2);
                        else if (cur && /!!!!! AVAILABLE !!!!!/.test(l)) { found.push(cur); cur = null; }
                        else if (/UNAVAILABLE/.test(l)) cur = null;
                    });
                    return found.length ? '* SUMMARY (' + _('found before the abort') + ')\n' + Array.from(new Set(found)).join('\n') : '';
                }
                let tail = log.substring(pos);
                let end = tail.search(/^### /m);
                return (end > 0 ? tail.substring(0, end) : tail).trim();
            },

            universal: function(log)
            {
                let hdr = log.match(/^### .* blockcheck: (.*?) \| level=/m);
                let all = hdr ? hdr[1].split(/[\s,]+/).filter(d => d).map(d => d.replace(/\/.*$/, '')) : [ ];
                if (all.length < 2) return null;
                let sum = this.extractSummary(log);
                if (!sum) return null;
                let tests = { };
                sum.split('\n').forEach(l => {
                    let m = l.match(/^(\S+) (ipv[46]) (\S+) : (.*)$/);
                    if (!m) return;
                    let key = m[1] + ' ' + m[2];
                    let t = tests[key] || (tests[key] = { open: new Set(), strat: new Map() });
                    let dom = m[3].replace(/\/.*$/, '');
                    if (/working without bypass/.test(m[4])) { t.open.add(dom); return; }
                    if (/not working|test aborted/.test(m[4])) return;
                    let s = m[4].replace(/^\S*nfqws2 /, '').trim();
                    if (!t.strat.has(s)) t.strat.set(s, new Set());
                    t.strat.get(s).add(dom);
                });
                let out = [ ];
                Object.keys(tests).forEach(key => {
                    let t = tests[key];
                    let doms = all.filter(d => !t.open.has(d));
                    if (doms.length < 2) return;
                    let list = Array.from(t.strat.entries()).map(([ s, ds ], i) => ({ s: s, n: doms.filter(d => ds.has(d)).length, i: i, miss: doms.filter(d => !ds.has(d)) }))
                                    .filter(e => e.n > 0)
                                    .sort((a, b) => (b.n - a.n) || (a.i - b.i));
                    out.push({ test: key, total: doms.length, open: Array.from(t.open), list: list });
                });
                return out;
            },

            renderUniversal: function(log)
            {
                let u = this.universal(log);
                if (!u || !u.length) {
                    this.univBox.replaceChildren(E('em', {}, _('Needs a finished run over at least two blocked domains.')));
                    return;
                }
                let out = [ ];
                u.forEach(t => {
                    let quic = /http3|quic/i.test(t.test);
                    let prof = quic ? [ 'quic' ] : [ 'tls', 'google' ];
                    let sel = E('select', { 'class': 'cbi-input-select' }, prof.filter(p => !this.inuse || (p in this.inuse)).map(p =>
                        E('option', { 'value': p }, { tls: _('general TLS profile'), google: _('Google profile'), quic: _('QUIC profile') }[p])));
                    let http = /^curl_test_http /.test(t.test);
                    let trs = [ E('tr', { 'class': 'tr table-titles' }, [
                        E('th', { 'class': 'th' }, _('Domains')), E('th', { 'class': 'th' }, _('Strategy')),
                        E('th', { 'class': 'th' }, _('Does not work for')), E('th', { 'class': 'th' }, '') ]) ];
                    t.list.slice(0, 15).forEach(e => {
                        trs.push(E('tr', { 'class': 'tr' }, [
                            E('td', { 'class': 'td', 'style': (e.n == t.total) ? 'color:#2ea256;font-weight:bold' : '' }, e.n + ' / ' + t.total),
                            E('td', { 'class': 'td', 'style': 'font-family: monospace; font-size: 0.85em; word-break: break-all;' }, e.s),
                            E('td', { 'class': 'td', 'style': 'word-break: break-all;' }, e.miss.join(', ') || '-'),
                            E('td', { 'class': 'td' }, (http || !sel.options.length) ? '' :
                                E('button', { 'class': (e.n == t.total) ? tools.BTN.positive : btn_style_action,
                                              'click': ui.createHandlerFn(this, () => tools.applyStrategy(sel.value, e.s)) }, _('Apply'))),
                        ]));
                    });
                    out.push(E('h4', {}, t.test));
                    if (t.open.length) out.push(E('p', {}, _('Open without bypass, not counted: %s').format(t.open.join(', '))));
                    if (!t.list.length || t.list[0].n < t.total) {
                        out.push(E('p', { 'style': 'color:#c60' }, _('No strategy worked for every domain; the closest ones are listed. Different strategies per domain need separate profiles with hostlists.')));
                    }
                    if (!http && sel.options.length) out.push(E('p', {}, [ _('Apply replaces the actions of') + ' ', sel ]));
                    out.push(E('table', { 'class': 'table' }, trs));
                });
                this.univBox.replaceChildren(...out);
            },

            setState: function(txt)
            {
                let state, stage = '';
                if (this.fast()) {
                    state = (txt.match(/^state: (.*)$/m) || [ '', 'never run' ])[1];
                    stage = (txt.match(/^stage: (.*)$/m) || [ '', '' ])[1];
                    let files = (txt.match(/^files: (.*)$/m) || [ '', '' ])[1];
                    if (files) this.files = files;
                } else {
                    state = txt.replace(/^state: /, '');
                }
                let running = state.startsWith('running');
                this.running = running;
                this.stateLine.textContent = state + (stage ? ' — ' + stage : '');
                this.btn_start.disabled = running || state == 'busy';
                this.btn_abort.disabled = !running;
                this.sel_method.disabled = running;
                return running || state == 'busy';
            },

            poll: async function()
            {
                let fast = this.fast();
                let res = fast ? await L.resolveDefault(fs.exec(tools.autotunePath, [ 'status', 'blockcheck' ]), null)
                               : await L.resolveDefault(fs.exec(tools.blockcheckPath, [ 'status' ]), null);
                let running = this.setState((res && res.stdout) ? res.stdout.trim() : '');
                if (!fast && !running) {
                    let log = await L.resolveDefault(fs.read_direct(tools.bcLogFN), '');
                    if (log != this.lastLog) {
                        this.showLog(log, null);
                        let sum = this.extractSummary(log);
                        let pre = (log || '').split('\n').filter(l => /^### (not tested|YouTube video servers added|YouTube cache:|tested:|nothing left|the check without zapret2)/.test(l)).join('\n');
                        this.summaryBox.textContent = (pre ? pre + '\n\n' : '') + (sum || _('(appears when the run has finished)'));
                        this.renderUniversal(log || '');
                    }
                } else {
                    if (!fast) this.summaryBox.textContent = _('(appears when the run has finished)');
                    await this.fillLog();
                }
                if (fast) await this.renderResults();
                if (!running) {
                    this.POLL.stop();
                }
            },

            fillLog: async function()
            {
                if (!tools.shown(this.logArea)) return;
                if (this.fast()) return this.showLog(await this.readRun('.log'), null);
                if (!this.running) return;      /* the whole log came with the summary */
                let r = await L.resolveDefault(fs.exec(tools.uiHelperPath, [ 'tail', tools.bcLogFN, String(tools.LOG_TAIL) ]), null);
                let s = (r && r.code == 0 && r.stdout) ? r.stdout : '';
                let nl = s.indexOf('\n');
                let total = (nl >= 0) ? (parseInt(s.slice(0, nl), 10) || 0) : 0;
                let log = (nl >= 0) ? s.slice(nl + 1) : '';
                this.showLog(log, (total > tools.LOG_TAIL)
                    ? _('... %d earlier lines are not shown here, "Download log" saves the whole file ...').format(total - tools.LOG_TAIL) + '\n' + log : log);
            },

            showLog: function(log, tail)
            {
                if (log == this.lastLog) return;
                this.lastLog = log;
                let atEnd = this.logArea.scrollTop + this.logArea.clientHeight >= this.logArea.scrollHeight - 20;
                this.logArea.value = (tail != null) ? tail : tools.tailLines(log);
                if (atEnd) this.logArea.scrollTop = this.logArea.scrollHeight;
            },

            showMethod: function()
            {
                let fast = this.fast();
                this.bc2Only.forEach(el => { el.style.display = fast ? 'none' : ''; });
                this.fastOnly.forEach(el => { el.style.display = fast ? '' : 'none'; });
                this.lastLog = null;
                this.lastRes = null;
                this.files = null;
                this.logArea.value = '';
                this.resBox.replaceChildren(E('em', _('No results yet.')));
                this.poll();
            },

            start: async function()
            {
                let domains = this.in_domains.value.trim().replace(/[\s;]+/g, ',').replace(/^,+|,+$/g, '');
                if (!domains) {
                    ui.addNotification(null, E('p', _('Enter at least one domain')));
                    return;
                }
                let protos = [ 'http', 'tls12', 'tls13', 'quic' ].filter(p => this['cb_' + p].checked);
                if (!protos.length) {
                    ui.addNotification(null, E('p', _('Select at least one protocol')));
                    return;
                }
                let res;
                if (this.fast()) {
                    let tls = protos.includes('tls13') || protos.includes('tls12');
                    let quic = protos.includes('quic');
                    if (!tls && !quic) {
                        ui.addNotification(null, E('p', _('The fast method checks HTTPS (TLS) and QUIC. For plain HTTP choose the blockcheck2 method.')));
                        return;
                    }
                    let hosts = Array.from(new Set(domains.split(',').map(d => d.replace(/\/.*$/, '')).filter(d => d)));
                    if (hosts.length > 24) {
                        ui.addNotification(null, E('p', _('At most 24 domains')));
                        return;
                    }
                    if (!confirm(_('Every strategy blockcheck2 would test is measured on all your domains at once, in isolated test instances; zapret2 keeps working for the network. Start?'))) {
                        return;
                    }
                    let profiles = [ ];
                    if (tls) profiles.push('tls');
                    if (quic) profiles.push('quic');
                    let rep = Math.min(5, +this.sel_rep.value || 1);
                    res = await fs.exec(tools.autotunePath, [ 'start', profiles.join(','), tls ? hosts.join(',') : '-', '-', quic ? hosts.join(',') : '-',
                                                              (this.sel_level.value == 'veryquick') ? 'quick' : this.sel_level.value, '' + rep, this.sel_max.value, '1', 'blockcheck', '-', 'fast', 'blockcheck', '', profiles.map(p => p + ':' + this['sel_conf_' + p].value).join(',') ]);
                } else {
                    if (!confirm(_('blockcheck2 runs isolated next to the running zapret2: its test connections are hidden from the service, which keeps working for the network. Start?'))) {
                        return;
                    }
                    res = await fs.exec(tools.blockcheckPath, [ 'start', domains, this.sel_level.value, protos.join(','), this.sel_ipv.value,
                                                                this.sel_rep.value, this.sel_cmt.value, this.sel_max.value, this.sel_par.value,
                                                                this.sel_pad.value, this.sel_pace.value ]);
                }
                let out = ((res.stdout || '') + (res.stderr || '')).trim();
                if (res.code != 0) {
                    ui.addNotification(null, E('p', out));
                    return;
                }
                this.lastLog = null;
                this.lastRes = null;
                this.POLL.start(1000);
            },

            abort: async function()
            {
                this.stateLine.textContent = _('aborting...');
                let res = await fs.exec(this.fast() ? tools.autotunePath : tools.blockcheckPath, [ 'abort' ]);
                ui.addNotification(null, E('pre', ((res.stdout || '') + (res.stderr || '')).trim()), 'info');
                this.poll();
            },

            render: function(data)
            {
                let node = this.renderPage(data);
                if (node) {
                    tools.bindPrefs('blockcheck', data.prefs || { }, {
                        domains: this.in_domains, method: this.sel_method, level: this.sel_level, ipv: this.sel_ipv, repeats: this.sel_rep, confirm_tls: this.sel_conf_tls, confirm_quic: this.sel_conf_quic,
                        curl_time: this.sel_cmt, parallel: this.sel_par, limit: this.sel_max, pad: this.sel_pad, pace: this.sel_pace,
                        tls13: this.cb_tls13, tls12: this.cb_tls12, quic: this.cb_quic, http: this.cb_http,
                    });
                    let bcRun = /^state: running/.test(data.bc_state || '');
                    let atRun = /^state: running/m.test(data.at_state || '');
                    if (bcRun) this.sel_method.value = 'bc2';
                    else if (atRun) this.sel_method.value = 'fast';
                    this.sel_method.addEventListener('change', () => this.showMethod());
                    this.POLL.init(L.bind(this.poll, this), 2000, this.btn_start);
                    tools.onShow(this.logArea, () => this.fillLog());
                    this.showMethod();
                    if (bcRun || atRun) this.POLL.start(1000);
                }
                return node;
            },

            renderPage: function(data)
            {
                if (!data) {
                    return;
                }
                let select = function(opts, def) {
                    return E('select', { 'class': 'cbi-input-select' }, opts.map(o =>
                        E('option', { 'value': o[0], 'selected': (o[0] == def) ? 'selected' : null }, o[1])));
                };
                let cb = function(self, name, label, checked) {
                    self['cb_' + name] = E('input', { 'type': 'checkbox', 'checked': checked ? 'checked' : null });
                    return E('label', { 'style': 'margin-right: 1em;' }, [ self['cb_' + name], ' ', label ]);
                };
                let field = function(title, elems, descr) {
                    return E('div', { 'class': 'cbi-value' }, [
                        E('label', { 'class': 'cbi-value-title' }, (typeof descr == 'string' && descr) ?
                            [ title, ' ', tools.tip(descr) ] : title),
                        E('div', { 'class': 'cbi-value-field' }, elems.concat(
                            (descr && typeof descr != 'string') ? [ E('div', { 'class': 'cbi-value-description' }, descr) ] : [ ])),
                    ]);
                };

                this.in_domains = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'style': 'width: 100%;',
                                                'placeholder': 'rutracker.org, www.youtube.com' });
                this.sel_method = select([ [ 'fast', _('fast (the blockcheckw method): blockcheck2\'s strategies, each one on all domains at once') ],
                                           [ 'bc2', _('blockcheck2: the original script, strategy after strategy, domain after domain') ] ], 'fast');
                this.sel_level = select([ [ 'veryquick', _('veryquick (zapret2 1.0.6+)') ], [ 'quick', _('quick') ], [ 'standard', _('standard') ], [ 'force', _('force: everything (slow)') ] ], 'quick');
                this.sel_pad = select([ [ '0', _('off') ], [ '20000', '20 KB' ], [ '65536', '64 KB' ] ], '0');
                this.sel_pace = select([ [ '0', _('off') ], [ '500', '0.5 s' ], [ '1000', '1 s' ], [ '2000', '2 s' ] ], '0');
                this.sel_ipv = select([ [ '4', 'IPv4' ], [ '6', 'IPv6' ], [ '46', 'IPv4 + IPv6' ] ], '4');
                this.sel_rep = select([ 1, 2, 3, 5, 10 ].map(n => [ '' + n, '' + n ]), '1');
                this.sel_conf_tls = atui.confirmSelect();
                this.sel_conf_quic = atui.confirmSelect();
                this.sel_cmt = select([ 1, 2, 3, 5 ].map(n => [ '' + n, n + ' s' ]), '2');
                this.sel_par = select([ [ '1', _('1 (one blockcheck2 for all domains)') ], [ '2', '2' ], [ '3', '3' ], [ '4', '4' ] ], '1');
                this.sel_max = select([ [ '15', '15 min' ], [ '30', '30 min' ], [ '60', '1 h' ], [ '120', '2 h' ], [ '240', '4 h' ] ], '30');

                this.btn_start = E('button', { 'class': btn_style_action }, _('Start'));
                this.btn_start.onclick = ui.createHandlerFn(this, this.start);
                this.btn_abort = E('button', { 'class': btn_style_warning }, _('Abort'));
                this.btn_abort.onclick = ui.createHandlerFn(this, this.abort);
                this.stateLine = E('span', { 'style': 'margin-left: 1em; font-weight: bold;' }, '');

                this.logArea = E('textarea', { 'readonly': true, 'rows': 26, 'wrap': 'off',
                                               'style': 'width:100% !important; font-family: monospace;' });
                this.summaryBox = E('pre', { 'style': 'white-space: pre-wrap; max-height: 300px; overflow: auto;' },
                                    _('(appears when the run has finished)'));
                this.univBox = E('div', {}, E('em', {}, _('Needs a finished run over at least two blocked domains.')));
                this.resBox = E('div', {}, E('em', _('No results yet.')));

                let bc2 = (el) => { (this.bc2Only = this.bc2Only || [ ]).push(el); return el; };
                let fst = (el) => { (this.fastOnly = this.fastOnly || [ ]).push(el); return el; };
                this.bc2Only = [ ]; this.fastOnly = [ ];

                tools.checkPendingApply();

                return E([
                    E('h2', { 'class': 'fade-in' }, tools.AppName + ' - ' + _('Blockcheck')),
                    E('div', { 'class': 'cbi-section-descr fade-in' }, [
                        _('Finds strategies that work for the given domains. '),
                        E('b', _('zapret2 keeps running: the test connections use their own local ports and are hidden from the service.')) ]),
                    E('div', { 'class': 'cbi-section fade-in' }, [
                        field(_('Domains'), [ this.in_domains ], _('Comma separated, up to 24 (blockcheck2: 10); a path is allowed for blockcheck2 (rutracker.org/forum/index.php), the fast method uses the host.')),
                        field(_('Method'), [ this.sel_method ], _('fast (default): the strategies blockcheck2 would test (its own list, by turns over its techniques) run as the profiles of one isolated test nfqws2 - up to 1024 at once, each picked by the mark of its connections, 16 checked at a time; a quick request (2 s) on the first blocked domain sorts out what does not even answer, a strategy that passes gets one on ALL other domains in the same nfqws2, the best ones are then checked alone with at least 3 full page loads per domain. No restart per strategy, so a run takes minutes. Needs zapret2 1.0.5+.') + '\n\n' + _('blockcheck2: the original script goes domain after domain, all its strategies on the first domain, then the second...; each strategy restarts nfqws2, so a run takes from minutes (quick, one protocol) to hours (force).')),
                        field(_('Protocols'), [ cb(this, 'tls13', 'HTTPS TLS 1.3', true), cb(this, 'tls12', 'HTTPS TLS 1.2', false),
                                                cb(this, 'quic', 'QUIC (HTTP/3)', false), cb(this, 'http', 'HTTP', false) ],
                              _('Browsers use TLS 1.3. TLS 1.2 is harder (the certificate is visible) and usually only wssize helps there. The fast method measures HTTPS with the TLS of the router\'s curl and QUIC only when that curl has HTTP/3; HTTP needs blockcheck2.')),
                        atui.h3Row(field),
                        field(_('Scan level'), [ this.sel_level ],
                              _('blockcheck2: veryquick = as quick, and a family of strategies stops at its first success (zapret2 1.0.6+); quick = stop a strategy at its first failed attempt, standard = skip strategies made pointless by earlier results. fast: veryquick and quick = one strategy of every technique, standard = five, force = every one (about 9300 for TLS).')),
                        bc2(field(_('IP version'), [ this.sel_ipv ])),
                        field(_('Attempts per strategy'), [ this.sel_rep ], _('More than 1 finds unstable strategies (ISP load balancing). The fast method takes at most 5.')),
                        fst(field(_('Final checks'), [ 'TLS ', this.sel_conf_tls, ' QUIC ', this.sel_conf_quic ], atui.confirmNote())),
                        bc2(field(_('curl timeout'), [ this.sel_cmt ])),
                        bc2(field(_('Request padding'), [ this.sel_pad ],
                              _('CURL_PAD (zapret2 1.0.6+): junk headers make every request this big, so a strategy that passes the handshake but freezes after 16-20 KB (TSPU) fails here too, without large downloads.'))),
                        bc2(field(_('Request pacing'), [ this.sel_pace ],
                              _('PACE (zapret2 1.0.6+): every request takes at least this long - against sites that limit the request rate and DPI that punishes bursts.'))),
                        bc2(field(_('Parallel instances'), [ this.sel_par ],
                              _('1 = one blockcheck2 for all domains, one test at a time (recommended). More = one blockcheck2 per domain at the same time: faster, but the zapret2 manual warns that parallel attempts can hit rate limits and DPI that blocks a client for a while after a detection, which makes working strategies look broken. Each instance intercepts only the addresses of its own domain, and domains sharing an address never run together.'))),
                        field(_('Time limit'), [ this.sel_max ]),
                        field(_('Run'), [ tools.btnRow(this.btn_start, this.btn_abort, this.stateLine) ]),
                    ]),
                    fst(E('div', { 'class': 'cbi-section fade-in' }, [
                        E('h3', {}, [ _('Results'), ' ', tools.tip(_('The last fast run of this page (Autotune and Strategy catalogs keep their own). Sites = domains opened on every attempt, the most universal first; one profile in NFQWS2_OPT serves all these domains.')) ]),
                        E('div', { 'class': 'cbi-section-descr' },
                            [ tools.downloadBtn(() => (this.files && this.files != 'none') ? this.files + '.res' : null,
                                                     'zapret2-blockcheck.res', _('Download results')) ]),
                        this.resBox,
                    ])),
                    bc2(E('div', { 'class': 'cbi-section fade-in' }, [
                        E('h3', {}, [ _('Universal strategies'), ' ', tools.tip(_('Strategies grouped over the scanned domains: how many of them each one opened, the most universal first (equal ones in blockcheck2 order, the simpler first). One profile in NFQWS2_OPT serves all these domains, so a strategy that works for all of them is the one to apply.')) ]),
                        this.univBox,
                    ])),
                    bc2(E('div', { 'class': 'cbi-section fade-in' }, [
                        E('h3', {}, _('Working strategies (summary)')),
                        this.summaryBox,
                        E('div', { 'class': 'cbi-value-description' },
                            _('Copy a strategy into NFQWS2_OPT (Settings → NFQWS2 options) inside the profile it belongs to, and use "Check" there before saving.')),
                    ])),
                    E('div', { 'class': 'cbi-section fade-in' }, this.fold('log', false, _('Log'), [
                        E('div', { 'class': 'cbi-section-descr' }, [ _('The last %d lines.').format(tools.LOG_TAIL), ' ',
                            tools.downloadBtn(() => this.fast() ? ((this.files && this.files != 'none') ? this.files + '.log' : null) : tools.bcLogFN,
                                              'zapret2-blockcheck.log') ]),
                        this.logArea ])),
                ]);
            },

            handleSave     : null,
            handleSaveApply: null,
            handleReset    : null,
        };
    },
});
