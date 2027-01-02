'use strict';
'require baseclass';
'require fs';
'require rpc';
'require ui';
'require uci';
'require view.zapret2.env as env_tools';

const VIEW_FILES = [ 'dmnlog.js', 'env.js', 'service.js', 'settings.js', 'styles.css', 'tools.js', 'updater.js',
                     'atui.js', 'blockcheck.js', 'diagnost.js', 'encrypted_dns.js', 'lite.js', 'pins.js', 'strategy.js', 'telegram.js', 'youtube.js' ];

(function() {
    let ls = null;
    try { ls = window.localStorage; } catch (e) { }
    if (!ls || typeof(fetch) != 'function') return;
    let res = n => L.resource('view/zapret2/' + n);
    let get = n => fetch(res(n), { cache: 'no-store' }).then(r => r.ok ? r.text() : '').then(t => t.trim()).catch(() => '');
    Promise.all([ get('build.txt'), get('build-tools.txt') ]).then(v => {
        if (!/^\d+$/.test(v[0])) return;
        let now = v.join('|'), was = null;
        try { was = ls.getItem('zapret2-build'); ls.setItem('zapret2-build', now); } catch (e) { return; }
        if (was == now || ls.getItem('zapret2-build') != now) return;
        let urls = { };
        let seen = (window.performance && performance.getEntriesByType) ? performance.getEntriesByType('resource').map(e => e.name) : [ ];
        let q = '';
        seen.forEach(n => { if (/\/view\/zapret2\/[^?]+\.(js|css)(\?|$)/.test(n)) { urls[n] = 1; if (!q && n.indexOf('?') > 0) q = n.substring(n.indexOf('?')); } });
        VIEW_FILES.forEach(f => { urls[res(f) + (/\.js$/.test(f) ? q : '')] = 1; });
        return Promise.all(Object.keys(urls).map(u => fetch(u, { cache: 'reload' }).catch(() => null))).then(() => window.location.reload());
    });
})();

document.head.append(E('style', {'type': 'text/css'},
`
.label-status {
    display: inline;
    margin: 0 2px 0 0 !important;
    padding: 2px 4px;
    -webkit-border-radius: 3px;
    -moz-border-radius: 3px;
    border-radius: 3px;
    font-weight: bold;
    color: #fff !important;
}
.starting {
    background-color: #9c994c !important;
}
.running {
    background-color: #2ea256 !important;
}
.updating {
    background-color: #1e82ff !important;
}
.stopped {
    background-color: #8a8a8a !important;
}
.error {
    background-color: #ff4e54 !important;
}
`));

