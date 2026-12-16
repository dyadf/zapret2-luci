'use strict';
'require baseclass';
'require fs';
'require uci';
'require ui';
'require view.zapret2.tools as tools';

const btn_style_action   = tools.BTN.action;
const btn_style_positive = tools.BTN.positive;
const btn_style_warning  = tools.BTN.negative;

const PROFILES = [
    { id: 'tls',    title: _('General TLS profile'), def: 'rutracker.org,rutor.info,nnmclub.to,x.com,discord.com,www.linkedin.com,www.instagram.com,www.facebook.com,soundcloud.com,www.patreon.com,signal.org,medium.com',
      descr: _('Every TLS site without its own profile. Use domains that are blocked without zapret2 (blockcheck2 scans the first one).') },
    { id: 'google', title: _('Google profile'),      def: 'www.youtube.com,i.ytimg.com,yt3.ggpht.com,youtubei.googleapis.com,youtube.googleapis.com', old: 'www.youtube.com,i.ytimg.com,yt3.ggpht.com', gv: true,
      descr: _('Hosts of zapret-hosts-google.txt (YouTube). The domains must be in that list, otherwise the profile is not used.') },
    { id: 'quic',   title: _('QUIC profile'),        def: 'www.youtube.com,discord.com,cloudflare.com',
      descr: _('HTTP/3.') },
    { id: 'voice',  title: _('Discord voice'),       def: '', nodoms: true,
      descr: _('Voice calls in Discord: the first packet of a call (IP Discovery) goes to the voice servers Discord names as the nearest; an answer means the call can connect. A strategy found here goes into a voice profile (UDP 19294-19344, 50000-50100), made in front of the others when NFQWS2_OPT has none.') },
    { id: 'vtls',   title: _('Discord voice, TLS'),  def: '', nodoms: true, nomodule: true,
      descr: _('The control connection of a Discord call: a WebSocket over TLS to *.discord.media on the ports 2053, 2083, 2087, 2096 and 8443 of the same voice servers. The check does what the Discord client does: TLS under a voice gateway name, the WebSocket upgrade, and the first message of the gateway (Hello). A strategy found here goes into the TLS profile of those ports (discord_tls of the preset), made in front of the others when NFQWS2_OPT has none.') },
];

const CDN_FILES = [
    'cdnjs.cloudflare.com/ajax/libs/three.js/r128/three.min.js',
    'cdn.jsdelivr.net/npm/vue@3.4.21/dist/vue.global.prod.js',
    'cdn.akamai.steamstatic.com/steam/apps/570/ss_ad8eee787704745ccdecdfde3a5cd2733704898d.1920x1080.jpg',
    'upload.wikimedia.org/wikipedia/commons/thumb/3/3f/Fronalpstock_big.jpg/1280px-Fronalpstock_big.jpg',
    'yastatic.net/jquery/3.3.1/jquery.min.js',
];

const CAT_LOG = '/tmp/zapret2.d/catalog.log';
const DNS_SCRIPT = '/usr/libexec/zapret2-luci/encrypted-dns.sh';

const esc = (x) => ('' + (x == null ? '' : x)).replace(/&/g, '&amp;').replace(/</g, '&lt;');

let circularOf = function(a, b, nld) {
    let tag = (s, k) => s.split(/\s+/).filter(t => t).map(t => /^--lua-desync=/.test(t) ? t + ':strategy=' + k : t).join(' ');
    return '--out-range=-s34228 --in-range=-s5556 --lua-desync=circular:fails=1' + (nld ? ':nld=' + nld : '') + ' --in-range=x ' + tag(a, 1) + ' ' + tag(b, 2);
};

let select = function(opts, def) {
    return E('select', { 'class': 'cbi-input-select' }, opts.map(o =>
        E('option', { 'value': o[0], 'selected': (o[0] == def) ? 'selected' : null }, o[1])));
};

let info = function(...t) {
    return tools.tip(t.filter(x => x).join('\n\n'));
};

let dnsFold = { };

let dnsBlock = function(bad, none, checked, dl, dnsx, plain, enc, open, key) {
    let ok = (a) => a.filter(x => x[1] == 'ok').map(x => x[0]);
    let doh = ok(dnsx.doh), dot = ok(dnsx.dot);
    let howto = _('How to get honest DNS answers depends on the provider:') + '\n' +
        '• ' + _('it replaces the answers of its own DNS server only: any public server helps, even plain 8.8.8.8;') + '\n' +
        '• ' + _('it replaces answers on port 53 whatever the server: only encrypted DNS helps - DoH (port 443) or DoT (port 853);') + '\n' +
        '• ' + _('it also blocks DoT or the known DoH servers: take one that answers from this router, or DoH by address (https://1.1.1.1/dns-query, https://8.8.8.8/resolve) - it sends no server name;') + '\n' +
        '• ' + _('all encrypted DNS is blocked: let zapret2 open the DoH server (its name in a profile), or use DNSCrypt.') + '\n\n' +
        _('Devices with their own secure DNS (a browser setting, Android Private DNS) do not use the router DNS, but the checks on the router do.');
    let where = (enc && enc.gl) ? _('GL.iNet panel: Network → DNS → Encrypted DNS (DNS over HTTPS or TLS).') :
        _('OpenWrt: the package https-dns-proxy (DoH) points dnsmasq at itself; stubby for DoT.');
    let found = [ ];
    if (checked) {
        found.push(doh.length ? _('DoH answers from this router: %s.').format(doh.join(', ')) : _('No DoH server answered from this router.'));
        found.push(dot.length ? _('DoT (port 853) gets through to: %s.').format(dot.join(', ')) : _('DoT (port 853) gets through to none of the tried servers.'));
        if (plain && plain.state == 'tampered') found.push(_('Plain DNS (port 53) is replaced even on the way to 8.8.8.8: another plain server does not help.'));
        else if (plain && plain.state == 'clean') found.push(_('Plain DNS to 8.8.8.8 answers right: the provider replaces only the answers of its own server.'));
    }
    if (bad.length) {
        let fx = bad.filter(x => x.fix), nf = bad.filter(x => !x.fix);
        let free = fx.filter(x => (open || [ ]).includes(x.d)).map(x => x.d);
        let det = bad.map(x => _('%s: the router gives %s, the encrypted resolvers %s').format(x.d, x.r || _('no address'), x.x || '-') +
            (x.fix ? ' - ' + _('measured at %s').format(x.fix) : '')).join('\n');
        let svc = (enc && enc.svc.length) ? _('An encrypted DNS service runs on the router (%s), but the router does not give its answers: dnsmasq still asks another server.').format(enc.svc.join(', ')) : '';
        let body = [ ];
        if (nf.length) body.push(E('br'), _('Domains: %s. The provider replaces DNS answers: every probe of these domains went to a wrong address, so no strategy can open them and their numbers here are not real.').format(nf.map(x => x.d).join(', ')));
        if (fx.length) body.push(E('br'), _('Domains: %s. The provider replaces DNS answers. They were measured at the addresses the encrypted resolvers give, so their numbers are real - but the devices reach them only after the router resolves through an encrypted server.').format(fx.map(x => x.d).join(', ')));
        if (free.length) body.push(E('br'), _('%s open without any strategy at the right address: only DNS keeps them closed.').format(free.join(', ')));
        if (none && !nf.length) body.push(E('br'), _('Even at the right addresses no strategy opened any blocked domain: most likely the sites are blocked by address - zapret2 cannot help there, a VPN or a proxy can.'));
        let title = (!none ? _('The router DNS gives wrong addresses') :
                nf.length ? _('No strategy opened any blocked domain: the router DNS gives wrong addresses') :
                _('No strategy opened any blocked domain, not even at the right addresses')) + ' (' + bad.map(x => x.d).join(', ') + ')';
        let resultBox = E('div', { 'class': 'cbi-section-descr' }, '');
        let installDns = async (protocol, button) => {
            button.disabled = true;
            resultBox.textContent = _('Installing the encrypted DNS service…');
            try {
                let result = await fs.exec(DNS_SCRIPT, [ 'setup', protocol ]);
                if (result.code != 0) throw new Error(result.stderr || result.stdout || _('Installation failed'));
                resultBox.textContent = result.stdout || _('Installation started');
                let finished = false;
                for (let i = 0; i < 300; i++) {
                    await new Promise(resolve => setTimeout(resolve, 1000));
                    let status = await fs.exec(DNS_SCRIPT, [ 'status' ]);
                    let state = Object.fromEntries((status.stdout || '').split('\n').filter(line => line.includes('=')).map(line => line.split(/=(.*)/s).slice(0, 2)));
                    if (state.LAST) resultBox.textContent = state.LAST;
                    if (state.BUSY == '0') {
                        resultBox.textContent = state.RC == '0' ? (state.LAST || _('Installation finished')) : (state.LAST || _('Installation failed'));
                        finished = true;
                        break;
                    }
                }
                if (!finished) resultBox.textContent = _('Installation is still running. Check this warning again for the result.');
            }
            catch (e) {
                resultBox.textContent = _('Installation failed: %s').format(e.message || e);
            }
            finally {
                button.disabled = false;
            }
        };
        let dnsSetup = !(enc && enc.gl) ? E('div', { 'class': 'cbi-section-descr' }, [
            E('p', {}, _('Test the DNS servers included in this package with real DNS queries, configure the first resolver that also passes the router’s local DNS check.')),
            tools.btnRow([
                E('button', { 'class': tools.BTN.action, 'click': (ev) => installDns('auto', ev.currentTarget) }, _('Choose and configure a working encrypted DNS server')),
            ]),
            resultBox,
        ]) : null;
        return E('div', { 'class': 'cbi-section-descr', 'style': 'border-left: 3px solid #c00; padding-left: .6em;' }, tools.fold(title, [
            info(det, howto) ].concat(body, [
            E('br'), E('b', {}, nf.length ? _('First make the router resolve through an encrypted server, then run the selection again.') :
                _('Make the router resolve through an encrypted server: until then these domains do not open on the devices, whatever the strategy.')), ' ', where,
            svc ? E('br') : '', svc,
            found.length ? E('br') : '', found.join(' '),
            dnsSetup ? E('br') : '', dnsSetup ]), false, dnsFold, key));
    }
    let unk = dl.filter(x => x.v == 'unknown');
    let why = !checked ? _('DNS was not checked in this run: if the provider replaces DNS answers, every strategy fails like this - check DNS first (Diagnostics, DNS check).') :
        unk.length ? _('The router could not compare its DNS answers for %s with an encrypted resolver: check DNS first (Diagnostics, DNS check) - if the provider replaces them, every strategy fails like this.').format(unk.map(x => x.d).join(', ')) :
        _('DNS is not the cause: the router answers like the encrypted resolvers. Most likely the sites are blocked by address - zapret2 cannot help there, a VPN or a proxy can.');
    return E('div', { 'class': 'cbi-section-descr', 'style': 'border-left: 3px solid #c60; padding-left: .6em;' }, [
        E('b', {}, _('No strategy opened any blocked domain of this profile.')), ' ', info(howto, where),
        E('br'), why,
        (checked && unk.length) ? E('br') : '', (checked && unk.length) ? found.join(' ') : '' ]);
};

