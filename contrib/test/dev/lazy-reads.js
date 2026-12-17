const fsn = require('fs'), path = require('path');
const V = path.join(__dirname, '../../../htdocs/luci-static/resources/view/zapret2');
const T = path.join(__dirname, '../../../tools/htdocs/luci-static/resources/view/zapret2');
const fail = m => { console.log('FAIL: ' + m); process.exit(1); };
const run = s => !process.env.ONLY || process.env.ONLY.split(',').includes(s);
const page = (dir, f) => fsn.readFileSync(process.env.OLD && fsn.existsSync(path.join(process.env.OLD, f)) ? path.join(process.env.OLD, f) : path.join(dir, f), 'utf8');
const tick = (ms = 5) => new Promise(r => setTimeout(r, ms));

const listeners = [];
const doc = {
    hidden: false, head: { append() {} },
    addEventListener(type, fn) { listeners.push({ type, fn }); },
    getElementById(id) { return find(BODY, n => n.attrs && n.attrs.id === id); },
};
const fire = (type, target) => listeners.filter(l => l.type === type).forEach(l => l.fn({ type, target }));
const attached = n => { for (let c = n; c; c = c.parent) if (c === BODY) return true; return false; };
function onScreen(n) {
    if (!attached(n)) return false;
    for (let c = n; c; c = c.parent) if (c.style && c.style.display === 'none') return false;
    return true;
}
const SEL = { '[data-tab]:not([data-tab-active="true"])': n => 'data-tab' in n.attrs && n.attrs['data-tab-active'] !== 'true',
              'details:not([open])': n => n.tag === 'details' && !('open' in n.attrs) };
function add(n, c) {
    if (c == null || c === false) return;
    if (Array.isArray(c)) return c.forEach(x => add(n, x));
    if (typeof c === 'object' && c.tag === '#frag') return c.children.slice().forEach(x => add(n, x));
    if (typeof c === 'object') c.parent = n;
    n.children.push(c);
}
function E(tag, attrs, children) {
    if (Array.isArray(tag)) { children = tag; tag = '#frag'; attrs = {}; }
    if (Array.isArray(attrs) || typeof attrs === 'string' || (attrs && attrs.tag)) { children = attrs; attrs = {}; }
    const n = { tag, attrs: {}, children: [], parent: null, style: {}, dataset: {}, scrollTop: 0, clientHeight: 0, scrollHeight: 0,
        appendChild(c) { add(n, c); return c; }, replaceChildren(...c) { n.children = []; c.forEach(x => add(n, x)); },
        removeChild(c) { n.children = n.children.filter(x => x !== c); },
        setAttribute(k, v) { n.attrs[k] = String(v); }, removeAttribute(k) { delete n.attrs[k]; },
        getAttribute(k) { return k in n.attrs ? n.attrs[k] : null; },
        addEventListener(t, f) { (n.on = n.on || {})[t] = f; },
        contains(x) { for (; x; x = x.parent) if (x === n) return true; return false; },
        closest(sel) { const f = SEL[sel]; if (!f) throw new Error('selector ' + sel); for (let c = n; c; c = c.parent) if (f(c)) return c; return null; },
        get isConnected() { return attached(n); }, get tagName() { return String(tag).toUpperCase(); },
        getClientRects() { return onScreen(n) ? [ {} ] : []; },
        querySelectorAll() { return []; }, get firstElementChild() { return n.children.find(c => c && typeof c === 'object'); },
        get childNodes() { return n.children; }, focus() {}, get options() { return n.children.filter(c => c && c.tag === 'option'); },
        get open() { return 'open' in n.attrs; }, set open(v) { if (v) n.attrs.open = ''; else delete n.attrs.open; },
    };
    for (const k in (attrs || {})) if (attrs[k] != null) n.attrs[k] = attrs[k];
    if (tag === 'textarea' || tag === 'input' || tag === 'select') n.value = '';
    add(n, children);
    return n;
}
const BODY = E('body');
const find = (n, f) => { if (!n || typeof n !== 'object') return null; if (f(n)) return n; for (const c of n.children || []) { const r = find(c, f); if (r) return r; } return null; };
const text = n => n == null ? '' : typeof n === 'string' ? n : (n.children || []).map(text).join(' ');
const foldOf = (root, title) => find(root, n => n.tag === 'details' && text(n.children[0]).trim() === title);
const toggle = (d, open) => { d.open = open; fire('toggle', d); };
String.prototype.format = function(...a) { let i = 0; return this.replace(/%[sd%]/g, m => m == '%%' ? '%' : a[i++]); };
global.window = { setTimeout, clearTimeout, setInterval, clearInterval, location: {} };
global.confirm = () => true;