function esc(v) {
    return String(v == null ? '' : v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
}

function mklabel(cls, text) {
    return '<span class="label-status ' + cls + '">' + text + '</span>';
}

function shown(el) {
    if (!el || document.hidden || !el.isConnected) return false;
    if (el.closest('[data-tab]:not([data-tab-active="true"])')) return false;
    let d = el.closest('details:not([open])');
    if (d && !Array.prototype.some.call(d.children, c => c.tagName == 'SUMMARY' && c.contains(el))) return false;
    return el.getClientRects().length > 0;
}

let shows = null;
function onShow(el, fn) {
    if (!shows) {
        shows = [ ];
        let check = ev => shows.forEach(w => {
            if ((ev.type == 'visibilitychange' || (ev.target && ev.target.contains && ev.target.contains(w.el))) && shown(w.el)) w.fn();
        });
        document.addEventListener('toggle', check, true);
        document.addEventListener('cbi-tab-active', check, true);
        document.addEventListener('visibilitychange', check);
    }
    shows.push({ el: el, fn: fn });
}

return baseclass.extend({
    __init__() {
        env_tools.load_env(this);
    },

    load_feat_env: function()
    {
        env_tools.load_feat_env(this);
    },

    BTN: {
        positive: 'btn cbi-button-positive important',
        action  : 'btn cbi-button-action',
        negative: 'btn cbi-button-negative',
        neutral : 'btn cbi-button-neutral',
    },

    btnRow: function(...elems)
    {
        return E('div', { 'style': 'display: flex; flex-wrap: wrap; gap: .5em; align-items: center;' },
                 elems.flat().filter(e => e != null && e !== ' '));
    },

    TIP_STYLE: 'cursor: help; color:#c77700;',
    tip: function(text)
    {
        return E('span', { 'title': text, 'style': this.TIP_STYLE }, 'ⓘ');
    },

    fold: function(summary, content, open, state, key)
    {
        if (state && key != null && key in state) open = state[key];
        let d = E('details', { 'style': 'margin: .4em 0;' },
                  [ E('summary', { 'style': 'cursor: pointer; font-weight: bold;' }, summary) ].concat(content));
        if (open) d.setAttribute('open', '');
        if (state && key != null && d.addEventListener) d.addEventListener('toggle', () => { state[key] = d.open; });
        return d;
    },

    seg: function(ctx, cur, pick, enabled, opts, labels)
    {
        let lbl = { auto: _('Auto'), on: _('On'), off: _('Off') };
        opts = opts || [ 'on', 'off' ];
        return E('span', { 'style': 'display: inline-flex; gap: 0; white-space: nowrap;' }, opts.map((m, i) => {
            let b = E('button', {
                'class': m == cur ? this.BTN.positive : this.BTN.neutral,
                'style': 'margin: 0; padding: .15em .7em; border-radius: ' + (i == 0 ? '.4em 0 0 .4em' : (i == opts.length - 1 ? '0 .4em .4em 0' : '0')),
                'aria-pressed': m == cur ? 'true' : 'false',
            }, (labels && labels[m]) || lbl[m]);
            b.disabled = enabled === false;
            b.onclick = ui.createHandlerFn(ctx, () => m == cur ? null : pick(m));
            return b;
        }));
    },

    shown: shown,
    onShow: onShow,

    LOG_TAIL: 1000,

    tailLines: function(txt, n)
    {
        n = n || this.LOG_TAIL;
        if (!txt) return '';
        let lines = txt.split('\n');
        if (lines.length && lines[lines.length - 1] === '') lines.pop();
        if (lines.length <= n) return txt;
        return _('... %d earlier lines are not shown here, "Download log" saves the whole file ...').format(lines.length - n) + '\n' +
               lines.slice(-n).join('\n') + '\n';
    },

    downloadFile: async function(path, name)
    {
        let txt = path ? await L.resolveDefault(fs.read_direct(path), null) : null;
        if (txt == null) {
            ui.addNotification(null, E('p', _('There is no log to download yet.')));
            return;
        }
        let a = E('a', { 'href': URL.createObjectURL(new Blob([ txt ], { type: 'text/plain' })),
                         'download': name || path.replace(/.*\//, '') });
        document.body.appendChild(a);
        a.click();
        window.setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 2000);
    },

    downloadBtn: function(getPath, name, label)
    {
        return E('button', { 'class': this.BTN.neutral,
                             'click': ui.createHandlerFn(this, () => {
                                 let p = (typeof(getPath) === 'function') ? getPath() : getPath;
                                 return this.downloadFile(p, name);
                             }) }, label || _('Download log'));
    },

    infoLabelRunning  : mklabel('running',  _('Running')),
    infoLabelStarting : mklabel('starting', _('Starting')),
    infoLabelStopped  : mklabel('stopped',  _('Stopped')),
    infoLabelDisabled : mklabel('stopped',  _('Disabled')),
    infoLabelError    : mklabel('error',    _('Error')),
    infoLabelUpdating : mklabel('updating', _('Updating')),

    statusDict: {
        error    : { code: 0, name: _('Error')    , label: mklabel('error',    _('Error'))    },
        disabled : { code: 1, name: _('Disabled') , label: mklabel('stopped',  _('Disabled')) },
        stopped  : { code: 2, name: _('Stopped')  , label: mklabel('stopped',  _('Stopped'))  },
        starting : { code: 3, name: _('Starting') , label: mklabel('starting', _('Starting')) },
        running  : { code: 4, name: _('Running')  , label: mklabel('running',  _('Running'))  },
    },

    callServiceList: rpc.declare({
        object: 'service',
        method: 'list',
        params: [ 'name', 'verbose' ],
        expect: { '': {} }
    }),

    callInitState: rpc.declare({
        object: 'luci',
        method: 'getInitList',
        params: [ 'name' ],
        expect: { '': {} }
    }),

    getSvcInfo: function(svc_name = null) {
        let name = (svc_name) ? svc_name : this.appName;
        let verbose = 1;
        return this.callServiceList(name, verbose).then(res => {
            return res;
        }).catch(e => {
            ui.addNotification(null, E('p', _('Failed to get %s service info: %s').format(name, e)));
        });
    },

    getInitState: function(name) {
        return this.callInitState(name).then(res => {
            if (res) {
                return res[name].enabled ? true : false;
            } else {
                throw _('Command failed');
            }
        }).catch(e => {
            ui.addNotification(null, E('p', _('Failed to get %s init status: %s').format(name, e)));
        });
    },

    getPackageDict: function()
    {
        return fs.exec(this.uiHelperPath, [ 'pkgs' ]).then(res => {
            if (res.code != 0) {
                console.log(this.appName + ': Unable to enumerate installed packages. code = ' + res.code);
                try {
                    return JSON.parse(localStorage.getItem(this.skey_pkg_dict));  // the last answer
                } catch (e) {
                    return null;
                }
            }
            let pdict = this.decode_pkg_list(res.stdout);
            let json = JSON.stringify(pdict);
            if (localStorage.getItem(this.skey_pkg_dict) !== json) {
                localStorage.setItem(this.skey_pkg_dict, json);
            }
            return pdict;
        }).catch(e => {
            ui.addNotification(null, E('p', _('Unable to enumerate installed packages.') + ' Error: %s'.format(e)));
        });
    },

    getStratList: function() {
        return fs.exec(this.uiHelperPath, [ 'strats' ]).then(res => {
            if (res.code == 0) {
                return this.getWordsArray(res.stdout);
            }
            return [ ];
        }).catch(e => {
            ui.addNotification(null, E('p', _('Failed to get strat list: %s').format(e)));
            return [ ];
        });
    },

    handleServiceAction: function(name, action, throwed = false)
    {
        if (name != this.appName || ![ 'start', 'stop', 'restart', 'enable', 'disable' ].includes(action)) {
            return Promise.reject(Error('bad service action')).catch(e => {
                ui.addNotification(null, E('p', _('Service action failed "%s %s": %s').format(name, action, e)));
                if (throwed) throw e;
            });
        }
        return fs.exec(this.execPath, [ action ]).then(res => {
            if (res.code != 0) {
                throw _('Command failed') + ' (rc ' + res.code + ')';
            }
            return true;
        }).catch(e => {
            ui.addNotification(null, E('p', _('Service action failed "%s %s": %s').format(name, action, e)));
            if (throwed) {
                throw e;
            }
        });
    },

    serviceActionEx: async function(action, args = [ ], throwed = false)
    {
        if (action == 'sync' || action == 'start' || action == 'restart' || action == 'reload' || action == 'auto') {
            return this.safeApply(action, throwed);
        }
        let errmsg = null;
        try {
            let exec_cmd = null;
            let exec_arg = [ ];
            if (action == 'reset') {
                exec_cmd = this.defaultCfgPath;
                exec_arg = args;  // (reset_ipset)(sync) ==> restore all configs + sync config
                errmsg = _('Unable to run restore-def-cfg.sh script.');
                action = null;
            }
            if (exec_cmd) {
                let res = await fs.exec(exec_cmd, exec_arg);
                if (res.code != 0) {
                    throw Error('res.code = ' + res.code);
                }
            }
            errmsg = null;
            if (action) {
                await this.handleServiceAction(this.appName, action, throwed);
            }
        } catch(e) {
            if (throwed) {
                throw e;
            } else {
                let msg = errmsg ? errmsg : _('Unable to run service action') + ' "' + action + '".';
                ui.addNotification(null, E('p', msg + ' Error: ' + e.message));
            }
        }
    },

    getSafeApplyTimeout: function()
    {
        return 0;
    },

    safeApply: async function(action, throwed = false)
    {
        let res;
        try {
            res = await fs.exec(this.safeApplyPath, [ 'apply', '' + this.getSafeApplyTimeout(), action ]);
        } catch(e) {
            if (throwed) throw e;
            ui.addNotification(null, E('p', _('Unable to run safe-apply.sh') + ': ' + e.message));
            return false;
        }
        let out = (res.stdout || '') + (res.stderr || '');
        if (res.code != 0) {
            ui.addNotification(null, E('div', [
                E('p', _('The new settings were NOT applied, the service keeps running with the previous ones.')),
                E('pre', { 'style': 'white-space: pre-wrap; max-height: 300px; overflow: auto;' }, out.trim()),
            ]));
            if (throwed) throw new Error('safe-apply rc = ' + res.code);
            return false;
        }
        if (/^state: armed/m.test(out)) {
            this.showSafeApplyDialog();
        }
        return true;
    },

    getSafeApplyState: async function()
    {
        let res = await L.resolveDefault(fs.exec(this.safeApplyPath, [ 'status' ]), null);
        let st = { armed: false, left: 0, last: '', history: 0, prev: '' };
        if (res && res.code == 0 && res.stdout) {
            let m = res.stdout.match(/^state: armed left=(\d+)/m);
            if (m) {
                st.armed = true;
                st.left = parseInt(m[1], 10);
            }
            let l = res.stdout.match(/^last: (.*)$/m);
            if (l) st.last = l[1];
            let h = res.stdout.match(/^history: (\d+)/m);
            if (h) st.history = parseInt(h[1], 10);
            let p = res.stdout.match(/^prev: (.*)$/m);
            if (p) st.prev = p[1];
        }
        return st;
    },

    checkPendingApply: async function()
    {
        let now = Date.now();
        if (this._pendingAsked && now - this._pendingAsked < 3000) return;
        this._pendingAsked = now;
        let st = await this.getSafeApplyState();
        if (st.armed && !this.isModalActive()) {
            this.showSafeApplyDialog();
        }
    },

    showSafeApplyDialog: function()
    {
        let self = this;
        let info = E('p', { 'style': 'font-size: 1.2em;' }, _('Checking...'));
        let btn_keep = E('button', { 'class': 'btn cbi-button-save important' }, _('Keep the new settings'));
        let btn_back = E('button', { 'class': 'btn cbi-button-negative' }, _('Roll back now'));
        let btn_close = E('button', { 'class': 'btn', 'style': 'display:none' }, _('Close'));
        let timer = null;
        let finish = function(msg) {
            if (timer) window.clearInterval(timer);
            timer = null;
            info.textContent = msg;
            btn_keep.style.display = 'none';
            btn_back.style.display = 'none';
            btn_close.style.display = '';
        };
        let poll = async function() {
            let st = await self.getSafeApplyState();
            if (!timer) return;
            if (st.armed) {
                info.textContent = _('The new settings are active. They will be rolled back automatically in %d s unless you keep them.').format(st.left);
            } else {
                finish(st.last || _('No apply is pending.'));
            }
        };
        btn_keep.onclick = async function() {
            btn_keep.disabled = btn_back.disabled = true;
            await L.resolveDefault(fs.exec(self.safeApplyPath, [ 'confirm' ]), null);
            finish(_('The new settings are kept.'));
        };
        btn_back.onclick = async function() {
            btn_keep.disabled = btn_back.disabled = true;
            info.textContent = _('Rolling back...');
            await L.resolveDefault(fs.exec(self.safeApplyPath, [ 'rollback' ]), null);
            finish(_('The previous settings are restored. Reload the page to see them.'));
        };
        btn_close.onclick = function() {
            if (timer) window.clearInterval(timer);
            ui.hideModal();
        };
        ui.showModal(_('Confirm the new settings'), [
            E('div', { 'class': 'cbi-section' }, [
                E('p', _('Check that the sites you need open now (in another tab). If the connection breaks or you do nothing, the router returns to the previous settings by itself.')),
                info,
            ]),
            E('div', { 'class': 'right' }, [ btn_back, ' ', btn_keep, ' ', btn_close ]),
        ]);
        timer = window.setInterval(poll, 1000);
        poll();
    },

    checkNfqwsOpt: async function(text)
    {
        try {
            await fs.write(this.optCheckFN, text);
            let res = await fs.exec(this.checkOptPath, [ '-t', this.optCheckFN ]);
            let out = ((res.stdout || '') + (res.stderr || '')).trim();
            return { ok: res.code == 0 && /RESULT: OK/.test(out), text: out };
        } catch(e) {
            return { ok: false, text: 'ERROR: ' + e.message };
        }
    },

    parseNfqwsProfiles: function(text)
    {
        let words = (text || '').replace(/^\s*#.*$/mg, ' ').split(/\s+/).filter(w => w.length > 0);
        let profiles = [ ];
        let cur = { name: '', filters: [ ], actions: [ ], global: [ ] };
        let payload = '';
        let push = function() {
            profiles.push(cur);
            cur = { name: '', filters: [ ], actions: [ ], global: [ ] };
            payload = '';
        };
        for (let w of words) {
            if (w == '<HOSTLIST>' || w == '<HOSTLIST_NOAUTO>') {
                cur.filters.push(w);
                continue;
            }
            let m = w.match(/^--([a-z0-9-]+)(?:=(.*))?$/);
            if (!m) continue;
            let key = m[1], val = (m[2] === undefined) ? '' : m[2];
            if (key == 'new') { push(); if (val) cur.name = val; continue; }
            if (key == 'name') { cur.name = val; continue; }
            if (key == 'payload') { payload = val; continue; }
            if (key == 'lua-desync') {
                let fn = val.split(':')[0];
                cur.actions.push((payload ? '[' + payload + '] ' : '') + fn);
                continue;
            }
            if (/^(filter-|hostlist|ipset|in-range|out-range|template|import|skip|cookie)/.test(key)) {
                let v = val;
                if (/^(hostlist|ipset)/.test(key) && v.indexOf('/') >= 0) {
                    v = v.substring(v.lastIndexOf('/') + 1);
                }
                cur.filters.push(key + (val !== '' ? '=' + v : ''));
                continue;
            }
            cur.global.push(key);
        }
        push();
        return profiles;
    },

    nfqwsHints: [
        { group: 'Filters', items: [
            [ '--filter-tcp=443', 'TCP ports or ranges, * = any, ~ = not' ],
            [ '--filter-udp=443', 'UDP ports or ranges' ],
            [ '--filter-l7=tls', 'flow protocol: http tls quic xmpp mtproto bt wireguard dht discord stun dns dtls' ],
            [ '--filter-l3=ipv4', 'IP version' ],
            [ '<HOSTLIST>', 'user hostlists + autohostlist, following MODE_FILTER' ],
            [ '<HOSTLIST_NOAUTO>', 'user hostlists + autohostlist as a plain list' ],
            [ '--hostlist-domains=example.com', 'inline domain list' ],
            [ '--hostlist-exclude=/opt/zapret2/ipset/zapret-hosts-user-exclude.txt', 'exclusion list' ],
            [ '--ipset-ip=1.2.3.0/24', 'inline IP/subnet list' ],
            [ '--filter-mark=0x10000000/0x10000000', 'fwmark[/mask] (nfqws2 >= 1.0.5)' ],
            [ '--filter-ssid=MyWifi', 'Wi-Fi SSID of the interface' ],
            [ '--filter-ssid-neg', 'invert --filter-ssid (nfqws2 >= 1.0.5)' ],
            [ '--new', 'start the next profile; the first matching profile wins' ],
            [ '--name=profile', 'profile name (shown in logs)' ],
        ] },
        { group: 'In-profile filters', items: [
            [ '--payload=tls_client_hello', 'payload filter for the following instances (http_req, quic_initial, ...)' ],
            [ '--out-range=-n5', 'outgoing range: n packet, d data packet, s/p rel. seq, b bytes, a always, x never' ],
            [ '--in-range=-s5556', 'incoming range (default x = no incoming packets)' ],
        ] },
        { group: 'Actions (--lua-desync)', items: [
            [ '--lua-desync=fake:blob=fake_default_tls:tcp_md5', 'separate fake packet; needs fooling' ],
            [ '--lua-desync=multisplit:pos=1,midsld', 'split into segments in order' ],
            [ '--lua-desync=multidisorder:pos=1,midsld', 'split, segments in reverse order' ],
            [ '--lua-desync=fakedsplit:pos=midsld:tcp_md5', 'split with fakes around every part' ],
            [ '--lua-desync=fakeddisorder:pos=midsld:tcp_md5', 'reverse split with fakes' ],
            [ '--lua-desync=hostfakesplit:host=google.com:tcp_md5', 'fakes the hostname part only' ],
            [ '--lua-desync=multisplit:pos=1:seqovl=5:seqovl_pattern=0x1603030000', 'hidden fake via seq overlap' ],
            [ '--lua-desync=tcpseg:pos=0,-1:seqovl=1', 'send a part as one segment' ],
            [ '--lua-desync=oob', 'out-of-band byte (needs --in-range=-s1, no hostlists)' ],
            [ '--lua-desync=syndata:blob=fake_default_tls', 'payload in SYN (phase zero)' ],
            [ '--lua-desync=fake:blob=fake_default_quic:repeats=11', 'QUIC fake' ],
            [ '--lua-desync=udplen:increment=2', 'change UDP payload length' ],
            [ '--lua-desync=wssize_fixer:wsize=1:scale=6', 'zapret2 1.0.9+, window recovery, phase zero, requires conntrack' ],
            [ '--lua-desync=wssize:wsize=1:scale=6', 'TLS 1.2 last resort, slows down, phase zero' ],
            [ '--lua-desync=send:ipfrag', 'IP fragmentation of the current packet' ],
            [ '--lua-desync=circular:fails=3', 'rotate strategies marked strategy=N on failure' ],
        ] },
        { group: 'Fooling (append to an action)', items: [
            [ ':tcp_md5', 'TCP MD5 option' ],
            [ ':badsum', 'corrupt the checksum' ],
            [ ':tcp_seq=-10000', 'shift sequence' ],
            [ ':tcp_ack=-66000', 'shift ack (combine with tcp_ts_up)' ],
            [ ':tcp_ts_up', 'move TCP timestamp option first' ],
            [ ':tcp_ts=-66000', 'shift TCP timestamp' ],
            [ ':ip_ttl=5', 'low TTL' ],
            [ ':ip_autottl=-2,3-20', 'TTL from the incoming one' ],
            [ ':repeats=6', 'send the fake N times' ],
            [ ':tls_mod=rnd,dupsid,sni=www.google.com', 'modify a TLS fake' ],
        ] },
        { group: 'Markers (pos=)', items: [
            [ 'midsld', 'middle of the second-level domain' ],
            [ 'sniext+1', 'inside the TLS SNI extension' ],
            [ 'host+1', 'start of the hostname + 1' ],
            [ 'endhost-1', 'end of the hostname - 1' ],
            [ 'method+2', 'HTTP method + 2' ],
        ] },
    ],

    strategyEditDialog: baseclass.extend({
        __init__: function(opts = {})
        {
            Object.assign(this, {
                cfgsec: 'config',
                cfgparam: 'NFQWS2_OPT',
                title: 'NFQWS2_OPT',
                desc: '',
                rows: 21,
                tools: null,
                value: null,
                onSave: null,
                onClose: null,
                actionsOnly: false,
            }, opts);
            env_tools.load_env(this);
        },

        load: function() {
            if (this.value != null) return this.value.trim().split(/\s+/).join(' ').replace(/ --/g, '\n--');
            let value = uci.get(this.appName, this.cfgsec, this.cfgparam);
            if (typeof(value) !== 'string') return '';
            value = value.trim();
            for (let i = 0; i < 6; i++) value = value.replace(/\n\t/g, '\n');
            return value.replace(/\n {1,2}--/g, '\n--').replace(/ --/g, '\n--');
        },

        lengthPreview: function(text) {
            const lengths = new Map(), lines = [];
            for (const m of text.matchAll(/(?:^|\s)--blob=([\w.-]+):0x((?:[\da-fA-F]{2})+)(?=\s|$)/g))
                lengths.set(m[1], m[2].length / 2);
            let valid = true;
            for (const token of text.split(/\s+/).filter(t => t.startsWith('--lua-desync='))) {
                for (const arg of token.split(':').slice(1)) {
                    const value = arg.slice(arg.indexOf('=') + 1);
                    if (!value.startsWith('-#')) continue;
                    const name = value.slice(2);
                    if (!/^[\w.-]+$/.test(name) || !arg.includes('=')) {
                        valid = false;
                        lines.push(_('Invalid length reference') + ' ' + value);
                    } else {
                        lines.push(value + ' → ' + (lengths.has(name) ? -lengths.get(name) : '−len(' + name + ')'));
                    }
                }
            }
            this.lengthBox.textContent = lines.join('\n');
            this.lengthBox.hidden = !lines.length;
            this.lengthBox.style.color = valid ? '' : '#c00';
            return valid;
        },

        renderProfiles: function(text) {
            this.lengthPreview(text);
            if (this.actionsOnly) return;
            let profiles = this.tools.parseNfqwsProfiles(text);
            let rows = [ E('tr', { 'class': 'tr table-titles' }, [
                E('th', { 'class': 'th' }, '#'),
                E('th', { 'class': 'th' }, _('Name')),
                E('th', { 'class': 'th' }, _('Filters')),
                E('th', { 'class': 'th' }, _('Actions')),
            ]) ];
            profiles.forEach((p, i) => {
                rows.push(E('tr', { 'class': 'tr' }, [
                    E('td', { 'class': 'td' }, '' + (i + 1)),
                    E('td', { 'class': 'td' }, p.name || '-'),
                    E('td', { 'class': 'td', 'style': 'font-family: monospace; font-size: 0.85em;' },
                        p.filters.length ? p.filters.join(' ') : _('(no filter: every flow)')),
                    E('td', { 'class': 'td', 'style': 'font-family: monospace; font-size: 0.85em;' },
                        p.actions.length ? p.actions.join(', ') : _('(no actions)')),
                ]));
            });
            this.profBox.replaceChildren(E('table', { 'class': 'table' }, rows));
        },

        insertText: function(txt) {
            let ta = this.textArea;
            let s = ta.selectionStart, e = ta.selectionEnd;
            let before = ta.value.substring(0, s);
            let sep = (txt.startsWith('--') && before.length && !/\s$/.test(before)) ? ' ' : '';
            ta.value = before + sep + txt + ta.value.substring(e);
            ta.selectionStart = ta.selectionEnd = s + sep.length + txt.length;
            ta.focus();
            this.renderProfiles(ta.value);
        },

        render: function(content) {
            this.textArea = E('textarea', {
                'class': 'cbi-input-textarea',
                'style': 'width:100% !important; font-family: monospace;',
                'rows': this.rows,
                'wrap': 'off',
                'spellcheck': 'false',
            }, content);
            this.profBox = E('div', { 'style': 'max-height: 220px; overflow: auto;' });
            this.checkBox = E('pre', { 'style': 'display:none; white-space: pre-wrap; max-height: 220px; overflow: auto;' });
            let hintDescr = E('div', { 'class': 'cbi-value-description' }, '');
            let options = [ E('option', { 'value': '' }, _('Insert...')) ];
            this.tools.nfqwsHints.filter(g => !this.actionsOnly || g.group != 'Filters').forEach(g => {
                options.push(E('optgroup', { 'label': g.group }, g.items.map(it =>
                    E('option', { 'value': it[0], 'title': it[1] }, it[0] + '  —  ' + it[1]))));
            });
            let hintSel = E('select', { 'class': 'cbi-input-select', 'style': 'max-width: 100%;' }, options);
            hintSel.onchange = () => {
                if (hintSel.value) {
                    hintDescr.textContent = hintSel.selectedOptions[0].title;
                    this.insertText(hintSel.value);
                    hintSel.value = '';
                }
            };
            this.lengthBox = E('pre', { 'role': 'status', 'style': 'white-space:pre-wrap;overflow-wrap:anywhere;' });
            this.textArea.addEventListener('input', () => this.renderProfiles(this.textArea.value));

            let btnCheck = E('button', { 'class': 'btn cbi-button-action' }, _('Check'));
            btnCheck.onclick = ui.createHandlerFn(this, async () => {
                await this.runCheck();
            });

            ui.showModal(this.title, [
                E('div', { 'class': 'cbi-section' }, [
                    E('div', { 'class': 'cbi-section-descr' }, this.desc),
                    E('div', {}, [ hintSel, hintDescr ]),
                    this.textArea, this.lengthBox,
                    this.actionsOnly ? '' : E('h4', {}, _('Profiles')),
                    this.profBox,
                    this.checkBox,
                ]),
                E('div', { 'class': 'right' }, [
                    E('button', { 'class': 'btn', 'click': () => { ui.hideModal(); if (this.onClose) this.onClose(); } }, _('Dismiss')),
                    ' ', btnCheck, ' ',
                    E('button', {
                        'class': 'btn cbi-button-positive important',
                        'click': ui.createHandlerFn(this, this.handleSave),
                    }, _('Save')),
                ]),
            ], 'cbi-modal');
            this.renderProfiles(content);
        },

        getValue: function() {
            return this.textArea.value.replace(/\r/g, '').trim();
        },

        runCheck: async function() {
            if (!this.lengthPreview(this.getValue())) { this.checkBox.style.display = 'none'; return false; }
            this.checkBox.style.display = '';
            this.checkBox.textContent = _('Checking with nfqws2...');
            let r = await this.tools.checkNfqwsOpt(this.getValue());
            this.checkBox.textContent = r.text;
            this.checkBox.style.color = r.ok ? '' : '#c00';
            return r.ok;
        },

        handleSave: async function() {
            let value = this.getValue();
            if (!this.lengthPreview(value)) return;
            if (/["`$]/.test(value)) {
                alert(_('Unable to save the contents') + ':\n' + _('text cannot contain quotes, backticks or $'));
                return;
            }
            if (this.actionsOnly && value != '') {
                let words = value.split(/\s+/);
                if (words.some(w => !/^--(lua-desync|payload|in-range|out-range)=./.test(w)) || !words.some(w => /^--lua-desync=./.test(w))) {
                    alert(_('A strategy of a device is nfqws2 actions only: --payload=, --lua-desync=, --in-range=, --out-range=, at least one --lua-desync. The filters are those of the general TLS profile.'));
                    return;
                }
            }
            if (value != '' && !(await this.runCheck())) {
                if (!confirm(_('nfqws2 rejected these options (see the check output). Save anyway?'))) {
                    return;
                }
            }
            if (this.onSave) {
                this.onSave(value.split(/\s+/).filter(w => w).join(' '));
                ui.hideModal();
                if (this.onClose) this.onClose();
                return;
            }
            value = (value == '') ? '\t' : '\n' + value + '\n';
            uci.set(this.appName, this.cfgsec, this.cfgparam, value);
            let elem = document.getElementById('widget.cbid.' + this.appName + '.' + this.cfgsec + '._' + this.cfgparam);
            if (elem) elem.value = value.trim();
            return uci.save().then(ui.hideModal);
        },

        show: function() {
            this.render(this.load());
        },
    }),

    promiseAllDict: function(promisesDict)
    {
        const keys = Object.keys(promisesDict);
        const promises = keys.map(key => promisesDict[key]);
        return Promise.all(promises)
            .then(results => {
                const resultDict = { };
                keys.forEach((key, index) => {
                    resultDict[key] = results[index];
                });
                return resultDict;
            });
    },

    baseLoad: function(ctx, callback)
    {
        let now = Date.now();
        if (!this._base || now - this._baseAt > 3000) {
            this._baseAt = now;
            this._base = Promise.all([
                L.probeSystemFeatures(),
                this.getSvcInfo(),           // svc_info
                uci.load(this.appName),
            ]);
        }
        return this._base
        .then( ([ sys_feat, svcInfo, uci_data ]) => {
            let svc_info = this.decodeSvcInfo(svcInfo);
            let ret = { sys_feat, svc_info, uci_data };
            if (typeof(callback) === 'function') {
                const res = callback.call(ctx, ret);
                if (res && typeof(res.then) === 'function') {
                    return res.then(() => res);
                }
                return ret;
            }
            return ret;
        })
        .catch(e => {
            ui.addNotification(null, E('p', _('Unable to read the contents') + ' (baseLoad): %s '.format(e.message) ));
            return null;
        });
    },

    applyStrategy: async function(profile, strategy)
    {
        if (this.checkUnsavedChanges()) {
            ui.addNotification(null, E('p', _('You have unapplied changes')));
            return;
        }
        if (!confirm(_('Replace the actions of the %s profile with:').format(profile) + '\n\n' + strategy + '\n\n' +
                     _('The service restarts with it. The config in use now is kept: "Roll back the config" on the Service page returns to it.'))) {
            return;
        }
        return this.applyOnRouter(this.autotunePath, [ 'apply', profile, strategy ]);
    },

    applyOnRouter: async function(cmd, args)
    {
        ui.showModal(_('Applying'), [ E('p', { 'class': 'spinning' }, _('Checking with nfqws2 and applying...')) ]);
        let res = await L.resolveDefault(fs.exec(cmd, args), null);
        ui.hideModal();
        let out = res ? ((res.stdout || '') + (res.stderr || '')).trim() : '';
        if (!res || res.code != 0) {
            ui.addNotification(null, E('div', [
                E('p', (res && res.code == 3) ? out : _('The new settings were NOT applied, the service keeps running with the previous ones.')),
                (res && res.code == 3) ? '' : E('pre', { 'style': 'white-space: pre-wrap; max-height: 300px; overflow: auto;' }, out || 'ERROR'),
            ]), (res && res.code == 3) ? 'info' : null);
            return false;
        }
        ui.addNotification(null, E('p', _('Applied.')), 'info');
        window.setTimeout(() => location.reload(), 800);
        return true;
    },

    prefsFN: '/etc/zapret2-luci/ui-prefs.json',

    loadPrefs: function(page)
    {
        return L.resolveDefault(fs.read_direct(this.prefsFN), '').then(txt => {
            try {
                let all = JSON.parse(txt || '{}');
                return (all && typeof(all[page]) === 'object' && all[page]) ? all[page] : { };
            } catch (e) {
                return { };
            }
        });
    },

    savePrefs: async function(page, values)
    {
        let all = { };
        try {
            all = JSON.parse(await L.resolveDefault(fs.read_direct(this.prefsFN), '') || '{}') || { };
        } catch (e) { }
        all[page] = values;
        return L.resolveDefault(fs.write(this.prefsFN, JSON.stringify(all, null, 1) + '\n'), null);
    },

    bindPrefs: function(page, prefs, elems)
    {
        let get = (el) => (el.type == 'checkbox') ? el.checked : el.value;
        Object.keys(elems).forEach(k => {
            let el = elems[k];
            if (!el || !(k in prefs)) return;
            let v = prefs[k];
            if (el.type == 'checkbox') {
                el.checked = !!v;
            } else if (el.tagName == 'SELECT') {
                if (Array.prototype.some.call(el.options, o => o.value == v)) el.value = v;
            } else if (typeof(v) === 'string') {
                el.value = v;
            }
        });
        let timer = null;
        let save = () => {
            window.clearTimeout(timer);
            timer = window.setTimeout(() => {
                let vals = { };
                Object.keys(elems).forEach(k => { if (elems[k]) vals[k] = get(elems[k]); });
                this.savePrefs(page, vals);
            }, 400);
        };
        Object.keys(elems).forEach(k => {
            if (!elems[k]) return;
            elems[k].addEventListener('change', save);
            elems[k].addEventListener('input', save);
        });
    },

    decodeSvcInfo: function(svc_info, svc_autorun = true, proc_list = [ ])
    {
        if (svc_info?.autorun !== undefined && svc_info?.dmn !== undefined) {
            return svc_info;
        }
        if (svc_info != null && typeof(svc_info) == 'object') {
            return this.decode_svc_info(svc_autorun, svc_info, proc_list);
        }
        return null;
    },

    setDefferedAction: function(action)
    {
        if (action && localStorage.getItem(this.skey_deffered_action) == null) {
            localStorage.setItem(this.skey_deffered_action, action);
        }
    },

    execDefferedAction: function(svcInfo = null)
    {
        let action = localStorage.getItem(this.skey_deffered_action);
        if (action) {
            localStorage.removeItem(this.skey_deffered_action);
            return this.serviceActionEx(action);
        }
        return null;
    },

    checkUnsavedChanges: function()
    {
        if (!ui.changes) return false;
        if (!ui.changes.changes) return false;
        return ui.changes.changes[this.appName] ? true : false;
    },

    normalizeValue: function(v) {
        return (v && typeof(v) === 'string') ? v.trim().replace(/\r?\n/g, '') : v;
    },

    getWordsArray: function (text, { trim = true, removeEmpty = true } = {}) {
        const rawLines = text.split(/\n/);
        const processed = trim ? rawLines.map(line => line.trim()) : rawLines.slice();
        return removeEmpty ? processed.filter(line => line.length > 0) : processed;
    },

    getConfigPar: function(txt, key, defval = null) {
        const re = new RegExp(`^${key}\\s*=\\s*(['"])(.*?)\\1`, 'm');
        const m = txt.match(re);
        return m ? m[2] : defval;
    },

    decode_pkg_list: function(pkg_list) {
        let pkg_dict = { };
        if (!pkg_list) {
            return pkg_dict;
        }
        let lines = pkg_list.trim().split('\n');
        for (let i = 0; i < lines.length; i++) {
            let line = lines[i].trim();
            let name;
            let ver;
            let rev = -1;
            if (this.packager.name == 'apk') {
                let fullname = line.split(' ')[0];
                let match = fullname.match(/^(.*)-r(\d+)$/);
                if (match) {
                    fullname = match[1];
                    rev = parseInt(match[2], 10);
                }
                let mpos = fullname.lastIndexOf('-');
                if (mpos <= 0)
                    continue;   // incorrect format
                name = fullname.slice(0, mpos).trim();
                ver = fullname.slice(mpos + 1).trim();
            } else {
                if (!line.includes(' - '))
                    continue;   // incorrect format
                name = line.split(' - ')[0].trim();
                ver  = line.split(' - ')[1].trim();
                let spos = ver.indexOf(" ");
                if (spos > 0) {
                    ver = ver.substring(0, spos);
                }
                let match = ver.match(/^(.*)-r(\d+)$/);
                if (match) {
                    ver = match[1];
                    rev = parseInt(match[2], 10);
                }
            }
            if (rev >= 0) {
                ver += '-r' + rev;
            }
            pkg_dict[name] = ver;
        }
        return pkg_dict;
    },

    get_pid_list: function(proc_list) {
        let plist = [ ];
        let lines = proc_list.trim().split('\n');
        for (let i = 0; i < lines.length; i++) {
            let line = lines[i].trim();
            if (line.length > 5) {
                let word_list = line.split(/\s+/);
                let pid = word_list[0];
                let isnum = /^\d+$/.test(pid);
                if (isnum) {
                    plist.push(parseInt(pid));
                }
            }
        }
        return plist;
    },

    decode_svc_info: function(svc_autorun, svc_info, proc_list, cfg = null)
    {
        let result = {
            "autorun": svc_autorun,
            "dmn": {
                inited: false,
                total: 0,
                running: 0,
                working: 0,
            },
            "status": this.statusDict.error,
        };
        let plist = proc_list;
        if (proc_list?.code !== undefined) {
            if (proc_list.code != 0) {
                return -2;
            }
            plist = this.get_pid_list(proc_list.stdout);
            if (plist.length < 4) {
                return -3;
            }
        }
        if (svc_info == null) {
            return null;
        }
        if (typeof(svc_info) !== 'object') {
            return -4;
        }
        let jdata = svc_info;
        if (typeof(jdata[this.appName]) == 'object') {
            result.dmn.inited = true;
            let dmn_list = jdata[this.appName].instances;
            if (typeof(dmn_list) == 'object') {
                for (const [dmn_name, daemon] of Object.entries(dmn_list)) {
                    result.dmn.total += 1;
                    if (daemon.running) {
                        result.dmn.running += 1;
                    }
                    if (daemon.pid !== undefined && daemon.pid != null) {
                        if (plist.includes(daemon.pid)) {
                            result.dmn.working += 1;
                        }
                    }
                }
            }
        }
        if (result.dmn.total == 0) {
            result.status = (!svc_autorun) ? this.statusDict.disabled : this.statusDict.stopped;
        } else {
            result.status = (result.dmn.working) ? this.statusDict.running : this.statusDict.starting;
        }
        return result;
    },

    parseStatusInfo: function(txt)
    {
        let r = { daemons: [ ] };
        (txt || '').split('\n').forEach(line => {
            let m = line.match(/^([A-Z0-9_]+)=(.*)$/);
            if (!m) return;
            if (m[1] == 'DAEMON') {
                let w = m[2].trim().split(/\s+/);
                r.daemons.push({ pid: w[0], rss: w[1], up: w[2] });
            } else {
                r[m[1]] = m[2].trim();
            }
        });
        return r;
    },

    fmtUptime: function(sec)
    {
        sec = parseInt(sec, 10);
        if (isNaN(sec)) return '?';
        let d = Math.floor(sec / 86400), h = Math.floor(sec % 86400 / 3600), m = Math.floor(sec % 3600 / 60);
        return (d ? d + 'd ' : '') + (d || h ? h + 'h ' : '') + m + 'm';
    },

    makeStatusString: function(svcinfo, pkg_arch, pkg_dict = null, autoupdate = null, zap_ver = null, ext = null, part = null) {
        let svc_autorun = _('Unknown');
        let svc_daemons = _('Unknown');

        if (typeof(svcinfo) == 'object' && svcinfo?.autorun !== undefined) {
            svc_autorun = (svcinfo.autorun) ? _('Enabled') : _('Disabled');
            if (!svcinfo.dmn.inited) {
                svc_daemons = this.infoLabelStopped;
            } else if (!svcinfo.dmn.working) {
                svc_daemons = this.infoLabelStarting + ' [' + svcinfo.dmn.working + '/' + svcinfo.dmn.total + ']';
            } else {
                svc_daemons = this.infoLabelRunning + ' [' + svcinfo.dmn.working + '/' + svcinfo.dmn.total + ']';
            }
        }
        let pkg_ver = '?';
        let luci_ver = '?';
        if (pkg_dict) {
            pkg_ver  = esc(pkg_dict[this.appName] || _('not installed'));
            luci_ver = esc(pkg_dict['luci-app-' + this.appName] || _('not installed'));
        }
        zap_ver = (typeof(zap_ver) === 'string') ? zap_ver.trim() : '';
        let zap_shown = zap_ver ? esc(zap_ver) + ' ' + _('(upstream release)') : pkg_ver;
        let auto_upd = (autoupdate == '1') ? _('Enabled') : _('Disabled');

        let td_name_width = 40;
        let td_name_style = `style="width: ${td_name_width}%; min-width:${td_name_width}%; max-width:${td_name_width}%;"`;
        let main = [
            [ _('Service daemons status'),  svc_daemons  ],
            [ _('Service autorun status'),  svc_autorun  ],
            [ _('zapret2 version'),         zap_shown    ],
        ], more = [ ];
        if (ext && ext.LATEST) {
            let latest = esc(ext.LATEST);
            if (ext.LATEST_CMP == 'L') {
                latest = mklabel('updating', latest + ' ' + _('available')) + ' ' + _('(Upgrade… button below)');
            } else if (ext.LATEST_CMP == 'E') {
                latest += ' &mdash; ' + _('up to date');
            }
            main.push([ _('Latest upstream release'), latest ]);
        } else if (ext && ext.LATEST_CHECKING) {
            main.push([ _('Latest upstream release'), _('checking...') ]);
        }
        if (ext && ext.SAFE_APPLY && ext.SAFE_APPLY.startsWith('armed')) {
            main.push([ _('Pending apply'), mklabel('starting', _('waiting for confirmation')) ]);
        }
        if (ext && ext.CHANGE) {
            let c = ext.CHANGE.split('|');
            let when = esc(new Date(+c[1] * 1000).toLocaleString());
            let lost = (c[4] || '').split(',').filter(d => /^[A-Za-z0-9.-]+$/.test(d));
            if (c[0] == 'done' && lost.length)
                main.push([ _('After the config change'), '<span style="color:#c00; font-weight: bold;">' +
                    _('%s: these opened before it and do not open now: %s. "Roll back the config" below returns the previous one.').format(when, lost.join(', ')) + '</span>' ]);
            else if (c[0] == 'done')
                more.push([ _('After the config change'), _('%s: all %s sites that opened before it still open').format(when, esc(c[3])) ]);
            else
                more.push([ _('After the config change'), _('%s: %s sites opened before it, checking them again').format(when, esc(c[2])) ]);
        }
        if (ext && ext.WATCH) {
            let w = ext.WATCH.split(' '), bad = w.slice(3);
            let when = new Date(+w[0] * 1000).toLocaleString();
            main.push([ _('Scheduled check'), bad.length
                ? '<span style="color:#c00; font-weight: bold;">' + _('%s: %s of %s sites open, not opening: %s').format(esc(when), esc(w[1]), esc(w[2]), bad.filter(d => /^[A-Za-z0-9.-]+$/.test(d)).join(', ')) + '</span>'
                : _('%s: all %s sites open').format(esc(when), esc(w[2])) ]);
        }
        if (ext && ext.AUTOHOST !== undefined) {
            main.push([ _('Auto host list entries'), esc(ext.AUTOHOST) ]);
        }
        more.push([ _('CPU architecture'), esc(pkg_arch) ]);
        if (ext && ext.NFQWS2_VERSION) {
            more.push([ _('nfqws2 binary'), esc(ext.NFQWS2_VERSION.replace(/^github version /, '')) ]);
        }
        if (ext && ext.daemons && ext.daemons.length) {
            more.push([ _('nfqws2 processes'), ext.daemons.map(d =>
                'pid ' + esc(d.pid) + ', ' + Math.round(parseInt(d.rss, 10) / 1024 * 10) / 10 + ' MB, ' +
                _('up') + ' ' + this.fmtUptime(d.up)).join('<br>') ]);
        }
        if (ext && ext.BACKUP) {
            more.push([ _('Saved for rollback'), esc(ext.BACKUP) ]);
        }
        more.push(
            [ _('LuCI application'),        luci_ver     ],
        );
        if (ext && ext.PODKOP) {
            let pk = ext.PODKOP.split('|');
            let set = esc([ pk[0], pk[1] ].filter(x => x && x != '-').join(' '));
            let want = pk[2]
                ? _('UDP, %s (the encrypted DNS already running on this router: %s)').format(esc(pk[2]), esc(pk[3] || ''))
                : _('DoH or DoT (providers replace the answers of plain DNS from an outside server)');
            let red = t => '<span style="color:#c00; font-weight: bold;">' + t + '</span>';
            let txt;
            switch (pk[4]) {
            case 'ok':       txt = _('%s: correct, it answers').format(set); break;
            case 'untested': txt = _('%s: encrypted, not checked from here').format(set); break;
            case 'noanswer': txt = red(_('%s: no answer').format(set)) + '<br>' + _('Set: %s').format(want); break;
            case 'plain':    txt = red(_('%s: plain DNS from an outside server, providers replace its answers').format(set)) + '<br>' + _('Set: %s').format(want); break;
            default:         txt = _('Not set in Podkop. Set: %s').format(want);
            }
            more.push([ _('DNS for Podkop'), txt ]);
        }
        let rows = part == 'main' ? main : part == 'more' ? more : main.concat(more);
        let out = '<table class="table">';
        for (let i = 0; i < rows.length; i++) {
            out += `
                    <tr class="tr">
                        <td class="td left" ${td_name_style}>${rows[i][0]}:</td>
                        <td class="td left">${rows[i][1]}</td>
                    </tr>`;
        }
        out += '</table>';
        return out;
    },

    getLineCount: function(mstr) {
        let count = 0;
        let c = '\n'.charAt(0);
        for (let i = 0; i < mstr.length; ++i) {
            if (c === mstr.charAt(i)) {
                ++count;
            }
        }
        return count;
    },

    fileEditDialog: baseclass.extend({
        __init__: function(opts = {})
        {
            Object.assign(this, {
                file: '',
                title: '',
                desc: '',
                aux: '',
                rows: 10,
                callback: null,
                file_exists: false,
                setperm: 644,
            }, opts);
            env_tools.load_env(this);   // the paths of the helper scripts
        },

        load: function() {
            return L.resolveDefault(fs.read(this.file), '');
        },

        render: function(content) {
            let descr = this.desc;
            if (this.aux)
                descr += '<br />' + this.aux;
            ui.showModal(this.title, [
                E('div', { 'class': 'cbi-section' }, [
                    E('div', { 'class': 'cbi-section-descr' }, descr),
                    E('div', { 'class': 'cbi-section' },
                        E('p', {},
                            E('textarea', {
                                'id': 'widget.modal_content',
                                'class': 'cbi-input-textarea',
                                'style': 'width:100% !important',
                                'rows': this.rows,
                                'wrap': 'off',
                                'spellcheck': 'false',
                            },
                            content)
                        )
                    ),
                ]),
                E('div', { 'class': 'right' }, [
                    E('button', {
                        'class': 'btn',
                        'click': ui.hideModal,
                    }, _('Dismiss')),
                    ' ',
                    E('button', {
                        'id': 'btn_save',
                        'class': 'btn cbi-button-positive important',
                        'click': ui.createHandlerFn(this, this.handleSaveAdv),
                    }, _('Save')),
                ]),
            ]);
        },

        writeAdv: async function(fileName, data, chunkSize = 8000)
        {
            let tmpFile = fileName + '.tmp';
            try {
                for (let wsize = 0; wsize <= data.length; wsize += chunkSize) {
                    let chunk = data.slice(wsize, wsize + chunkSize);
                    if (wsize > 0 && chunk.length == 0) {
                        break;  // EOF
                    }
                    let res = await fs.exec(this.uiHelperPath, [ 'put', fileName, (wsize === 0) ? 'new' : 'append', chunk ]);
                    if (res.code !== 0) {
                        throw new Error('write failed, rc = ' + res.code + ' ' + (res.stderr || '').trim());
                    }
                }
                let res = await fs.exec(this.uiHelperPath, [ 'commit', fileName, '' + (this.setperm || 644) ]);
                if (res.code != 0) {
                    throw new Error('commit failed, rc = ' + res.code + ' ' + (res.stderr || '').trim());
                }
            } catch(e) {
                try {
                    await fs.exec(this.uiHelperPath, [ 'drop', fileName ]);
                } catch(e2) {
                }
                throw e;
            }
            return fs.stat(fileName);
        },

        handleSaveAdv: async function(ev)
        {
            let txt = document.getElementById('widget.modal_content');
            let value = txt.value.trim().replace(/\r\n/g, '\n');
            if (value.length > 0) {
                value += '\n';
            }
            return this.writeAdv(this.file, value).then(async rc => {
                txt.value = value;
                ui.addNotification(null, E('p', _('Contents have been saved.')), 'info');
                if (this.callback) {
                    return this.callback(rc);
                }
            }).catch(e => {
                ui.addNotification(null, E('p', _('Unable to save the contents') + ': %s'.format(e.message)));
            }).finally(() => {
                ui.hideModal();
            });
        },

        error: function(e) {
            if (!this.file_exists && e instanceof Error && e.name === 'NotFoundError') {
                return this.render();
            } else {
                ui.showModal(this.title, [
                    E('div', { 'class': 'cbi-section' },
                        E('p', {}, _('Unable to read the contents') + ': %s'.format(e.message))
                    ),
                    E('div', { 'class': 'right' },
                        E('button', {
                            'class': 'btn',
                            'click': ui.hideModal,
                        }, _('Dismiss'))
                    ),
                ]);
            }
        },

        show: function() {
            ui.showModal(null,
                E('p', { 'class': 'spinning' }, _('Loading'))
            );
            this.load().then(content => {
                ui.hideModal();
                return this.render(content);
            }).catch(e => {
                ui.hideModal();
                return this.error(e);
            });
        },
    }),

    longstrEditDialog: baseclass.extend({
        __init__: function(opts = {})
        {
            Object.assign(this, {
                cfgsec: '',
                cfgparam: '',
                title: '',
                desc: '',
                rows: 10,
                multiline: false  // may be 2
            }, opts);
            env_tools.load_env(this);
        },

        load: function() {
            let value = uci.get(this.appName, this.cfgsec, this.cfgparam);
            if (typeof(value) === 'string') {
                value = value.trim();
                if (this.multiline == 2) {
                    for (let i = 0; i < 6; i++) {
                        value = value.replace(/\n\t/g, "\n");
                    }
                    value = value.replace(/\n  --/g, "\n--");
                    value = value.replace(/\n --/g, "\n--");
                    value = value.replace(/ --/g, "\n--");
                }
            }
            return value;
        },

        render: function(content) {
            ui.showModal(this.title, [
                E('div', { 'class': 'cbi-section' }, [
                    E('div', { 'class': 'cbi-section-descr' }, this.desc),
                    E('div', { 'class': 'cbi-section' },
                        E('p', {},
                            E('textarea', {
                                'id': 'widget.modal_content',
                                'class': 'cbi-input-textarea',
                                'style': 'width:100% !important',
                                'rows': this.rows,
                                'wrap': 'off',
                                'spellcheck': 'false',
                            },
                            content)
                        )
                    ),
                ]),
                E('div', { 'class': 'right' }, [
                    E('button', {
                        'class': 'btn',
                        'click': ui.hideModal,
                    }, _('Dismiss')),
                    ' ',
                    E('button', {
                        'id': 'btn_save',
                        'class': 'btn cbi-button-positive important',
                        'click': ui.createHandlerFn(this, this.handleSaveAdv),
                    }, _('Save')),
                ]),
            ]);
        },

        handleSaveAdv: function(ev) {
            let txt = document.getElementById('widget.modal_content');
            let value = txt.value.trim();
            if (/["`$]|\\$/.test(value)) {
                alert(_('Unable to save the contents') + ':\n' + _('text cannot contain quotes, backticks or $'));
                return false;
            }
            if (this.multiline) {
                value = value.replace(/\r/g, '');
                if (value != "" && value != "\t") {
                    value = '\n' + value + '\n';
                }
            } else {
                value = value.replace(/\r\n/g, ' ');
                value = value.replace(/\r/g, ' ');
                value = value.replace(/\n/g, ' ');
                value = value.trim();
            }
            if (value == "") {
                value = "\t";
            }
            value = value.replace(/˂/g, '<');
            value = value.replace(/˃/g, '>');
            try {
                let elem = document.getElementById("widget.cbid." + this.appName + ".config._" + this.cfgparam);
                if (elem) {
                    elem.textContent = value.trim();
                }
            } catch(e) {
                console.error('ERROR: cannot find elem for ' + this.cfgsec + '.' + this.cfgparam);
            }
            uci.set(this.appName, this.cfgsec, this.cfgparam, value);
            uci.save().then(ui.hideModal);
        },

        error: function(e) {
            let msg = (typeof(e) == 'object') ? e.message : '' + e;
            ui.showModal(this.title, [
                E('div', { 'class': 'cbi-section' },
                    E('p', {}, _('Unable to read the contents') + ': %s'.format(msg))
                ),
                E('div', { 'class': 'right' },
                    E('button', {
                        'class': 'btn',
                        'click': ui.hideModal,
                    }, _('Dismiss'))
                ),
            ]);
        },

        show: function() {
            ui.showModal(null,
                E('p', { 'class': 'spinning' }, _('Loading'))
            );
            L.resolveDefault(this.load(), null)
            .then(content => {
                ui.hideModal();
                return this.render(content);
            }).catch(e => {
                ui.hideModal();
                return this.error(e);
            })
        },
    }),

    isModalActive: function()
    {
        return document.body.classList.contains('modal-overlay-active');
    },

    execAndRead: async function({ cmd = [ ], log = '', logArea = null, callback = null, ctx = null, hiderow = [ ] } = {})
    {
        function appendLog(msg, end = '\n')
        {
            logArea.value += msg + end;
            logArea.scrollTop = logArea.scrollHeight;
        }
        function fixLogEnd()
        {
            if (logArea.value && logArea.value.slice(-1) != '\n') {
                appendLog('');
            }
        }
        let hide_rows = Array.isArray(hiderow) ? hiderow : [ hiderow ];
        const logFile = log;
        const rcFile = logFile + '.rc';
        const uiHelper = this.uiHelperPath;
        try {
            await fs.exec(this.uiHelperPath, [ 'rm', logFile, rcFile ], null);
        } catch (e) {
            return callback.call(ctx, 500, 'ERROR: Failed to clear output file');
        }
        let execRetCode = -1;
        let opt_list = [ logFile ];
        try {
            opt_list.push(...cmd);
            fs.exec(this.scriptExecPath, opt_list, null)
            .then( (res) => {
                if (execRetCode < 0) {
                    execRetCode = res.code;
                    fixLogEnd();
                    if (res.code == 0) {
                        appendLog('Process started....');
                    } else {
                        if (res.stdout) appendLog(res.stdout);
                        appendLog('ERROR: process not executed! ret_code = ' + res.code);
                    }
                }
            }).catch( (e) => {
                console.log('ERROR: execAndRead: process not exec: ' + e.message);
                execRetCode = -100;
            });
        } catch (e) {
            return callback.call(ctx, 520, 'ERROR: Failed on execute process: ' + e.message);
        }
        let lastLen = 0;
        let retCode = -2;  // rc file not found
        return await new Promise(async (resolve, reject) => {
            let ticks = 0;
            async function epoll()
            {
                ticks += 1;
                try {
                    if (retCode < 0) {
                        let rc = await fs.exec(uiHelper, [ 'cat', rcFile ], null);
                        if (rc.code != 0) {
                            if (ticks >= 2) {
                                fixLogEnd();
                                resolve(callback.call(ctx, 542, 'ERROR: Failed on read process rc-file: code = ' + rc.code));
                                return;
                            }
                        }
                        if (rc.code == 0) {
                            if (rc.stdout) {
                                retCode = parseInt(rc.stdout.trim(), 10);
                            } else {
                                retCode = -1;  // rc file exists, but empty
                            }
                        }
                        if (retCode <= -2) {
                            setTimeout(epoll, 500);
                            return;  // skip first step with error
                        }
                    }
                    if (retCode < 0 && !shown(logArea)) {
                        setTimeout(epoll, 500);
                        return;
                    }
                    let res = await fs.exec(uiHelper, [ 'cat', logFile ], null);
                    if (res.code != 0) {
                        fixLogEnd();
                        resolve(callback.call(ctx, 546, 'ERROR: Failed on read process log: code = ' + res.code));
                        return;
                    }
                    if (execRetCode < 0) {
                        execRetCode = 9999;
                        appendLog('Process started...');
                    }
                    if (res.code == 0 && res.stdout && res.stdout.length > lastLen) {
                        let log = res.stdout.slice(lastLen);
                        hide_rows.forEach(re => {
                            log = log.replace(re, '');
                        });
                        appendLog(log, '');
                        lastLen = res.stdout.length;
                    }
                    if (retCode >= 0) {
                        fixLogEnd();
                        if (retCode == 0) {
                            resolve(callback.call(ctx, 0, res.stdout || ''));
                            return;
                        }
                        resolve(callback.call(ctx, retCode, 'ERROR: Process failed with error ' + retCode));
                        return;
                    }
                    setTimeout(epoll, 500);
                } catch (e) {
                    let skip_err = false;
                    if (e.message?.includes('RPC call to file/exec failed with error -32000: Object not found')) {
                        skip_err = true;
                    }
                    if (e.message?.includes('XHR request timed out')) {
                        skip_err = true;
                    }
                    if (skip_err) {
                        console.warn('WARN: execAndRead: ' + e.message);
                        setTimeout(epoll, 500);
                        return;  // goto next epoll iteration
                    }
                    fixLogEnd();
                    let errtxt = 'ERROR: execAndRead: ' + e.message;
                    errtxt    += 'ERROR: execAndRead: ' + e.stack?.trim().split('\n')[0];
                    callback.call(ctx, 540, errtxt);
                    reject(e);
                }
            }
            epoll();
        });
    },

    POLLER: baseclass.extend({
        __init__: function(opts = { })
        {
            Object.assign(this, {
                interval: 1000, // milliseconds
                func: null,
                active: false,
                running: false,
            }, opts);
            env_tools.load_env(this);
            this.ticks = 0;
            this.timer = null;
            this.mode = 0;
        },

        init: function(func, interval = null, view = null)
        {
            this.func = func;
            if (interval) {
                this.interval = interval;
            }
            this.view = view;
            if (view) onShow(view, () => this.kick());
        },

        kick: function()
        {
            if (this.active && !this.running) this.step();
        },

        start: function(delay = 0)
        {
            if (this.active) {
                return;
            }
            this.ticks = 0;
            this.active = true;
            if (delay === null) {
                this.step();
                delay = this.interval;
            }
            this.timer = window.setTimeout(this.step.bind(this), delay);
            return true;
        },

        stop: function()
        {
            this.active = false;
            if (this.timer) {
                window.clearTimeout(this.timer);
                this.timer = null;
            }
        },

        step: function()
        {
            if (!this.active) {
                return;
            }
            if (this.timer) {
                window.clearTimeout(this.timer);
            }
            if (this.mode == 1 && this.running) {
                this.timer = window.setTimeout(this.step.bind(this), 100);
                return;
            }
            if (this.view && !shown(this.view)) {
                this.timer = window.setTimeout(this.step.bind(this), this.interval);
                return;
            }
            this.ticks += 1;
            this.running = true;
            Promise.resolve(this.func()).finally((function() {
                if (this.mode == 0) {
                    this.running = false;
                }
                this.timer = null;
                if (this.active) {
                    this.timer = window.setTimeout(this.step.bind(this), this.interval);
                }
            }).bind(this));
        },

        stopAndWait: async function(interval = 50)
        {
            this.stop();
            if (!this.running) {
                return;
            }
            return new Promise((resolve) => {
                if (!this.running) {
                    return resolve();
                }
                const timer = setInterval(() => {
                    if (!this.running) {
                        clearInterval(timer);
                        resolve();
                    }
                }, interval);
            });
        },
    }),

    createHandlerFnEx: function(ctx, fn, opts = { }, ...args)
    {
        if (typeof(fn) === 'string') {
            fn = ctx[fn];
        }
        if (typeof(fn) !== 'function') {
            return null;
        }
        const {
            callback = null,   // callback(btn, result, error)
            keepDisabled = false,
            noSpin = false
        } = opts;
        return L.bind(function() {
            const btn = arguments[args.length].currentTarget;
            if (!noSpin) {
                btn.classList.add('spinning');
            }
            btn.disabled = true;
            if (btn.blur) btn.blur();
            let result, error;
            return Promise
                .resolve()
                .then(() => fn.apply(ctx, arguments))
                .then(r => { result = r; })
                .catch(e => { error = e; })
                .finally(() => {
                    if (!noSpin) {
                        btn.classList.remove('spinning');
                    }
                    if (!keepDisabled) {
                        btn.disabled = false;
                    }
                    if (typeof(callback) === 'function') {
                        callback.call(ctx, btn, result, error);
                    }
                    if (error) {
                        throw error;
                    }
                });
        }, ctx, ...args);
    },
});
