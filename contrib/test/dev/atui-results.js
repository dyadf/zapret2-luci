const fsn = require('fs');
const src = fsn.readFileSync(process.argv[2] || require("path").join(__dirname, "../../../tools/htdocs/luci-static/resources/view/zapret2/atui.js"), "utf8");
const RES = process.env.RES_FILE ? fsn.readFileSync(process.env.RES_FILE, "utf8") : [
    'tls|6|6|120|catalog|--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5 --lua-desync=multisplit:pos=1',
    'tls|6|6|90|catalog|--lua-desync=multisplit:pos=2',
    'tls|5|6|80|current|--lua-desync=hostfakesplit',
    'tls|0|6|0|baseline|--lua-desync=pass',
    '#confirmed|tls|--lua-desync=multisplit:pos=2',
    '#confirmed|tls|--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5 --lua-desync=multisplit:pos=1',
    '#1620|tls|3|5|--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5 --lua-desync=multisplit:pos=1',
    '#1620|tls|5|5|--lua-desync=multisplit:pos=2',
    '#partial|9|4',
].join('\n');
function E(tag, attrs, children) {
    if (Array.isArray(tag)) return { tag: 'frag', children: tag };
    if (Array.isArray(attrs) || typeof attrs === 'string' || (attrs && attrs.tag)) { children = attrs; attrs = {}; }
    const n = { tag, attrs: attrs || {}, children: [], appendChild(c) { this.children.push(c); }, replaceChildren(...c) { this.children = c; } };
    const add = c => { if (c == null) return; if (Array.isArray(c)) c.forEach(add); else n.children.push(c); };
    add(children);
    return n;
}
const text = n => n == null ? '' : typeof n === 'string' ? n : ((n.attrs && n.attrs.title) ? n.attrs.title + ' ' : '') + (n.children || []).map(text).join(' ');
String.prototype.format = function(...a) { let i = 0; return this.replace(/%[sd]/g, () => a[i++]); };
const fs = { exec: async (c, a) => ({ code: 0, stdout: (a && a[0] == 'actions') ? 'tls|--lua-desync=multisplit:pos=2\nquic|--x' : ((a && a[0] == 'view') ? RES : ((a && a[0] == 'guard' && a.length == 1) ? (process.env.GUARD || '') : '')) }), read_direct: async f => f.includes('res') ? RES : '' };
const tools = Object.assign({ BTN: { positive: 'p', action: 'a', negative: 'n', neutral: 'u' }, btnRow: (...e) => e, POLLER: function() {}, atResFN: '/tmp/zapret2.d/autotune.res' }, require('./real-tools.js')(E));
const atui = new Function('baseclass', 'fs', 'uci', 'ui', 'tools', 'E', '_', 'L', src)(
    { extend: o => o }, fs, {}, { createHandlerFn: (c, f) => f }, tools, E, s => s, { resolveDefault: (p, d) => Promise.resolve(p).catch(() => d) });
(async () => {
    const d = atui.viewDef('catalog');
    d.resBox = E('div'); d.files = '/tmp/zapret2.d/autotune';
    await d.renderResults();
    console.log(text(d.resBox).replace(/\s+/g, ' '));
    const bsrc = fsn.readFileSync(require("path").join(__dirname, "../../../tools/htdocs/luci-static/resources/view/zapret2/blockcheck.js"), "utf8");
    const b = new Function('baseclass', 'tools', 'fs', 'ui', '_', 'E', 'atui', bsrc)({ extend: o => o }, tools, fs, { createHandlerFn: (c, f) => f }, s => s, E, atui).viewDef();
    b.resBox = E('div'); b.files = '/tmp/zapret2.d/at.blockcheck';
    await b.renderResults();
    console.log('BLOCKCHECK PAGE: ' + text(b.resBox).replace(/\s+/g, ' '));
})().catch(e => { console.log('ERROR', e.stack); process.exit(1); });