let field = function(title, elems, descr) {
    return E('div', { 'class': 'cbi-value' }, [
        E('label', { 'class': 'cbi-value-title' }, descr ? [ title, ' ', info(descr) ] : title),
        E('div', { 'class': 'cbi-value-field' }, elems),
    ]);
};

let confirmSelect = function() {
    return select([ 1, 3, 5, 10, 15, 20, 30 ].map(n => [ '' + n, '' + n ]), '5');
};

let confirmNote = function() {
    return _('How many of the best strategies of this profile are checked again alone at the end, with at least 3 full page loads per domain, until that many work every time (the strategy in use is always checked too). More = a surer choice and a longer run: about a minute per TLS strategy.');
};

const H3_SCRIPT = '/usr/libexec/zapret2-luci/curl-h3.sh';

let h3Widget = function(onShow) {
    let box = E('div', {});
    let parse = (txt) => {
        let o = { };
        (txt || '').split('\n').forEach(l => { let i = l.indexOf('='); if (i > 0) o[l.substring(0, i)] = l.substring(i + 1); });
        return o;
    };
    let render = async () => {
        let r = await L.resolveDefault(fs.exec(H3_SCRIPT, [ 'ensure' ]), null);
        r = await L.resolveDefault(fs.exec(H3_SCRIPT, [ 'status' ]), null);
        let st = parse(r && r.stdout);
        let nodes = [ ];
        if (!r || st.HTTP3 == '1') {
            box.replaceChildren();
            if (onShow) onShow(false);
            return;
        }
        if (st.BUSY == '1') {
            nodes.push(E('em', {}, _('Installing curl with HTTP/3 automatically...') + (st.LAST ? ' ' + st.LAST : '')));
            window.setTimeout(render, 2000);
        } else {
            nodes.push(E('div', { 'style': 'color:#c60' }, _('The curl of the router has no HTTP/3 (OpenWrt builds it without): QUIC strategies cannot be measured.')));
            if (st.ARCH == 'unsupported' || !st.ARCH) {
                nodes.push(E('div', {}, _('There is no ready-made curl with HTTP/3 for this CPU.')));
            } else {
                if (st.RC && st.RC != '0' && st.LAST) {
                    nodes.push(E('div', { 'style': 'color:#c00' }, _('Automatic HTTP/3 curl installation failed: %s. Reinstall the package after fixing the cause.').format(st.LAST)));
                }
                nodes.push(E('div', {}, _('The package starts this setup automatically. The router curl stays unchanged.')));
            }
        }
        box.replaceChildren(...nodes);
        if (onShow) onShow(true);
    };
    render();
    return box;
};

let h3Row = function(fieldFn) {
    let row = null;
    let box = h3Widget(on => { if (row) row.style.display = on ? '' : 'none'; });
    row = fieldFn(_('HTTP/3'), [ box ]);
    if (!box.firstChild) row.style.display = 'none';
    return row;
};

const SHARED = { };