let asked = [], answer = () => '';
const count = re => asked.filter(a => re.test(a)).length;
const fs = {
    exec: async (cmd, args) => { const a = String(cmd).replace(/.*\//, '') + ' ' + (args || []).join(' '); asked.push(a); return { code: 0, stdout: answer(a) }; },
    read_direct: async f => { asked.push('read ' + f); return answer('read ' + f); },
};
const real = require('./real-tools.js')(E, doc, fs);
const L = { resolveDefault: (p, d) => Promise.resolve(p).catch(() => d), bind: (f, o) => f.bind(o), url: x => x };
const ui = { createHandlerFn: (c, f) => f, addNotification: () => {}, showModal: () => {}, hideModal: () => {},
             tabs: { initTabGroup: panes => panes.forEach((p, i) => { if (!i) p.setAttribute('data-tab-active', 'true'); }) } };
const tools = Object.assign({
    BTN: { positive: 'p', action: 'a', negative: 'n', neutral: 'u' }, btnRow: (...e) => E('div', {}, e.flat()),
    AppName: 'zapret2', appName: 'zapret2', autotunePath: 'autotune.sh', catalogPath: 'catalog.sh', blockcheckPath: 'blockcheck.sh',
    diagPath: 'diag.sh', devicesPath: 'devices.sh', uiHelperPath: 'ui-helper.sh', diagLogFN: '/tmp/zapret2.d/diag.log', bcLogFN: '/tmp/zapret2.d/blockcheck.log',
    baseLoad: (ctx, cb) => Promise.resolve(cb.call(ctx, { })), load_feat_env() {}, loadPrefs: async () => ({ }), bindPrefs() {},
    checkPendingApply() {}, downloadBtn: () => E('button', {}, 'Download'), parseStatusInfo: () => ({ }),
}, real);
tools.execAndRead = real.execAndRead;
const attach = node => { const pane = E('div', { 'data-tab': 'x', 'data-tab-active': 'true' }, node); BODY.appendChild(pane); return pane; };

(async () => {
    const atui = new Function('baseclass', 'fs', 'uci', 'ui', 'tools', 'E', '_', 'L', 'document', page(T, 'atui.js'))(
        { extend: o => o }, fs, {}, ui, tools, E, s => s, L, doc);
    if (run('autotune')) {
    answer = a => /status autotune/.test(a) ? 'state: running\nfiles: /tmp/zapret2.d/at.autotune' : /logtail/.test(a) ? 'LOG LINE' : '';
    const at = atui.viewDef('autotune');
    const pane = attach(at.render(await at.load()));
    at.POLL.stop(); await tick(20); asked = [];
    await at.poll();
    if (!count(/status autotune/)) fail('autotune: the poll did not run');
    if (count(/logtail/)) fail('autotune: the folded log was read by the poll');
    const alog = foldOf(pane, 'Log');
    if (!alog) fail('autotune: no Log fold');
    toggle(alog, true); await tick();
    if (count(/logtail/) !== 1 || !/LOG LINE/.test(at.logArea.value)) fail('autotune: opening the log fold did not read it once (' + count(/logtail/) + ')');
    asked = []; await at.poll();
    if (count(/logtail/) !== 1) fail('autotune: the open log is not followed by the poll');
    toggle(alog, false); asked = []; await at.poll();
    if (count(/logtail/)) fail('autotune: the log read after its fold was closed again');
    pane.setAttribute('data-tab-active', 'false'); asked = [];
    at.POLL.start(0); await tick(30);
    if (asked.length) fail('autotune: the poller asked the router while its tab was not shown: ' + asked.join('; '));
    pane.setAttribute('data-tab-active', 'true'); fire('cbi-tab-active', pane); await tick();
    if (!count(/status autotune/)) fail('autotune: picking the tab again did not refresh it');
    at.POLL.stop(); await tick(20);
    doc.hidden = true; asked = []; at.POLL.start(0); await tick(30);
    if (asked.length) fail('autotune: the poller asked the router while the browser tab was hidden');
    doc.hidden = false; fire('visibilitychange', doc); await tick();
    if (!count(/status autotune/)) fail('autotune: coming back to the browser tab did not refresh it');
    at.POLL.stop(); pane.parent.removeChild(pane);
    }

    if (run('blockcheck')) {
    answer = a => /status blockcheck/.test(a) ? 'state: running\nfiles: /tmp/zapret2.d/at.blockcheck' : /logtail/.test(a) ? 'BC LOG' : '';
    const bsrc = page(T, 'blockcheck.js');
    const bc = new Function('baseclass', 'tools', 'fs', 'ui', '_', 'E', 'atui', 'L', 'document', bsrc)(
        { extend: o => o }, tools, fs, ui, s => s, E, atui, L, doc).viewDef();
    const bpane = attach(bc.render(await bc.load()));
    bc.POLL.stop(); await tick(20); asked = [];
    await bc.poll();
    if (!count(/status blockcheck/)) fail('blockcheck: the poll did not run');
    if (count(/logtail/)) fail('blockcheck: the folded log was read by the poll');
    toggle(foldOf(bpane, 'Log'), true); await tick();
    if (count(/logtail/) !== 1 || !/BC LOG/.test(bc.logArea.value)) fail('blockcheck: opening the log fold did not read it once');
    bc.POLL.stop(); bpane.parent.removeChild(bpane);
    }

    if (run('diagnostics')) {
    let rcReads = 0;
    answer = a => /cat \/tmp\/zapret2\.d\/diag\.log\.rc/.test(a) ? (++rcReads < 3 ? '' : '0') : /cat \/tmp\/zapret2\.d\/diag\.log/.test(a) ? '@warn|dns_spoof||\n' : '';
    const dsrc = page(T, 'diagnost.js');
    const pmod = new Function('baseclass', 'fs', 'ui', 'tools', 'E', '_', 'L', 'document', page(T, 'pins.js'))({ extend: o => o }, fs, ui, tools, E, s => s, L, doc);
    const dg = new Function('baseclass', 'fs', 'ui', 'tools', 'pins', 'E', '_', 'L', 'document', dsrc)({ extend: o => o }, fs, ui, tools, pmod, E, s => s, L, doc).viewDef();
    dg.hosts = [ ];
    const dpane = attach(dg.renderPage({ watch: '#cfg|0|17 * * * *|' }));
    dg.loadYT = async () => {};
    asked = [];
    await dg.run('health');
    if (count(/cat \/tmp\/zapret2\.d\/diag\.log$/) !== 1) fail('diagnostics: the folded log was read ' + count(/cat \/tmp\/zapret2\.d\/diag\.log$/) + ' times during the check');
    if (!/dns_spoof|DNS/i.test(text(dg.healthBox)) && !dg.healthBox.children.length) fail('diagnostics: the findings are missing after the check');
    dpane.parent.removeChild(dpane);
    }

    if (run('encrypted-dns')) {
        const catalog = 'doh|Control D|freedns.controld.com|76.76.2.0|/p0\ndot|Control D|p0.freedns.controld.com|76.76.2.0|';
        let router = 'GL=0\nBUSY=0', modal = null, applied = 0;
        const calls = [];
        const dnsFs = { exec: async (cmd, args) => {
            if (!cmd.endsWith('/encrypted-dns.sh')) fail('encrypted DNS sent a command to ' + cmd);
            calls.push(args);
            return { code: 0, stdout: args[0] == 'list' ? catalog : args[0] == 'status' ? router : '' };
        } };
        const dnsUI = Object.assign({}, ui, { showModal: (title, nodes) => { modal = attach(nodes); } });
        const dnsElement = (tag, attrs, children) => {
            const el = E(tag, attrs, children);
            if (tag == 'option') el.value = attrs.value;
            if (tag == 'select') el.value = el.options[0].value;
            return el;
        };
        const picker = new Function('baseclass', 'fs', 'ui', 'tools', '_', 'E', 'setTimeout', page(T, 'encrypted_dns.js'))(
            { extend: o => o }, dnsFs, dnsUI, tools, s => s, dnsElement, fn => fn());
        const field = key => find(modal, n => n.id === 'zapret-dns-' + key);
        const select = (key, value) => { const el = field(key); el.value = value; el.onchange(); };
        const commands = () => calls.filter(a => a[0] == 'setup');
        await picker.open(() => { applied++; });
        if (calls.map(a => a[0]).join(',') !== 'status,list' || !modal) fail('DNS setup ran before Apply');
        const provider = field('provider'), apply = find(modal, n => n.tag == 'button' && text(n) == 'Test and apply');
        if (provider.options.map(o => o.value).join('|') !== 'auto|Control D|manual') fail('DNS provider list has duplicates or omits a mode');
        router = 'GL=0\nBUSY=0\nRC=0';
        await apply.onclick();
        select('provider', 'Control D'); select('protocol', 'dot');
        await apply.onclick();
        select('provider', 'manual'); select('protocol', 'doh');
        field('url').value = 'https://dns.nextdns.io/abc123';
        field('bootstrap').value = '1.2.3.999';
        await apply.onclick();
        if (commands().length !== 2) fail('DNS accepted an invalid bootstrap address');
        field('bootstrap').value = '';
        await apply.onclick();
        select('protocol', 'dot');
        field('host').value = 'abc123.dns.nextdns.io';
        await apply.onclick();
        if (commands().length !== 3) fail('DoT accepted a missing server address');
        field('ip').value = '45.90.28.0';
        router = 'GL=0\nBUSY=0\nRC=1\nLAST=restored';
        await apply.onclick();
        const expected = [
            [ 'setup', 'auto' ], [ 'setup', 'preset', 'dot', 'Control D' ],
            [ 'setup', 'manual', 'doh', 'Custom', 'https://dns.nextdns.io/abc123', '' ],
            [ 'setup', 'manual', 'dot', 'Custom', 'abc123.dns.nextdns.io', '45.90.28.0' ],
        ];
        if (JSON.stringify(commands()) !== JSON.stringify(expected) || applied !== 3) fail('DNS selection or completion callback: ' + JSON.stringify(commands()));
        select('provider', 'auto');
        field('filter').value = 'dot';
        router = 'GL=0\nBUSY=0\nRC=0';
        await find(modal, n => n.tag == 'button' && text(n) == 'Compare servers').onclick();
        if (!calls.some(a => a.join() == 'measure,dot') || applied !== 3) fail('DNS measurement applied a setting');
        field('interval').value = '0';
        await apply.onclick();
        if (calls.some(a => a[0] == 'manage')) fail('DNS accepted a zero interval');
        field('interval').value = '2';
        field('force').checked = true;
        field('exceptions').value = 'office.test@192.0.2.1';
        select('provider', 'manual'); select('protocol','dot');
        field('ip').value = '2001:db8::1';
        await apply.onclick();
        const managed = calls.find(a => a[0] == 'manage');
        if (!managed || managed.join('|') != 'manage|2|3|15|0|1|office.test@192.0.2.1|||manual|dot|Custom|abc123.dns.nextdns.io|2001:db8::1')
            fail('advanced DNS options lost: ' + JSON.stringify(managed));
        modal.parent.removeChild(modal);
        modal = null; calls.length = 0; router = 'GL=1';
        await picker.open();
        if (modal || calls.length !== 1) fail('generic DNS setup opened on GL.iNet');
    }

    if (run('service')) {
    const ssrc = page(V, 'service.js');
    let pk = 0, st = 0;
    const stools = Object.assign({}, tools, { getInitState: async () => 1, getSvcInfo: async () => ({ }), execPath: 'zapret2',
        getPackageDict: async () => { pk++; return { zapret2: '1' }; }, getStratList: async () => { st++; return [ ]; } });
    const svc = new Function('fs', 'uci', 'ui', 'view', 'tools', 'updater', 'L', '_', 'E', 'document', ssrc)(
        fs, { load: async () => ({}), get: () => null }, ui, { extend: o => o }, stools, {}, L, s => s, E, doc);
    svc.getExtInfo = async () => ({ });
    asked = [];
    await svc.getAppStatus(); await svc.getAppStatus(); await svc.getAppStatus();
    if (pk !== 1 || st !== 1 || count(/release/) !== 1) fail('service: packages/presets/release read on every poll (' + pk + '/' + st + '/' + count(/release/) + ')');
    if (count(/ps$/) !== 3) fail('service: the process list is not read on every poll');
    }

    if (run('logviewer')) {
    answer = a => /ui-helper\.sh logs/.test(a) ? '/tmp/zapret2+main.log\n/tmp/zapret2+quic.log' : /tail/.test(a) ? '5\nline of ' + a.split(' ')[2] : '';
    const lsrc = page(V, 'dmnlog.js');
    const lv = new Function('view', 'fs', 'uci', 'ui', 'tools', 'E', '_', 'L', 'document', lsrc)(
        { extend: o => o }, fs, { get: () => ({ DAEMON_LOG_ENABLE: '1' }) }, ui, Object.assign({}, tools, { getLineCount: t => t.split('\n').length }), E, s => s, L, doc);
    const data = await lv.load();
    BODY.appendChild(lv.render(data));
    lv.POLL.stop(); await tick(20); asked = [];
    await lv.pollLog();
    if (count(/tail \/tmp\/zapret2\+quic\.log/)) fail('log viewer: the tab not shown was read');
    if (count(/tail \/tmp\/zapret2\+main\.log/) !== 1) fail('log viewer: the tab shown was not read');
    }
    console.log('ok');
    process.exit(0);
})().catch(e => fail(e.stack));
