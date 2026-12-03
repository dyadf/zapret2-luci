const fsn = require('fs'), path = require('path');
const dir = path.join(__dirname, '../../../tools/htdocs/luci-static/resources/view/zapret2');
const src = fsn.readFileSync(path.join(dir, 'strategy.js'), 'utf8');
function E(tag, attrs, children) {
    if (Array.isArray(attrs) || typeof attrs === 'string' || (attrs && attrs.tag)) { children = attrs; attrs = {}; }
    const n = { tag, attrs: attrs || {}, children: [], parentNode: null,
        querySelector(t) { for (const c of this.children) { if (c && c.tag == t) return c; const r = c && c.querySelector && c.querySelector(t); if (r) return r; } return null; },
        remove() { const p = this.parentNode; if (p) p.children = p.children.filter(c => c !== this); },
        replaceChildren(...c) { this.children = []; c.forEach(x => { if (x && typeof x === 'object') x.parentNode = this; this.children.push(x); }); },
        addEventListener(ev, fn) { (this.on = this.on || {})[ev] = fn; },
        getAttribute(k) { return this.attrs[k]; },
        get childNodes() { return this.children; } };
    const add = c => { if (c == null) return; if (Array.isArray(c)) c.forEach(add); else { if (typeof c === 'object') c.parentNode = n; n.children.push(c); } };
    add(children);
    return n;
}
const text = n => n == null ? '' : typeof n === 'string' ? n : (n.children || []).map(text).join(' ');
let tabbed = null, panesRef = null;
const ui = { tabs: { initTabGroup: panes => { panesRef = panes; tabbed = panes.map(p => p.attrs['data-tab'] + '=' + p.attrs['data-tab-title']); } } };
const loaded = [];
let ran = 0;
const mk = (name) => ({ load: () => { loaded.push(name); return Promise.resolve({ name }); }, render: (d) => E('div', {}, [ E('h2', {}, 'Zapret2 - ' + d.name), E('p', {}, 'body of ' + d.name) ]) });
const atui = { viewDef: m => mk(m) }, bc = { viewDef: () => mk('blockcheck') }, diag = { viewDef: () => mk('diagnost') }, yt = { viewDef: () => mk('youtube') };
const mkView = () => new Function('ui', 'view', 'tools', 'atui', 'bc', 'yt', 'diag', 'tg', '_', 'E', src)(ui, { extend: o => o }, { AppName: 'Zapret2', execDefferedAction: () => { ran++; } }, atui, bc, yt, diag, { viewDef: () => mk('telegram') }, s => s, E);
const BASE = '/cgi-bin/luci/admin/services/zapret2/';
(async () => {
    let own = true;
    for (const [ p, name ] of [ [ 'youtube', 'youtube' ], [ 'telegram', 'telegram' ], [ 'diagnost/', 'diagnost' ] ]) {
        global.location = { pathname: BASE + p };
        loaded.length = 0; tabbed = null;
        const pv = mkView(), pg = pv.render(await pv.load());
        if (loaded.join(',') != name || tabbed || !new RegExp('body of ' + name).test(text(pg)) || /Strategy tools/.test(text(pg))) own = false;
    }
    const ownRan = ran;
    loaded.length = 0; tabbed = null; ran = 0;
    global.location = { pathname: BASE + 'strategy' };
    const v = mkView();
    const page = v.render(await v.load());
    const none = loaded.join(',') == 'selection';
    await new Promise(r => setTimeout(r, 10));
    await panesRef[0].on['cbi-tab-active']();
    const first = loaded.join(',') == 'selection' && /body of selection/.test(text(page)) && !/body of blockcheck/.test(text(page));
    await panesRef[2].on['cbi-tab-active']();
    await panesRef[2].on['cbi-tab-active']();
    for (const p of panesRef) await (p.on['cbi-tab-active']() || null);
    const ok = ran == 1 && ownRan == 3 && own && none && first && loaded.join(',') == 'selection,autotune,catalog,blockcheck' && tabbed && tabbed.join(',') == 'selection=Selection,catalog=Strategy catalogs,autotune=Autotune,blockcheck=Blockcheck'
        && (text(page).match(/Zapret2 - /g) || []).length == 1 && /Strategy tools/.test(text(page)) && /body of blockcheck/.test(text(page));
    console.log((ok ? 'OK ' : 'FAIL ') + 'pages of their own: ' + own + ', pending action runs: ' + ran + ' ' + JSON.stringify(tabbed) + ' | ' + text(page).replace(/\s+/g, ' '));
    process.exit(ok ? 0 : 1);
})();