return baseclass.extend({
    h3Row: function(fieldFn) { return h3Row(fieldFn); },
    confirmSelect: function() { return confirmSelect(); },
    confirmNote: function() { return confirmNote(); },

    viewDef: function(mode)
    {
        let def = {
            mode: mode,
            POLL: new tools.POLLER( { } ),

            load: function()
            {
                return tools.baseLoad(this, (data) => {
                    tools.load_feat_env();
                    return Promise.all([
                        L.resolveDefault(fs.exec(tools.autotunePath, [ 'status', mode ]), null),
                        L.resolveDefault(fs.exec(tools.catalogPath, [ 'status' ]), null),
                        (mode == 'catalog') ? L.resolveDefault(fs.exec(tools.catalogPath, [ 'sources' ]), null) : null,
                        tools.loadPrefs(mode),
                        L.resolveDefault(fs.exec(tools.autotunePath, [ 'profiles', 'voice' ]), null),
                        tools.loadPrefs('selection'),
                    ]).then(([ res, cat, src, prefs, own, psel ]) => {
                        data.prefs = prefs;
                        data.prefsSel = psel;
                        this.setProfs(own, data);
                        data.at_state = (res && res.stdout) ? res.stdout.trim() : '';
                        data.catalog = (cat && cat.code == 0) ? tools.parseStatusInfo(cat.stdout) : { };
                        let ls = (cat && cat.stdout) ? cat.stdout.split('\n') : [ ];
                        data.catalog.sources = ls.filter(l => l.startsWith('SRC=')).map(l => l.substring(4).split('|'));
                        data.catalog.why = ls.filter(l => l.startsWith('WHY=')).map(l => l.substring(4).split('|'));
                        data.sources = (src && src.code == 0) ? src.stdout.trim().split('\n').filter(l => l).map(l => l.split('|')) : [ ];
                        return data;
                    });
                });
            },

            setProfs: function(own, data)
            {
                let lines = ((own && own.stdout) || '').split(String.fromCharCode(10));
                let vl = lines.find(l => l.startsWith('voice|'));
                data.voice = vl ? vl.substring(6).trim() : '';
                this.profs = PROFILES.concat(lines.filter(l => /^p[0-9]+[|]/.test(l)).map(l => {
                    let f = l.split('|');
                    return { id: f[0], own: true, def: '',
                             title: _('Profile %s (%s)').format(f[0].substring(1), f[1] == 'quic' ? 'QUIC' : 'TLS'),
                             descr: _('Your own profile, number %s in NFQWS2_OPT: %s. Enter domains this profile serves (its hostlist or filters must match them, otherwise the profile is not used).').format(f[0].substring(1), f.slice(2).join('|') || '-') };
                }));
            },

            shared: function(data)
            {
                if (!SHARED.fields) {
                    SHARED.owner = this;
                    SHARED.fields = this.buildSelection(data);
                    let elems = { cdn: this.in_cdn, gv_auto: this.cb_gv };
                    this.profs.forEach(p => { elems['use_' + p.id] = this['cb_' + p.id]; elems['domains_' + p.id] = this['in_' + p.id];
                                              elems['confirm_' + p.id] = this['conf_' + p.id]; });
                    let had = data.prefsSel && Object.keys(data.prefsSel).length;
                    let prefs = had ? data.prefsSel : Object.assign({ }, data.prefs || { });
                    this.profs.forEach(p => {
                        let k = 'domains_' + p.id;
                        if (p.old && typeof(prefs[k]) == 'string' && prefs[k].split(/[ ,;]+|[^ -~]+/).filter(x => x).join(',') == p.old) delete prefs[k];
                    });
                    tools.bindPrefs('selection', prefs, elems);
                    if (this.in_google && !('gv_auto' in prefs)) {
                        this.in_google.value = this.in_google.value.split(/[ ,;]+|[^ -~]+/).filter(d => d && !/[.]googlevideo[.]com$/i.test(d)).join(String.fromCharCode(10));
                    }
                    if (this.cb_voice && this.cb_voice.disabled) this.cb_voice.checked = false;
                    this.profs.forEach(p => { let el = this['in_' + p.id]; el.value = el.value.split(/[ ,;]+|[^ -~]+/).filter(x => x).join(String.fromCharCode(10)); });
                } else if (SHARED.owner !== this) {
                    let o = SHARED.owner;
                    this.profs.forEach(p => { [ 'cb_', 'in_', 'conf_' ].forEach(k => { this[k + p.id] = o[k + p.id]; }); });
                    this.cb_gv = o.cb_gv;
                    this.in_cdn = o.in_cdn;
                }
                return SHARED.fields;
            },

            setState: function(txt)
            {
                let state = (txt.match(/^state: (.*)$/m) || [ '', 'never run' ])[1];
                let stage = (txt.match(/^stage: (.*)$/m) || [ '', '' ])[1];
                let files = (txt.match(/^files: (.*)$/m) || [ '', '' ])[1];
                if (files) this.files = files;
                let running = (state == 'running');
                this.running = running;
                this.stateLine.textContent = state + (stage ? ' — ' + stage : '');
                this.btn_start.disabled = running || state == 'busy';
                this.btn_abort.disabled = !running;
                return running || state == 'busy';
            },

            updateCounts: async function()
            {
                let src = this.sel_src.value;
                let names = { quick: _('quick'), standard: _('standard'), force: _('all') };
                let cnt = { };
                {
                    let res = await L.resolveDefault(fs.exec(tools.autotunePath, [ 'count', src ]), null);
                    ((res && res.stdout) || '').split('\n').forEach(l => { let f = l.split('|'); if (f.length == 3) cnt[f[0]] = f; });
                }
                Array.prototype.forEach.call(this.sel_level.options, o => {
                    let f = cnt[o.value];
                    o.textContent = names[o.value] + (f ? ' — ' + _('%s per TLS profile, %s QUIC').format(f[1], f[2]) : '');
                });
            },

            readRun: function(ext)
            {
                if (!this.files || this.files == 'none') return Promise.resolve('');
                let args = (ext == '.log') ? [ 'logtail', mode, '' + tools.LOG_TAIL ] : [ 'view', mode ];
                return L.resolveDefault(fs.exec(tools.autotunePath, args), null).then(r => (r && r.stdout) || '');
            },

            poll: async function()
            {
                let res = await L.resolveDefault(fs.exec(tools.autotunePath, [ 'status', mode ]), null);
                let running = this.setState((res && res.stdout) ? res.stdout : '');
                await this.fillLog();
                await this.renderResults();
                if (!running) {
                    this.POLL.stop();
                }
            },

            fillLog: async function()
            {
                if (!tools.shown(this.logArea)) return;
                let log = await this.readRun('.log');
                if (log == this.lastLog) return;
                this.lastLog = log;
                let atEnd = this.logArea.scrollTop + this.logArea.clientHeight >= this.logArea.scrollHeight - 20;
                this.logArea.value = tools.tailLines(log);
                if (atEnd) this.logArea.scrollTop = this.logArea.scrollHeight;
            },

            fold: function(key, open, summary, content)
            {
                return tools.fold(summary, content, open, this.openState = this.openState || { }, key);
            },

            renderResults: async function()
            {
                let txt = await this.readRun('.res');
                if (txt == this.lastRes) return;
                this.lastRes = txt;
                let lines = (txt || '').trim().split('\n');
                let rows = lines.filter(l => !l.startsWith('#') && l.split('|').length >= 6);
                let notes = { };
                let confirmed = new Set(lines.filter(l => l.startsWith('#confirmed|')).map(l => l.split('|').slice(1).join('|')));
                let sites = { };
                lines.filter(l => l.startsWith('#sites|')).forEach(l => {
                    let f = l.split('|');
                    sites[f[1] + '|' + f.slice(4).join('|')] = { open: +f[2], n: +f[3] };
                });
                let nfail = { };
                lines.filter(l => l.startsWith('#nfail|')).forEach(l => { let f = l.split('|'); nfail[f[1]] = f[2]; });
                let more = { };
                lines.filter(l => l.startsWith('#more|')).forEach(l => { let f = l.split('|'); more[f[1]] = { good: +f[2], bad: +f[3] }; });
                let dead = { };
                lines.filter(l => l.startsWith('#dead|')).forEach(l => { let f = l.split('|'); (dead[f[1]] = dead[f[1]] || [ ]).push(f[2]); });
                let dnsOf = { }, dnsx = { doh: [ ], dot: [ ] }, dnsPlain = null, dnsEnc = null;
                lines.filter(l => l.startsWith('#dns|')).forEach(l => { let f = l.split('|');
                    (dnsOf[f[1]] = dnsOf[f[1]] || [ ]).push({ d: f[2], v: f[3], r: f[4] || '', x: f[5] || '', pl: f[6] || '' }); });
                let dnsFix = { };
                lines.filter(l => l.startsWith('#dnsfix|')).forEach(l => { let f = l.split('|'); dnsFix[f[1]] = (f[2] || '').split(',').join(', '); });
                Object.values(dnsOf).forEach(a => a.forEach(x => { x.fix = dnsFix[x.d] || ''; }));
                lines.filter(l => l.startsWith('#dnsdoh|')).forEach(l => { let f = l.split('|'); dnsx.doh.push([ f[1], f[2] ]); });
                lines.filter(l => l.startsWith('#dnsdot|')).forEach(l => { let f = l.split('|'); dnsx.dot.push([ f[1], f[2] ]); });
                lines.filter(l => l.startsWith('#dnsplain|')).forEach(l => { let f = l.split('|'); dnsPlain = { state: f[1], doms: f[2] || '' }; });
                lines.filter(l => l.startsWith('#dnsenc|')).forEach(l => { let f = l.split('|'); dnsEnc = { svc: (f[1] || '').split(',').filter(x => x), gl: f[2] == '1' }; });
                let dnsChecked = dnsx.doh.length > 0;
                let domsOf = { };
                lines.filter(l => l.startsWith('#doms|')).forEach(l => {
                    let f = l.split('|');
                    domsOf[f[1] + '|' + f.slice(3).join('|')] = f[2].split(',').filter(d => d);
                });
                let allSites = (pid, st) => { let x = sites[pid + '|' + st]; return x ? (x.n > 0 && x.open == x.n) : null; };
                let t1620 = { };
                lines.filter(l => l.startsWith('#1620|')).forEach(l => {
                    let f = l.split('|');
                    t1620[f[1] + '|' + f.slice(4).join('|')] = { pass: +f[2], tested: +f[3] };
                });
                let brw = { };
                lines.filter(l => l.startsWith('#browser|')).forEach(l => {
                    let f = l.split('|');
                    brw[f[1] + '|' + f.slice(4).join('|')] = { pass: +f[2], tested: +f[3] };
                });
                let player = { };
                lines.filter(l => l.startsWith('#player|')).forEach(l => {
                    let f = l.split('|');
                    player[f[1] + '|' + f.slice(6).join('|')] = { bp: +f[2], bn: +f[3], hp: +f[4], hn: +f[5] };
                });
                let hard = { }, hardn = { };
                lines.filter(l => l.startsWith('#hard|')).forEach(l => { let f = l.split('|'); hard[f[1]] = f[2].split(',').filter(d => d); });
                lines.filter(l => l.startsWith('#hardn|')).forEach(l => {
                    let f = l.split('|');
                    hardn[f[1] + '|' + f.slice(4).join('|')] = { ok: +f[2], n: +f[3] };
                });
                let hm = { }, hmr = { }, ispc = { };
                lines.filter(l => l.startsWith('#hardmix|')).forEach(l => {
                    let f = l.split('|');
                    hm[f[1] + '|' + f.slice(11).join('|')] = { ok: +f[2], n: +f[3], fast: +f[4], avg: +f[5], delay: +f[6],
                        w: +f[7], l: +f[8], pv: +f[9], role: f[10], st: f.slice(11).join('|') };
                });
                lines.filter(l => l.startsWith('#hardmixr|')).forEach(l => {
                    let f = l.split('|');
                    hmr[f[1]] = { rounds: +f[2], valid: +f[3], nodes: +f[4], hs: +f[5], kind: f[6] || 'hard' };
                });
                let drift = { };
                lines.filter(l => l.startsWith('#drift|')).forEach(l => { let f = l.split('|'); drift[f[1]] = { o1: +f[2], n1: +f[3], o2: +f[4], n2: +f[5] }; });
                lines.filter(l => l.startsWith('#ispcache|')).forEach(l => { let f = l.split('|'); ispc[f[1]] = f[2].split(',').filter(d => d); });
                let pre = { }, preyt = { }, prectl = null;
                lines.filter(l => l.startsWith('#pre|')).forEach(l => { let f = l.split('|'); (pre[f[1]] = pre[f[1]] || { })[f[2]] = (f[3] || '').split(',').filter(d => d); });
                lines.filter(l => l.startsWith('#pre-yt|')).forEach(l => { let f = l.split('|'); (preyt[f[1]] = preyt[f[1]] || { })[f[2]] = (f[3] || '').split(',').filter(d => d); });
                lines.filter(l => l.startsWith('#prectl|')).forEach(l => { prectl = l.split('|'); });
                let hmWin = (h) => h && h.w > h.l && h.pv < 0.05, hmLoss = (h) => h && h.l > h.w && h.pv < 0.05;
                let vsrv = { };
                lines.filter(l => l.startsWith('#vsrv|')).forEach(l => {
                    let f = l.split('|');
                    vsrv[f[1]] = (f[2] || '').split(',').filter(x => x).map(x => { let k = x.split('='); return (k[1] && k[1] != 'test' ? k[1] + ' ' : '') + k[0]; }).join(', ');
                });
                lines.filter(l => l.startsWith('#open|') || l.startsWith('#allopen|')).forEach(l => {
                    let f = l.split('|');
                    notes[f[1]] = { all: f[0] == '#allopen', domains: f.slice(2).join('|') };
                });
                let found = lines.filter(l => l.startsWith('#found|')).map(l => { let f = l.split('|'); return [ f[1], f.slice(2).join('|') ]; });
                if (!rows.length && !found.length) {
                    let sk = Object.keys(pre).filter(k => pre[k].skipped);
                    this.resBox.replaceChildren(sk.length && !this.running
                        ? E('p', { 'style': 'color:#c00' }, _('Skipped, nothing left that a strategy could open (filtered by address or unreachable): %s.').format(sk.map(k => ((this.profs || PROFILES).find(x => x.id == k) || { title: k }).title + ' (' + ((pre[k].addr || [ ]).concat(pre[k].proxy || [ ]).join(', ')) + ')').join('; ')))
                        : E('em', _('No results yet.')));
                    return;
                }
                let norm = (x) => (x || '').trim().replace(/\s+/g, ' ');
                let inuse = { };
                let ar = await L.resolveDefault(fs.exec(tools.autotunePath, [ 'actions' ]), null);
                ((ar && ar.stdout) || '').split('\n').forEach(l => {
                    let i = l.indexOf('|');
                    if (i > 0) inuse[l.substring(0, i)] = norm(l.substring(i + 1));
                });
                let isUsed = (pid, strat) => (pid in inuse) && norm(strat) == inuse[pid];
                let applyBtn = (pid, strat, primary) => isUsed(pid, strat) ? E('em', _('in use')) :
                    E('button', { 'class': primary ? btn_style_positive : btn_style_action,
                                  'click': ui.createHandlerFn(this, () => this.applyStrategy(pid, strat)) }, _('Apply'));
                let out = [ ];
                let gr = await L.resolveDefault(fs.exec(tools.autotunePath, [ 'guard' ]), null);
                let gl = ((gr && gr.stdout) || '').split('\n').find(l => l.startsWith('#guard|'));
                if (gl) {
                    let g = gl.split('|');
                    let pt = ((this.profs || PROFILES).find(x => x.id == g[1]) || { title: g[1] }).title;
                    let when = new Date(+g[2] * 1000).toLocaleTimeString([ ], { hour: '2-digit', minute: '2-digit' });
                    let forget = () => L.resolveDefault(fs.exec(tools.autotunePath, [ 'guard', 'dismiss' ]), null).then(() => this.renderResults());
                    if (g[9] == 'worse') {
                        out.push(E('div', { 'class': 'cbi-section-descr', 'style': 'border-left: 3px solid #c00; padding-left: .6em;' }, [
                            E('b', { 'style': 'color:#c00' }, _('Worse since the strategy applied at %s (%s).').format(when, pt)), ' ',
                            _('Connections to its blocked domains that opened: %d of %d right before the change, %d of %d at the last check.').format(+g[3], +g[4], +g[5], +g[6]),
                            E('br'),
                            tools.btnRow(
                                E('button', { 'class': btn_style_action, 'click': ui.createHandlerFn(this, () => {
                                    if (!confirm(_('Put back the config that was in use before the last change? zapret2 restarts with it.'))) return;
                                    return L.resolveDefault(fs.exec(tools.safeApplyPath, [ 'rollback' ]), null).then(forget);
                                }) }, _('Roll back the config')),
                                E('button', { 'class': 'btn cbi-button-neutral', 'click': ui.createHandlerFn(this, forget) }, _('Keep it'))) ]));
                    } else {
                        out.push(E('p', { 'style': 'color:#888' }, (g[9] == 'ok' ?
                            _('The strategy applied at %s (%s) holds: %d of %d connections to its blocked domains opened before the change, %d of %d an hour later.') :
                            _('Watching the strategy applied at %s (%s): %d of %d connections to its blocked domains opened before the change; checked again 2, 15 and 60 minutes after it (last check: %d of %d).'))
                            .format(when, pt, +g[3], +g[4], +g[5], +g[6])));
                    }
                }
                if (prectl && prectl[1] == 'ok')
                    out.push(E('p', { 'style': 'color:#888' }, _('Checked before the run without zapret2 (isolated, the network kept its zapret2): the domains filtered by address were taken out, the ones blocked by name are what the run selected for (the control, a site nobody blocks, opened %d of %d times that way).').format(+prectl[2], +prectl[3])));
                else if (prectl && prectl[1] == 'bad')
                    out.push(E('p', { 'style': 'color:#c60' }, _('The check before the run without zapret2 does not work on this router (%s, a site nobody blocks, did not open that way): nothing was taken out of the run.').format(prectl[2])));
                let scl = lines.find(l => l.startsWith('#sc|') || l.startsWith('#sc-skip|'));
                if (scl) {
                    let v = scl.split('|');
                    out.push(E('p', { 'style': 'color:#888' }, v[0] == '#sc-skip'
                        ? (v[1] == 'stopped' ? _('The provider\'s YouTube cache was not measured: zapret2 is not running.') : _('The provider\'s YouTube cache was not measured: YouTube names no cache of the provider for this address.'))
                        : _('YouTube before the run, from the router: on the same videos at the same time the provider\'s cache answered %d of %d requests within 5 s, Google\'s servers %d of %d (the devices: Diagnostics).').format(+v[1], +v[2], +v[3], +v[4])));
                }
                let skipped = Object.keys(pre).filter(k => pre[k].skipped);
                if (skipped.length)
                    out.push(E('p', { 'style': 'color:#c00' }, _('Skipped, nothing left that a strategy could open (filtered by address or unreachable): %s.').format(skipped.map(k => ((this.profs || PROFILES).find(x => x.id == k) || { title: k }).title + ' (' + ((pre[k].addr || [ ]).concat(pre[k].proxy || [ ]).join(', ')) + ')').join('; '))));
                let partial = lines.find(l => l.startsWith('#partial|'));
                if (partial) {
                    let pf = partial.split('|');
                    out.push(E('p', { 'style': 'color:#c60' }, _('The run was aborted: %s of %s queued candidates were measured, the ranking covers only them.').format(pf[2], pf[1])));
                }
                if (this.running) {
                    out.push(E('p', { 'style': 'color:#c60' }, _('The run goes on: the ranking so far, updated after every measuring.')));
                }
                let fast = lines.some(l => l.startsWith('#fast|'));
                if (found.length) {
                    out.push(E('p', { 'style': 'color:#c60' }, _('The run was aborted while blockcheck2 was scanning. These strategies passed its test on the first domain; they were not measured on the other domains.')));
                    (this.profs || PROFILES).forEach(p => {
                        let fl = found.filter(f => f[0] == p.id);
                        if (!fl.length) return;
                        out.push(this.fold('found-' + p.id, true, p.title + ' — ' + _('found by blockcheck2: %d').format(fl.length), [
                            E('table', { 'class': 'table' }, [ E('tr', { 'class': 'tr table-titles' }, [
                                E('th', { 'class': 'th' }, _('Strategy')), E('th', { 'class': 'th' }, '') ]) ].concat(fl.map(f =>
                                E('tr', { 'class': 'tr' }, [
                                    E('td', { 'class': 'td', 'style': 'font-family: monospace; font-size: 0.85em; word-break: break-all;' }, f[1]),
                                    E('td', { 'class': 'td' }, applyBtn(p.id, f[1], false)) ])))) ]));
                    });
                }
                (this.profs || PROFILES).forEach(p => {
                    let pr = rows.map(l => l.split('|')).filter(f => f[0] == p.id);
                    if (!pr.length) return;
                    let cur = pr.find(f => f[4] == 'current');
                    let base = pr.find(f => f[4] == 'baseline');
                    pr = pr.filter(f => f[4] != 'baseline');
                    let penal = (st) => p.id == 'google' && /autottl=/.test(st);
                    let best = pr.find(f => {
                        let st = f.slice(5).join('|'), t = t1620[p.id + '|' + st], b = brw[p.id + '|' + st], pl = player[p.id + '|' + st];
                        if (pl && (pl.bp < pl.bn || pl.hp < pl.hn)) return false;
                        if (hmr[p.id] && cur) {
                            let h = hm[p.id + '|' + st];
                            if (hmr[p.id].kind == 'hard' ? !hmWin(h) : hmLoss(h)) return false;
                        }
                        return !penal(st) && (partial || confirmed.has(p.id + '|' + st)) && +f[1] > 0 && (allSites(p.id, st) ?? (f[1] == f[2])) && (!t || t.pass == t.tested) && (!b || b.pass == b.tested);
                    });
                    let has = { brw: false, pl: false, t: false };
                    pr.forEach(f => { let k = p.id + '|' + f.slice(5).join('|');
                        if (brw[k]) has.brw = true; if (player[k]) has.pl = true; if (t1620[k]) has.t = true; });
                    let head = () => E('tr', { 'class': 'tr table-titles' }, [
                        E('th', { 'class': 'th' }, _('Sites')),
                        E('th', { 'class': 'th' }, _('Attempts')),
                        E('th', { 'class': 'th' }, _('Avg time')),
                        !has.brw ? '' :
                        E('th', { 'class': 'th', 'title': _('A ClientHello like the one Chrome sends (two packets, post-quantum key share) goes to every domain: how many answered. curl on the router sends a small one, so a strategy can open a site for curl and fail in a browser.') }, _('Like a browser')),
                        !has.pl ? '' :
                        E('th', { 'class': 'th', 'title': _('What a video player does: several connections opened at the same moment (all must open), then connections kept for a while with requests going (none may break in the middle). Shown as: opened at once / kept without a break.') }, _('Like a player')),
                        hard[p.id] ? E('th', { 'class': 'th', 'title': _('Attempts that opened on the servers filtered by address (see the list above the table), out of all attempts on them. The other columns mix these servers with the ones that open easily.') }, _('Hard servers')) : '',
                        has.t ? E('th', { 'class': 'th' }, _('TCP 16-20')) : '',
                        E('th', { 'class': 'th' }, _('Source')),
                        E('th', { 'class': 'th' }, _('Strategy')),
                        E('th', { 'class': 'th' }, ''),
                    ]);
                    let mkRow = (f, idx) => {
                        let strat = f.slice(5).join('|');
                        let t = t1620[p.id + '|' + strat], b = brw[p.id + '|' + strat];
                        let pl = player[p.id + '|' + strat], hn = hardn[p.id + '|' + strat];
                        let rechecked = confirmed.has(p.id + '|' + strat);
                        let ok = parseInt(f[1], 10), total = parseInt(f[2], 10);
                        let better = cur && (ok > parseInt(cur[1], 10) ||
                                     (ok == parseInt(cur[1], 10) && parseInt(f[3], 10) < parseInt(cur[3], 10)));
                        let used = (p.id in inuse) ? isUsed(p.id, strat) : (f[4] == 'current');
                        let si = sites[p.id + '|' + strat];
                        return E('tr', { 'class': 'tr' }, [
                            E('td', { 'class': 'td', 'style': (si && si.open == si.n && si.n) ? 'color:#2ea256;font-weight:bold' : '' },
                              si ? si.open + ' / ' + si.n : '-'),
                            E('td', { 'class': 'td', 'style': ok == total ? 'color:#2ea256' : '' },
                              ok + ' / ' + total + (rechecked ? ' ✓' : '')),
                            E('td', { 'class': 'td' }, ok ? f[3] + ' ms' : '-'),
                            !has.brw ? '' : E('td', { 'class': 'td', 'style': b ? (b.pass == b.tested ? 'color:#2ea256' : 'color:#c00') : '' },
                              b ? b.pass + ' / ' + b.tested : '-'),
                            !has.pl ? '' : E('td', { 'class': 'td', 'style': pl ? ((pl.bp == pl.bn && pl.hp == pl.hn) ? 'color:#2ea256' : 'color:#c00') : '' },
                              pl ? pl.bp + ' / ' + pl.bn + (pl.hn ? ' · ' + pl.hp + ' / ' + pl.hn : '') : '-'),
                            hard[p.id] ? E('td', { 'class': 'td', 'style': (hn && hn.ok == hn.n) ? 'color:#2ea256' : '' },
                              hn ? hn.ok + ' / ' + hn.n : '-') : '',
                            !has.t ? '' : E('td', { 'class': 'td', 'style': t ? (t.pass == t.tested ? 'color:#2ea256' : 'color:#c00') : '' },
                              t ? t.pass + ' / ' + t.tested : '-'),
                            E('td', { 'class': 'td', 'style': 'word-break: break-all;' },
                              (f[4] == 'current' && !used) ? _('was in use during the run') : f[4]),
                            E('td', { 'class': 'td', 'style': 'font-family: monospace; font-size: 0.85em; word-break: break-all;' }, strat),
                            E('td', { 'class': 'td' }, used ? E('em', _('in use')) :
                                E('button', { 'class': (idx == 0 && better) ? btn_style_positive : btn_style_action,
                                              'click': ui.createHandlerFn(this, () => this.applyStrategy(p.id, strat)) }, _('Apply'))),
                        ]);
                    };
                    let good = pr.filter(f => +f[1] > 0), bad = pr.filter(f => +f[1] == 0);
                    let every = good.filter(f => allSites(p.id, f.slice(5).join('|')) ?? (f[1] == f[2])).length;

                    let tip = (label, t, color) => E('span', { 'title': t, 'style': 'cursor: help; border-bottom: 1px dotted;' + (color ? ' color:' + color : '') }, label);
                    let sep = () => ' · ';
                    let dr = drift[p.id];
                    let drifted = dr && dr.n1 > 0 && dr.n2 > 0 && (dr.o1 / dr.n1 - dr.o2 / dr.n2) >= 0.25 && (dr.o1 * dr.n2 / dr.n1 - dr.o2) >= 2;
                    out.push(E('h4', {}, [ p.title ].concat((p.id == 'google') ? [ ' ', info(
                        _('Careful with this profile: the numbers below come from single test connections, and a YouTube player behaves differently - it opens many connections to video servers that keep changing. A strategy that scores higher here can still make videos fail ("An error occurred") where the one in use does not. Change it only if YouTube really misbehaves, watch for an hour afterwards, and go back with "Roll back" on the Service page if it got worse.'),
                        pr.some(f => f[4] != 'current' && /autottl=/.test(f.slice(5).join('|'))) ? _('Strategies with ip_autottl are listed last here and never recommended: Google servers answer with a changing TTL, so the fake packet sometimes reaches the server and that connection dies - the test connections rarely show it, a player does.') : '') ] : [ ])));
                    if (drifted) out.push(E('p', { 'style': 'color:#c00' }, [ _('The filter of the provider changed while the run went on: the same strategy opened %d of %d attempts when it was checked and %d of %d at the very end. The ranking mixes two different states - do not change anything on it, run again later.').format(dr.o1, dr.n1, dr.o2, dr.n2), ' ',
                        info(_('A run takes minutes to hours. The filter lets through more at one time and less at another, and after many failed connections - a run makes them - it can punish the address for a while. Strategies measured early and late then met different filters.')) ]));
                    let dl = dnsOf[p.id] || [ ];
                    let dbad = dl.filter(x => x.v == 'spoof' || x.v == 'nodns' || x.v == 'stub');
                    let maxOpen = Math.max(0, ...pr.map(f => { let x = sites[p.id + '|' + f.slice(5).join('|')];
                        return x ? x.open : ((+f[1] > 0 && f[1] == f[2]) ? 1 : 0); }));
                    let none = !this.running && pr.length > 0 && maxOpen == 0;
                    if (dbad.length || none) out.push(dnsBlock(dbad, none, dnsChecked, dl, dnsx, dnsPlain, dnsEnc,
                        notes[p.id] ? notes[p.id].domains.split(/[ ,]+/) : [ ], p.id));
                    let n = notes[p.id], facts = [ ];
                    if (base) facts.push(_('Without bypass: %s of %s attempts opened.').format(base[1], base[2]));
                    if (n && !n.all) facts.push(tip(_('open anyway: %s').format(n.domains), _('Open without zapret2, not counted: %s').format(n.domains)));
                    if (hard[p.id]) facts.push(tip(_('filtered by address: %s').format(hard[p.id].join(', ')), _('Filtered by address, not by name (no answer without bypass even under a name nobody blocks): %s. Such servers open only now and then with any strategy: they are not among the sites a strategy has to open, the "Hard servers" column counts them apart.').format(hard[p.id].join(', ')), '#c60'));
                    let deadIp = (dead[p.id] || [ ]).filter(d => !dbad.some(x => x.d == d && !x.fix));
                    if (deadIp.length) facts.push(tip(_('opened by nothing: %s').format(deadIp.join(', ')), _('Opened by no strategy, not counted in the sites (most likely blocked by IP address: zapret cannot help, a VPN can): %s').format(deadIp.join(', ')), '#c60'));
                    let prox = dl.filter(x => x.v == 'fakeip').map(x => x.d);
                    if (prox.length) facts.push(tip(_('through a proxy: %s').format(prox.join(', ')), _('The router resolves these domains to fake addresses of a proxy (Podkop/sing-box): their traffic goes through the proxy, not zapret2, and the probes of the router may not get through: %s').format(prox.join(', ')), '#c60'));
                    let diff = dl.filter(x => x.v == 'differs');
                    if (diff.length) facts.push(tip(_('other DNS answer: %s').format(diff.map(x => x.d).join(', ')), _('The router DNS gives other addresses than the encrypted resolvers (often just another node of a CDN, sometimes a replaced answer):') + '\n' + diff.map(x => x.d + ': ' + x.r + ' / ' + x.x).join('\n')));
                    let pp = pre[p.id] || { }, py = preyt[p.id] || { };
                    if ((pp.addr || [ ]).length) facts.push(tip(_('taken out, filtered by address: %s').format(pp.addr.join(', ')), _('Checked before the run without zapret2: these stay silent under any name, also under one nobody blocks - the provider filters the address. No strategy opens them for sure and every failed attempt makes the filter punish the address, so the run neither counts nor probes them: %s').format(pp.addr.join(', ')), '#c60'));
                    if ((pp.proxy || [ ]).length) facts.push(tip(_('taken out, through a proxy: %s').format(pp.proxy.join(', ')), _('Checked before the run: the router DNS gives an address of a proxy on the router (198.18.0.0/15, for example Podkop) - their traffic does not go through zapret2, so the run leaves them out: %s').format(pp.proxy.join(', ')), '#c60'));
                    if ((pp.name || [ ]).length) facts.push(tip(_('blocked by name: %s').format(pp.name.join(', ')), _('Checked before the run without zapret2: they do not open under their own name while the same address answers a name nobody blocks - the provider blocks the name, and that is what a strategy can open: %s').format(pp.name.join(', '))));
                    if ((py.added || [ ]).length) facts.push(tip(_('YouTube video servers added: %s').format(py.added.join(', ')), _('The video servers YouTube names for this address, checked before the run and added to it (blocked by name, or the provider\'s cache): %s').format(py.added.join(', '))));
                    if ((py.addr || [ ]).length) facts.push(tip(_('YouTube video servers filtered by address: %s').format(py.addr.join(', ')), _('Video servers YouTube names for this address that stay silent without zapret2 under any name: the provider filters their address. They are not probed: %s').format(py.addr.join(', ')), '#c60'));
                    if (pp.skipped) out.push(E('p', { 'style': 'color:#c00' }, _('No domain of this profile is left that a strategy could open (all are filtered by address or unreachable): the profile was skipped.')));
                    if (ispc[p.id]) facts.push(tip(_('provider\'s video servers: %s').format(ispc[p.id].join(', ')), _('YouTube video servers of your provider (a Google cache inside its network): %s. A strategy has to open their TLS, and it is counted like any site. When a video is not in their cache yet they give no answer within the 5 seconds a player waits - that is the server, not the DPI, and no strategy changes it.').format(ispc[p.id].join(', '))));
                    if (facts.length) out.push(E('p', {}, facts.reduce((acc, x) => acc.length ? acc.concat([ sep(), x ]) : [ x ], [ ])));
                    if (n && n.all && (p.id == 'voice' || p.id == 'vtls')) {
                        out.push(E('p', { 'style': 'color:#c60' }, _('The voice servers of Discord (%s) answer without zapret2 right now: there is nothing to bypass at the moment. These addresses belong to Discord (Cloudflare, Google Cloud), not to your network; the numbers below only show which strategies do not break the connection.').format(vsrv[p.id] || n.domains.split(/[ ,]+/).join(', '))));
                    } else if (n && n.all) {
                        out.push(E('p', { 'style': 'color:#c00' }, _('Every domain of this profile opens without zapret2 (%s): the numbers say nothing about the strategies. Use domains that are blocked.').format(n.domains)));
                    }
                    let hrun = hmr[p.id];
                    let hrows = Object.keys(hm).filter(k => k.startsWith(p.id + '|')).map(k => hm[k]).sort((a, b) => a.delay - b.delay);
                    if (hrun && hrows.length) {
                        let label = (h) => h.role == 'control' ? E('em', {}, _('no bypass (control)')) :
                            (h.role == 'current' || isUsed(p.id, h.st)) ? E('em', {}, _('in use')) : '';
                        let vs = (h) => (h.role == 'current') ? '—' :
                            tip('+' + h.w + ' / −' + h.l, _('Rounds where this one got through and the strategy in use did not: %d; the other way round: %d. The chance that the difference is luck: %s.').format(h.w, h.l, (h.pv * 100).toFixed(1) + ' %'),
                                hmWin(h) ? '#2ea256' : (hmLoss(h) ? '#c00' : '#888'));
                        out.push(E('div', { 'class': 'cbi-section-descr', 'style': 'border-left: 3px solid #c60; padding-left: .6em;' }, [
                            E('b', {}, hrun.kind == 'hard' ? _('Side by side on the servers filtered by address') : _('Side by side on the blocked sites')), ' ',
                            info(hrun.kind == 'hard' ? '' : _('The finalists ran at the same time in one test nfqws2: every round each of them made one connection to one of the blocked sites in the same second, the sites turning from round to round - so a filter that changes by the minute met all of them alike. A strategy that clearly lost to the one in use here is not recommended.'),
                              hrun.kind != 'hard' ? '' : _('Those servers let a handshake through or not from one minute to the next, so finalists measured one after the other meet different minutes, not each other. Here they ran at the same time in one test nfqws2: every round each of them made one handshake to one of those servers in the same second, the servers turning from round to round. "No bypass" is the control: a round where nobody got through says nothing. A player waits about 5.4 s for a handshake that never comes back, so the expected delay is the failed share times 5.4 s plus the mean handshake time.'),
                                _('%d rounds (%d with an answer), %d servers, %d handshakes. Few handshakes on purpose: the filter punishes an address that fails often - the address of the whole household.').format(hrun.rounds, hrun.valid, hrun.nodes, hrun.hs)),
                            E('table', { 'class': 'table' }, [ E('tr', { 'class': 'tr table-titles' }, [
                                E('th', { 'class': 'th' }, _('Got through')),
                                E('th', { 'class': 'th', 'title': _('Handshakes done within 1 second') }, _('Within 1 s')),
                                hrun.kind != 'hard' ? '' : E('th', { 'class': 'th', 'title': _('What a player waits on average: failed share x 5.4 s + mean handshake time') }, _('Expected delay')),
                                E('th', { 'class': 'th', 'title': _('Rounds won / lost against the strategy in use, green or red when it is clearly not luck') }, _('Against the one in use')),
                                E('th', { 'class': 'th' }, _('Strategy')),
                                E('th', { 'class': 'th' }, '') ]) ].concat(hrows.map(h => E('tr', { 'class': 'tr' }, [
                                E('td', { 'class': 'td' }, h.ok + ' / ' + h.n),
                                E('td', { 'class': 'td' }, h.fast + ' / ' + h.n),
                                hrun.kind != 'hard' ? '' : E('td', { 'class': 'td' }, (h.delay / 1000).toFixed(1) + ' s'),
                                E('td', { 'class': 'td' }, vs(h)),
                                E('td', { 'class': 'td', 'style': 'font-family: monospace; font-size: 0.85em; word-break: break-all;' }, h.st),
                                E('td', { 'class': 'td' }, label(h) || (h.role == 'cand' ? applyBtn(p.id, h.st, false) : '')) ])))) ]));
                    }
                    let curRow = pr.find(f => isUsed(p.id, f.slice(5).join('|'))) || pr.find(f => f[4] == 'current');
                    let siteN = (f) => { let x = sites[p.id + '|' + f.slice(5).join('|')]; return x ? x.open : (f[1] == f[2] ? 1 : 0); };
                    let better = (b, c) => !c || siteN(b) > siteN(c) ||
                        (siteN(b) == siteN(c) && +b[1] > 0 && +c[1] > 0 && +b[3] < +c[3] * 0.8);
                    if (best && curRow && !isUsed(p.id, best.slice(5).join('|')) && !better(best, curRow) && !(hrun && hrun.kind == 'hard' && hmWin(hm[p.id + '|' + best.slice(5).join('|')]))) {
                        out.push(E('p', {}, tip(_('Nothing to change: the strategy in use is as good as the best one found.'), _('The strategy in use is as good as the best one found (as many sites, about as fast): nothing to change.'))));
                    } else if (best && !isUsed(p.id, best.slice(5).join('|')) && !(!(p.id in inuse) && best[4] == 'current')) {
                        let bs = best.slice(5).join('|');
                        out.push(E('div', { 'class': 'cbi-section-descr', 'style': 'border-left: 3px solid #2ea256; padding-left: .6em;' }, [
                            E('b', {}, _('Recommended') + ': '), E('code', {}, bs), ' ',
                            E('button', { 'class': btn_style_positive, 'click': ui.createHandlerFn(this, () => this.applyStrategy(p.id, bs)) },
                              _('Apply to NFQWS2_OPT')) ]));
                    } else if (best) {
                        out.push(E('p', {}, _('The strategy in use is the best one found.')));
                    } else if (hrun && hrun.kind == 'hard' && cur) {
                        out.push(E('p', {}, tip(_('Nothing to change: side by side no strategy beat the one in use clearly.'), _('Every finalist was measured at the same time as the strategy in use on the servers filtered by address; none got through clearly more often (the difference could be luck). Changing the strategy would not make YouTube start faster.'))));
                    }
                    let pairBlock = (title, a, b, na, nb, why) => {
                        if (/circular|:strategy=/.test(a + b)) return;
                        let c = circularOf(a, b, (p.id == 'google') ? 2 : 0);
                        out.push(E('div', { 'class': 'cbi-section-descr', 'style': 'border-left: 3px solid #c60; padding-left: .6em;' }, [
                            E('b', {}, title), ' ', info(why, _('Both can serve one profile: the circular orchestrator of zapret2 (zapret-auto.lua) starts every host name on the first strategy and moves it to the second one when a connection fails (retransmissions, RST), so no hostlists are needed. The price: a host name the first strategy does not open stalls once, for several seconds, before it is moved. Fine for a few fixed sites; not for a service that keeps changing its host names.'), (p.id == 'google') ? _('For the Google profile the state is kept per domain, not per server name (nld=2: one for all of googlevideo.com), so a video server seen for the first time does not start with a stalled connection. After a failed connection ALL servers of the domain move to the other strategy - both must open the ordinary servers, and it helps only if the hard ones really differ between the two. Watch YouTube for an hour afterwards; "Roll back" on the Service page returns the single strategy.') : ''),
                            E('br'), E('code', {}, a), ' — ', na,
                            E('br'), E('code', {}, b), ' — ', nb,
                            E('br'), E('button', { 'class': btn_style_action, 'title': c, 'click': ui.createHandlerFn(this, () => this.applyStrategy(p.id, c)) }, _('Apply both (circular)')) ]));
                    };
                    let paired = false;
                    if (hard[p.id] && !(hrun && hrun.kind == 'hard')) {
                        let okRows = pr.filter(f => { let st = f.slice(5).join('|');
                            return allSites(p.id, st) && !penal(st) && !/circular|:strategy=/.test(st) && hardn[p.id + '|' + st]; });
                        let hr = (f) => { let h = hardn[p.id + '|' + f.slice(5).join('|')]; return h.n ? h.ok / h.n : 0; };
                        let pa = okRows[0], pb = okRows.slice(1).sort((x, y) => hr(y) - hr(x))[0];
                        if (pa && pb) {
                            let sa = pa.slice(5).join('|'), sb = pb.slice(5).join('|');
                            let ha = hardn[p.id + '|' + sa], hb = hardn[p.id + '|' + sb];
                            pairBlock(_('Two strategies in turn for the hard servers'), sa, sb,
                                _('hard servers %d / %d').format(ha.ok, ha.n), _('hard servers %d / %d').format(hb.ok, hb.n), _('The circular orchestrator of zapret2 moves to the other strategy when a connection fails, so a hard server that one of them did not open gets a second chance with the other.'));
                            paired = true;
                        }
                    }
                    let nAll = Math.max(0, ...pr.map(f => (sites[p.id + '|' + f.slice(5).join('|')] || { n: 0 }).n));
                    if (!paired && nAll > 1 && !pr.some(f => allSites(p.id, f.slice(5).join('|')))) {
                        let cand = pr.map(f => f.slice(5).join('|')).filter(st => !penal(st) && (domsOf[p.id + '|' + st] || []).length).slice(0, 150);
                        let bestPair = null;
                        for (let i = 0; i < cand.length; i++) {
                            let a = domsOf[p.id + '|' + cand[i]];
                            for (let j = i + 1; j < cand.length; j++) {
                                let b = domsOf[p.id + '|' + cand[j]];
                                let u = new Set(a.concat(b)).size;
                                if (!bestPair || u > bestPair.u) bestPair = { u: u, a: cand[i], b: cand[j], da: a, db: b.filter(d => !a.includes(d)) };
                            }
                        }
                        if (bestPair && bestPair.u > Math.max(...cand.map(st => domsOf[p.id + '|' + st].length))) {
                            pairBlock(_('No single strategy opened all %d domains.').format(nAll) + ' ' + _('The best pair together opens %d of them:').format(bestPair.u),
                                bestPair.a, bestPair.b, bestPair.da.join(', '), bestPair.db.join(', '), '');
                        }
                    }
                    let inner = [ ];
                    if (confirmed.size) {
                        inner.push(E('p', {}, [ tip(_('What the columns mean'), (fast ? _('✓ = checked alone with at least 3 full page loads per domain (blockcheckw "check"); the ranking puts these first. TCP 16-20 = a 64 KB upload to hosting providers through the strategy. The others only passed the quick scan (an answer to a HEAD request), which says little about real loads.') : _('✓ = measured again alone, at least 3 attempts per domain; the ranking puts these first. TCP 16-20 = a 64 KB upload to hosting providers through the strategy: hosts passed / hosts that answer (general TLS profile). The others were measured once, in the first pass.')) + '\n\n' + _('With the same result a strategy without fake packets is listed above one with them.')) ]));
                    }
                    let ngood = Math.max(good.length, (more[p.id] || { good: 0 }).good);
                    if (good.length) {
                        inner.push(E('table', { 'class': 'table' }, [ head() ].concat(good.map(mkRow))));
                        if (ngood > good.length) {
                            inner.push(E('p', {}, _('The best %d of %d working strategies are listed; Download results has all of them.').format(good.length, ngood)));
                        }
                    }
                    let nbad = Math.max(bad.length, +(nfail[p.id] || 0), (more[p.id] || { bad: 0 }).bad);
                    if (bad.length) {
                        inner.push(this.fold('bad-' + p.id, false, _('Opened nothing: %d').format(nbad),
                            [ E('table', { 'class': 'table' }, [ head() ].concat(bad.map((f, i) => mkRow(f, i + 1)))) ].concat(
                              nbad > bad.length ? [ E('p', {}, _('Only the first %d are listed.').format(bad.length)) ] : [ ])));
                    }
                    out.push(this.fold('good-' + p.id, false,
                        _('Working strategies: %d (all sites opened: %d), not working: %d').format(ngood, every, nbad), inner));
                });
                this.resBox.replaceChildren(...out);
            },

            start: async function()
            {
                let profiles = this.profs.filter(p => this['cb_' + p.id].checked).map(p => p.id);
                if (!profiles.length) {
                    ui.addNotification(null, E('p', _('Select at least one profile')));
                    return;
                }
                let doms = { };
                for (let p of this.profs) {
                    let v = this['in_' + p.id].value.trim().replace(/[\s;,]+/g, ',').replace(/^,+|,+$/g, '');
                    doms[p.id] = (profiles.includes(p.id) && v) ? v : '-';
                    if (p.own && profiles.includes(p.id) && !v) {
                        ui.addNotification(null, E('p', _('Enter domains for %s').format(p.title)));
                        return;
                    }
                }
                let own = this.profs.filter(p => p.own && profiles.includes(p.id)).map(p => p.id + ':' + doms[p.id]).join('+');
                let src = this.sel_src.value;
                let cdn = this.in_cdn.value.trim().split(/[\s,;]+/).filter(u => u).map(u => u.replace(/^https?:\/\//, ''));
                for (let u of cdn) {
                    if (!/^[A-Za-z0-9.-]+\.[A-Za-z0-9-]{2,}\/[A-Za-z0-9._~%\/=+@-]*$/.test(u)) {
                        ui.addNotification(null, E('p', _('Bad CDN file: %s (host/path, without ?&,)').format(u)));
                        return;
                    }
                }
                let msg = src.startsWith('catalog')
                    ? _('The ready-made strategies are measured one group at a time in isolated test instances; zapret2 keeps working for the network. Start?')
                    : _('Every strategy blockcheck2 would test is measured on all your domains at once, in isolated test instances; zapret2 keeps working for the network. Start?');
                if (!confirm(msg)) {
                    return;
                }
                let conf = profiles.map(id => id + ':' + this['conf_' + id].value).join(',');
                let res = await fs.exec(tools.autotunePath, [ 'start', profiles.join(','), doms.tls, doms.google, doms.quic,
                                                              this.sel_level.value, this.sel_rep.value, '0',
                                                              '1', src, cdn.length ? cdn.join(',') : '-', this.sel_method.value, mode, own || '', conf ].concat(this.cb_gv && !this.cb_gv.checked ? [ 'nogv' ] : [ ]));
                if (res.code != 0) {
                    ui.addNotification(null, E('p', ((res.stdout || '') + (res.stderr || '')).trim()));
                    return;
                }
                this.lastLog = null;
                this.POLL.start(1000);
            },

            abort: async function()
            {
                this.stateLine.textContent = _('aborting...');
                let res = await fs.exec(tools.autotunePath, [ 'abort' ]);
                ui.addNotification(null, E('pre', ((res.stdout || '') + (res.stderr || '')).trim()), 'info');
                this.poll();
            },

            applyStrategy: function(profile, strategy)
            {
                return tools.applyStrategy(profile, strategy);
            },

            showList: async function(fn, title, fmt)
            {
                let txt = await L.resolveDefault(fs.read_direct(fn), '');
                let lines = txt ? txt.split('\n').filter(l => l && !l.startsWith('#')) : [ ];
                ui.showModal(title, [
                    E('p', _('%d entries').format(lines.length) + (lines.length > 3000 ? ' — ' + _('the first 3000 are shown') : '')),
                    E('textarea', { 'readonly': true, 'rows': 22, 'wrap': 'off',
                                    'style': 'width:100% !important; font-family: monospace;' }, lines.slice(0, 3000).map(fmt).join('\n')),
                    E('div', { 'class': 'right' }, E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Dismiss'))),
                ]);
            },

            saveSources: async function(quiet)
            {
                let ids = this.srcBoxes.filter(b => b.checked).map(b => b.value);
                let urls = this.srcUrls.value.split(/\s+/).filter(u => u);
                for (let u of urls) {
                    if (!/^https?:\/\/[A-Za-z0-9.-]+(:[0-9]+)?(\/[A-Za-z0-9._~%\/?=&+,;:@!*()-]*)?$/.test(u)) {
                        ui.addNotification(null, E('p', _('Not an http(s) URL: %s').format(u)));
                        return false;
                    }
                }
                let sch = (this.cronCustom.value.trim() || this.cronSel.value);
                if (!/^[0-9*\/,-]+( [0-9*\/,-]+){4}$/.test(sch)) {
                    ui.addNotification(null, E('p', _('Five cron fields, e.g. 30 3 * * *')));
                    return false;
                }
                let res = await fs.exec(tools.catalogPath, [ 'set', this.autoBox.checked ? '1' : '0', sch ].concat(ids, urls));
                if (res.code != 0) {
                    ui.addNotification(null, E('p', ((res.stdout || '') + (res.stderr || '')).trim()));
                    return false;
                }
                if (!quiet) ui.addNotification(null, E('p', _('Saved.')), 'info');
                return true;
            },

            updateCatalogs: async function()
            {
                if (!await this.saveSources(true)) return;
                await L.resolveDefault(fs.exec(tools.uiHelperPath, [ 'rm', CAT_LOG, CAT_LOG + '.rc' ]), null);
                this.updStarted = Date.now();
                let res = await L.resolveDefault(fs.exec(tools.scriptExecPath, [ CAT_LOG, tools.catalogPath, 'update' ]), null);
                if (!res || res.code != 0) {
                    ui.addNotification(null, E('p', (res ? ((res.stdout || '') + (res.stderr || '')).trim() : '') || _('Unable to start the update')));
                    return;
                }
                this.watchUpdate();
            },

            updateState: async function()
            {
                let rc = await L.resolveDefault(fs.read_direct(CAT_LOG + '.rc'), null);
                if (rc == null) return 'none';
                rc = rc.trim();
                return (rc === '') ? 'running' : rc;
            },

            watchUpdate: async function()
            {
                if (this.updTimer) return;
                let tick = async () => {
                    let st = await this.updateState();
                    if (st == 'none' && Date.now() - (this.updStarted || 0) < 10000) st = 'running';
                    if (st == 'running') {
                        this.updBtn.disabled = true;
                        this.updState.textContent = _('updating in the background...');
                        this.updTimer = window.setTimeout(tick, 3000);
                        return;
                    }
                    this.updTimer = null;
                    this.updBtn.disabled = false;
                    if (st == 'none') { this.updState.textContent = ''; return; }
                    this.updState.textContent = (st == '0') ? _('update finished') : _('update finished with errors (exit code %s), see Log').format(st);
                    if (this.updWasRunning) {
                        ui.addNotification(null, E('p', [ this.updState.textContent, ' — ',
                            E('a', { 'href': '#', 'click': ev => { ev.preventDefault(); location.reload(); } }, _('reload the page to see the new state')) ]),
                            (st == '0') ? 'info' : 'warning');
                    }
                };
                this.updWasRunning = true;
                tick();
            },

            showUpdateLog: function()
            {
                let area = E('textarea', { 'readonly': true, 'rows': 22, 'wrap': 'off',
                                           'style': 'width:100% !important; font-family: monospace;' });
                ui.showModal(_('Strategy catalogs: update log'), [
                    E('div', { 'class': 'cbi-section-descr' }, _('Closing this window does not stop the update.')),
                    area,
                    E('div', { 'class': 'right' }, [ tools.downloadBtn(CAT_LOG, 'zapret2-catalog-update.log'), ' ',
                        E('button', { 'class': tools.BTN.neutral, 'click': ui.hideModal }, _('Close')) ]),
                ]);
                let refresh = async () => {
                    if (!document.body.contains(area)) return;     /* closed */
                    let txt = await L.resolveDefault(fs.read_direct(CAT_LOG), '');
                    if (txt != area.value) {
                        let atEnd = area.scrollTop + area.clientHeight >= area.scrollHeight - 20;
                        area.value = tools.tailLines(txt) || _('No update has run yet.');
                        if (atEnd) area.scrollTop = area.scrollHeight;
                    }
                    if ((await this.updateState()) == 'running') window.setTimeout(refresh, 2000);
                };
                refresh();
            },

            renderSources: function(data)
            {
                this.updBtn = E('button', { 'class': btn_style_action, 'click': ui.createHandlerFn(this, this.updateCatalogs) }, _('Update now'));
                this.updState = E('span', { 'style': 'font-weight: bold;' }, '');
                this.updWasRunning = false;
                window.setTimeout(() => this.updateState().then(st => { if (st == 'running') this.watchUpdate(); }), 0);
                let cat = data.catalog || { };
                this.srcBoxes = [ ];
                let urls = [ ];
                let rows = [ E('tr', { 'class': 'tr table-titles' }, [
                    E('th', { 'class': 'th' }, ''), E('th', { 'class': 'th' }, _('Source')), E('th', { 'class': 'th' }, _('Repository')),
                ]) ];
                (data.sources || []).forEach(s => {
                    if (!s[2]) { urls.push(s[0]); return; }      /* a URL of the user */
                    let cb = E('input', { 'type': 'checkbox', 'value': s[0], 'checked': (s[4] == '1') ? 'checked' : null });
                    this.srcBoxes.push(cb);
                    rows.push(E('tr', { 'class': 'tr' }, [
                        E('td', { 'class': 'td' }, cb),
                        E('td', { 'class': 'td' }, [ E('b', {}, s[0]), E('br'), s[1] ]),
                        E('td', { 'class': 'td' }, (s[3] == 'local')
                            ? [ s[2], E('br'), E('em', {}, _('archived copy in the package')) ]
                            : E('a', { 'href': 'https://github.com/' + s[2] + (s[3] && s[3] != 'HEAD' ? '/tree/' + s[3] : ''),
                                       'target': '_blank', 'rel': 'noreferrer' }, s[2])),
                    ]));
                });
                this.srcUrls = E('textarea', { 'rows': 3, 'class': 'cbi-input-textarea', 'style': 'width: 100%;',
                                               'placeholder': 'https://github.com/<owner>/<repo>\nhttps://example.com/tcp_strategies.txt' }, urls.join('\n'));
                this.autoBox = E('input', { 'type': 'checkbox', 'checked': (cat.AUTOUPDATE == '1') ? 'checked' : null });
                let sch = cat.SCHEDULE || '30 4 * * 1';
                let presets = [ [ '30 4 * * 1', _('Every Monday at 04:30') ], [ '30 4 * * *', _('Every day at 04:30') ],
                                [ '30 4 1 * *', _('On the 1st of every month at 04:30') ] ];
                this.cronSel = select(presets, sch);
                this.cronCustom = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': _('or a cron expression'),
                                               'value': presets.some(p => p[0] == sch) ? '' : sch });

                let st = [ ];
                if (cat.IN_USE == 'downloaded') {
                    st.push(_('In use: the downloaded catalog — %s TLS, %s QUIC and %s Discord voice strategies, %s rejected, %s duplicates dropped; updated %s.').format(
                        cat.TLS || 0, cat.QUIC || 0, cat.VOICE || 0, cat.REJECTED || 0, cat.DUPLICATES || 0, esc(cat.LAST)));
                } else if (cat.IN_USE == 'snapshot') {
                    st.push(_('In use: the snapshot shipped with the package (%s) — %s TLS, %s QUIC and %s Discord voice strategies. Update to get the current state of the sources.').format(
                        esc(cat.SNAPSHOT_INFO), cat.SNAPSHOT_TLS || 0, cat.SNAPSHOT_QUIC || 0, cat.SNAPSHOT_VOICE || 0));
                } else {
                    st.push(_('No catalog: press Update now.'));
                }
                let stBox = E('div', {}, st.map(t => E('p', {}, t)));
                if (cat.LAST) {
                    let ul = E('ul', { 'style': 'margin-left: 1.5em; list-style: disc;' });
                    (cat.sources || []).forEach(f => {
                        let ok = f[1] == 'ok';
                        ul.appendChild(E('li', {}, [ ok ? '✔ ' : '⚠ ', E('code', {}, f[3]), ' — ',
                            ok ? _('%s strategies passed the checks').format(f[2]) : f[1] ]));
                    });
                    stBox.appendChild(ul);
                    if ((cat.why || []).length) {
                        stBox.appendChild(E('p', {}, _('Rejected because of:') + ' ' + cat.why.map(f => f[1] + ' (' + f[0] + ')').join(', ')));
                    }
                }
                let offeredFN = (cat.IN_USE == 'snapshot') ? '/tmp/zapret2.d/catalog-snapshot.txt' : tools.catalogExtFN;

                return E('div', { 'class': 'cbi-section fade-in' }, [
                    E('h3', {}, _('Sources')),
                    this.fold('srcrules', false, _('How the strategies are checked'), E('div', { 'class': 'cbi-section-descr' }, [
                        _('Community strategy sources, taken from where they live (a removed repository from the archived copy in the package). Profiles that rotate strategies by themselves (circular) are split into their sub-strategies. Every strategy is checked before it is offered and rejected, with the reason, when it:'),
                        E('ul', { 'style': 'margin: .3em 0 .3em 1.5em; list-style: disc;' }, [
                            E('li', {}, _('calls a Lua function the stock zapret2 does not have (custom functions of the other project), luaexec or --lua-init (arbitrary code), a debug function, drop without a send, an orchestrator, or a function of the wrong protocol')),
                            E('li', {}, _('uses a phase-zero technique (syndata, synack, wsize/wssize, oob)')),
                            E('li', {}, _('reads a blob that is not declared by the source or whose file does not exist (the fake would be empty without any error)')),
                            E('li', {}, _('has malformed markers, numbers or TTLs, profile options instead of actions, or a --payload that never matches')),
                            E('li', {}, _('is refused by the real nfqws2 (option check and Lua init)')),
                        ]),
                        _('Duplicates, also of the plugin catalog, are dropped; a source that fails keeps its previous strategies. Without a download the snapshot shipped with the package is used.'),
                    ])),
                    E('table', { 'class': 'table' }, rows),
                    field(_('Other sources'), [ this.srcUrls ],
                          _('One per line: a GitHub repository with INI catalogs under catalogs/ (tcp*.txt, udp*.txt) or the URL of one file (INI named tcp*/udp*, or one strategy per line).')),
                    field(_('Update automatically'), [ tools.btnRow(this.autoBox, this.cronSel, this.cronCustom) ]),
                    field('', [ tools.btnRow(
                        E('button', { 'class': btn_style_positive, 'click': ui.createHandlerFn(this, () => this.saveSources(false)) }, _('Save')),
                        this.updBtn,
                        E('button', { 'class': tools.BTN.neutral, 'click': ui.createHandlerFn(this, this.showUpdateLog) }, _('Log')),
                        this.updState) ],
                        _('Update now saves first, then downloads and checks every source in the background; Log shows the progress.')),
                    field(_('State'), [ stBox ]),
                    field(_('Lists'), [ tools.btnRow(
                        E('button', { 'class': tools.BTN.neutral, 'click': ui.createHandlerFn(this, () => this.showList(offeredFN, _('Offered strategies'), l => {
                            let f = l.split('|');
                            return '[' + f[0] + '] ' + (f[3] || '') + '\n    ' + (f[2] || '');
                        })) }, _('Offered strategies')),
                        E('button', { 'class': tools.BTN.neutral, 'click': ui.createHandlerFn(this, () => this.showList(tools.catalogRejFN, _('Rejected strategies'), l => {
                            let f = l.split('|');
                            return (f[0] || '') + ': ' + (f[1] || '') + '\n    ' + f.slice(2).join('|');
                        })) }, _('Rejected strategies'))) ]),
                ]);
            },

            render: function(data)
            {
                let node = this.renderPage(data);
                if (node) {
                    tools.bindPrefs(mode, data.prefs || { }, { src: this.sel_src, method: this.sel_method, level: this.sel_level, repeats: this.sel_rep });
                    this.sel_src.addEventListener('change', () => this.updateCounts());
                    this.updateCounts();
                }
                return node;
            },

            voiceField: function(p, st)
            {
                let ok = p.nomodule || (st == 'ok');
                this['cb_' + p.id] = E('input', { 'type': 'checkbox', 'checked': ok ? 'checked' : null, 'disabled': ok ? null : 'disabled' });
                this['in_' + p.id] = E('input', { 'type': 'hidden', 'value': '' });
                this['conf_' + p.id] = confirmSelect();
                let body = [ E('div', {}, _('The servers come from Discord (latency.discord.media), no list to enter.')) ];
                if (ok) {
                    body.push(E('div', { 'style': 'margin-top: .3em;' }, [ _('Final checks'), ' ', this['conf_' + p.id], ' ', info(confirmNote()) ]));
                } else if (/^missing /.test(st)) {
                    let msg = E('span', {}, '');
                    body.push(E('div', { 'style': 'margin-top: .3em; color:#c60' }, _('The ucode socket module is not installed yet (the package installs it after its own install).')));
                    body.push(tools.btnRow(E('button', { 'class': tools.BTN.action, 'click': ui.createHandlerFn(this, async () => {
                        msg.textContent = _('installing...');
                        let r = await fs.exec(tools.autotunePath, [ 'voice', 'install' ]);
                        let out = ((r.stdout || '') + (r.stderr || '')).trim();
                        if (r.code == 0) {
                            this['cb_' + p.id].disabled = false;
                            this['cb_' + p.id].checked = true;
                            msg.textContent = _('installed, the voice check can run');
                        } else {
                            msg.textContent = out || _('failed');
                        }
                    }) }, _('Install the socket module')), msg));
                } else {
                    body.push(E('div', { 'style': 'margin-top: .3em; color:#c60' }, _('Not available on this router: the ucode socket module exists for OpenWrt 24.10 and newer only (%s).').format(st.replace(/^unavailable /, '') || '-')));
                }
                body.push(this['in_' + p.id]);
                return field(E('label', [ this['cb_' + p.id], ' ', p.title ]), body, p.descr);
            },

            buildSelection: function(data)
            {
                let profFields = this.profs.map(p => {
                    if (p.nodoms) {
                        return this.voiceField(p, data.voice || '');
                    }
                    this['cb_' + p.id] = E('input', { 'type': 'checkbox', 'checked': p.own ? null : 'checked' });
                    this['in_' + p.id] = E('textarea', { 'class': 'cbi-input-textarea', 'rows': p.own ? 2 : 4,
                                                         'style': 'width: 100%; font-family: monospace;',
                                                         'placeholder': p.own ? 'example.com' : '' }, p.def.replace(/,/g, '\n'));
                    this['conf_' + p.id] = confirmSelect();
                    let gvRow = '';
                    if (p.gv) {
                        this.cb_gv = E('input', { 'type': 'checkbox', 'checked': 'checked' });
                        gvRow = E('div', { 'style': 'margin-top: .3em;' }, [ E('label', {}, [ this.cb_gv, ' *.googlevideo.com' ]), ' ',
                            info(_('The video servers of YouTube are different for every provider, so their names are not typed here: before the run the router asks YouTube which servers it gives this connection (the cache of your provider and the servers of Google), checks each without zapret2 and adds the ones blocked by name to this profile. The ones filtered by address are not probed. Off: only the domains above are measured.')) ]);
                    }
                    return field(E('label', [ this['cb_' + p.id], ' ', p.title ]),
                                 [ this['in_' + p.id], gvRow, E('div', { 'style': 'margin-top: .3em;' },
                                     [ _('Final checks'), ' ', this['conf_' + p.id], ' ', info(confirmNote()) ]) ],
                                 p.descr + ' ' + _('One domain per line or comma separated, up to 24.'));
                });
                profFields.splice(PROFILES.findIndex(p => p.id == 'quic') + 1, 0, h3Row(field));

                this.in_cdn = E('textarea', { 'class': 'cbi-input-textarea', 'rows': 5, 'style': 'width: 100%; font-family: monospace;' },
                                CDN_FILES.join('\n'));
                profFields.push(field(_('CDN files'), [ this.in_cdn ],
                    _('Downloaded through every candidate of the general TLS profile (one per line, host/path). A download counts as a success only when the file arrives completely and at least half as fast as without bypass, so a strategy that slows CDNs down or breaks them loses. A CDN that does not work without bypass either is not counted. Empty = no CDN check.')));
                return profFields;
            },

            renderPage: function(data)
            {
                if (!data) {
                    return;
                }
                this.shared(data);
                let cat = data.catalog || { };
                let extN = (cat.IN_USE == 'downloaded') ? (+cat.TLS || 0) + (+cat.QUIC || 0) + (+cat.VOICE || 0) + (+cat.VTLS || 0) : (+cat.SNAPSHOT_TLS || 0) + (+cat.SNAPSHOT_QUIC || 0) + (+cat.SNAPSHOT_VOICE || 0) + (+cat.SNAPSHOT_VTLS || 0);
                let srcNote, levelNote, title, descr;
                if (mode == 'catalog') {
                    this.sel_src = select([ [ 'catalog', _('Plugin catalog + sources (%d)').format(extN) ],
                                            [ 'catalog-ext', _('Sources only (%d)').format(extN) ],
                                            [ 'catalog-plugin', _('Plugin catalog only') ] ], 'catalog');
                    srcNote = _('No blockcheck2: zapret2 keeps running for the network while the strategies are measured.');
                    levelNote = _('quick = the first strategy of every technique of every catalog (tens), standard = three of each, all = every strategy (taken by turns from every technique; with the fast method a few thousand take tens of minutes).');
                    title = _('Strategy catalogs');
                    descr = _('Ready-made strategies are measured on your domains: every candidate is put into a copy of your config in place of that profile\'s actions, checked by nfqws2 and measured with curl, one candidate at a time, in its own isolated test nfqws2. Domains that open even without bypass are not counted. Nothing changes until you press "Apply".');
                } else {
                    this.sel_src = select([ [ 'blockcheck', _('blockcheck2 strategies (its own list), each one on all domains at once') ],
                                            [ 'both', _('blockcheck2 strategies + every catalog') ] ], 'blockcheck');
                    srcNote = _('Ready-made strategies without blockcheck2: page Strategy catalogs.');
                    levelNote = _('How many strategies of every technique are taken: quick = one, standard = five, all = every one (blockcheck2 has about 9300 for TLS).');
                    title = _('Automatic strategy selection');
                    descr = _('Every profile (general TLS, Google, QUIC) is tuned on its own domains. 1) the "without bypass" reference shows which domains are blocked at all; 2) the candidates - the strategies blockcheck2 would test (its own list, by turns over its techniques), the strategy in use and a few built-in ones - are each measured on ALL domains of the profile at the same time, in an isolated test nfqws2; zapret2 keeps running and blockcheck2 is not run against the sites (it would go domain after domain); 3) the best ones (Final checks of the profile, 5 by default) are measured again alone with at least 3 attempts per domain. The best strategy is the one that opened the most domains on every attempt (all of them, ideally), then the re-checked ones, then the fastest. Your config is not changed until you press "Apply"; hostlists, filters and the other profiles are never touched.');
                }
                this.sel_level = select([ [ 'quick', _('quick') ], [ 'standard', _('standard') ], [ 'force', _('all') ] ], 'quick');
                this.sel_rep = select([ 1, 2, 3, 5 ].map(n => [ '' + n, '' + n ]), '2');
                this.sel_method = select([ [ 'fast', _('fast: many candidates in one test nfqws2, quick check, then full loads for the best') ],
                                           [ 'seq', _('thorough: every candidate alone, full loads') ] ], 'fast');

                this.btn_start = E('button', { 'class': btn_style_action }, _('Start'));
                this.btn_start.onclick = ui.createHandlerFn(this, this.start);
                this.btn_abort = E('button', { 'class': btn_style_warning }, _('Abort'));
                this.btn_abort.onclick = ui.createHandlerFn(this, this.abort);
                this.stateLine = E('span', { 'style': 'margin-left: 1em; font-weight: bold;' }, '');
                this.logArea = E('textarea', { 'readonly': true, 'rows': 18, 'wrap': 'off',
                                               'style': 'width:100% !important; font-family: monospace;' });
                this.resBox = E('div', {}, E('em', _('No results yet.')));

                let running = this.setState(data.at_state || 'state: never run');
                this.POLL.init(L.bind(this.poll, this), 2000, this.btn_start);
                tools.onShow(this.logArea, () => this.fillLog());
                if (running) {
                    this.POLL.start(100);
                } else {
                    this.poll();
                }
                tools.checkPendingApply();

                return E([
                    E('h2', { 'class': 'fade-in' }, [ tools.AppName + ' - ' + title, ' ', info(descr) ]),
                    (mode == 'catalog') ? this.renderSources(data) : E([]),
                    E('div', { 'class': 'cbi-section fade-in' }, [
                      E('h3', { }, _('Settings of the run')), E('div', { }, [
                        E('p', { 'class': 'cbi-section-descr' }, _('The profiles and their domains are on the Selection tab.')),
                        field(_('Candidates'), [ this.sel_src ], srcNote),
                        field(_('Method'), [ this.sel_method ],
                              _('fast (the blockcheckw method): up to 1024 candidates run as the profiles of one isolated test nfqws2, each picked by the mark of its probe connections (--filter-mark), 16 checked at a time; a HEAD request (2 s) on the first blocked domain sorts out what does not even answer, the ones that answer get one on every other blocked domain in the same nfqws2, then the best ones are checked alone with at least 3 full page loads per domain until as many as set in Final checks of the profile work every time. Needs zapret2 1.0.5+. thorough: every candidate gets its own nfqws2 and full page loads; slower, the first pass already measures real downloads.')),
                        field(_('Scan level'), [ this.sel_level ], levelNote),
                        field(_('Attempts per domain'), [ this.sel_rep ], _('When measuring candidates.')),
                      ]),
                      field(_('Run'), [ tools.btnRow(this.btn_start, this.btn_abort, this.stateLine) ],
                            _('No time limit: every candidate is tried. Abort keeps what was measured.')),
                    ]),
                    E('div', { 'class': 'cbi-section fade-in' }, [ E('h3', {}, [ _('Results'), ' ', info((mode == 'catalog')
                            ? _('The last run of this page; Automatic strategy selection keeps its own.')
                            : _('The last run of this page; Strategy catalogs keeps its own.')) ]),
                        E('div', { 'class': 'cbi-section-descr' },
                            tools.downloadBtn(() => (this.files && this.files != 'none') ? this.files + '.res' : null,
                                                   'zapret2-' + mode + '.res', _('Download results'))), this.resBox ]),
                    E('div', { 'class': 'cbi-section fade-in' }, this.fold('log', false, _('Log'), [
                        E('div', { 'class': 'cbi-section-descr' }, [ _('The last %d lines.').format(tools.LOG_TAIL), ' ',
                            tools.downloadBtn(() => (this.files && this.files != 'none') ? this.files + '.log' : null,
                                              'zapret2-' + mode + '.log') ]),
                        this.logArea ])),
                ]);
            },

            handleSave     : null,
            handleSaveApply: null,
            handleReset    : null,
        };
        if (mode == 'selection') {
            def.load = function() {
                return tools.baseLoad(this, (data) => {
                    tools.load_feat_env();
                    return Promise.all([
                        tools.loadPrefs('selection'),
                        tools.loadPrefs('autotune'),
                        L.resolveDefault(fs.exec(tools.autotunePath, [ 'profiles', 'voice' ]), null),
                    ]).then(([ sel, old, own ]) => {
                        data.prefsSel = sel;
                        data.prefs = old;
                        this.setProfs(own, data);
                        return data;
                    });
                });
            };
            def.render = function(data) {
                if (!data) return;
                return E([
                    E('h2', { 'class': 'fade-in' }, [ tools.AppName + ' - ' + _('Selection'), ' ',
                        info(_('Which profiles are tuned and on which domains. Strategy catalogs and Autotune both take it from here; what you change is kept at once.')) ]),
                    E('div', { 'class': 'cbi-section fade-in' }, this.shared(data)),
                ]);
            };
        }
        return def;
    },
});
