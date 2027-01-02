const fsn = require('fs'), path = require('path');
const src = fsn.readFileSync(process.env.OLD_TOOLS || path.join(__dirname, '../../../htdocs/luci-static/resources/view/zapret2/tools.js'), 'utf8');
const fail = m => { console.log('FAIL: ' + m); process.exit(1); };
function E(tag, attrs, children) {
    const n = { tag, attrs: attrs || {}, children: [], style: {}, listeners: {}, value: '' };
    const add = c => { if (Array.isArray(c)) c.forEach(add); else if (c != null && c !== '') n.children.push(c); };
    add(children);
    if (tag == 'textarea') n.value = n.children.filter(c => typeof c == 'string').join('');
    n.addEventListener = (e, f) => { n.listeners[e] = f; };
    n.replaceChildren = (...c) => { n.children = c; };
    n.focus = () => {};
    return n;
}
const text = n => n == null ? '' : typeof n === 'string' ? n : (n.children || []).map(text).join(' ');
const all = (n, f, out = []) => { if (Array.isArray(n)) n.forEach(c => all(c, f, out)); else if (n && typeof n === 'object') { if (f(n)) out.push(n); (n.children || []).forEach(c => all(c, f, out)); } return out; };
let modal = null, hidden = 0, alerts = [], uciSet = [];
const ui = { createHandlerFn: (c, f) => f.bind(c), showModal: (t, body) => { modal = { title: t, body }; }, hideModal: () => { hidden++; } };
const uci = { get: () => '\n--filter-tcp=443 --lua-desync=multisplit\n', set: (...a) => uciSet.push(a), save: () => Promise.resolve() };
global.alert = m => alerts.push(m);
global.confirm = () => false;
const tools = new Function('baseclass', 'fs', 'rpc', 'ui', 'uci', 'env_tools', 'E', '_', 'L', 'document', src)(
    { extend: o => o }, {}, { declare: () => () => {} }, ui, uci, { load_env() {} }, E, x => x, {}, { head: { append() {} }, addEventListener() {}, getElementById: () => null });
let checked = [], checkOk = true;
tools.checkNfqwsOpt = async t => { checked.push(t); return { ok: checkOk, text: checkOk ? 'RESULT: OK' : 'bad' }; };
const open = o => { const d = Object.create(tools.strategyEditDialog); d.__init__(Object.assign({ tools }, o)); d.show(); return d; };

(async () => {
    let saved = null;
    let d = open({ actionsOnly: true, value: '--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5  --lua-desync=multisplit:pos=1,midsld', onSave: v => { saved = v; } });
    if (d.textArea.value != '--payload=tls_client_hello\n--lua-desync=fake:blob=fake_default_tls:tcp_md5\n--lua-desync=multisplit:pos=1,midsld') fail('the value is shown one option per line: ' + JSON.stringify(d.textArea.value));
    const opts = all(modal.body, n => n.tag == 'option').map(n => n.attrs.value);
    if (!opts.includes('--lua-desync=multisplit:pos=1,midsld')) fail('the Insert list has the actions');
    if (opts.some(v => /^--filter-|^--new$|HOSTLIST/.test(v))) fail('the Insert list of a device strategy has no filters');
    if (all(modal.body, n => n.tag == 'h4' && text(n) == 'Profiles').length) fail('no profile table for a device strategy');
    if (!all(modal.body, n => n.tag == 'button' && text(n) == 'Check').length) fail('the Check button is there');

    d.textArea.value = '--filter-tcp=443\n--lua-desync=multisplit';
    await d.handleSave();
    if (saved !== null || alerts.length != 1 || hidden) fail('a filter in a device strategy is refused in the window');
    d.textArea.value = '--payload=tls_client_hello';
    await d.handleSave();
    if (saved !== null || alerts.length != 2) fail('a strategy without --lua-desync is refused');

    checkOk = false; checked = [];
    d.textArea.value = '--lua-desync=nosuch';
    await d.handleSave();
    if (saved !== null || checked.length != 1) fail('what nfqws2 refuses is not taken unless confirmed');

    checkOk = true;
    d.textArea.value = '--payload=tls_client_hello\n--lua-desync=multidisorder:pos=1,midsld\n\n--out-range=-d10\n';
    await d.handleSave();
    if (saved != '--payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld --out-range=-d10') fail('the strategy goes back as one line: ' + JSON.stringify(saved));
    if (hidden != 1 || uciSet.length) fail('the window closes and nothing is written to the settings: ' + hidden + ' ' + uciSet.length);

    if (!d.lengthPreview('--blob=sample:0x001122 --lua-desync=test:x=-#sample:y=-#reasm_data') ||
        d.lengthBox.textContent !== '-#sample → -3\n-#reasm_data → −len(reasm_data)') fail('negative length preview');
    if (d.lengthPreview('--lua-desync=test:x=-#') || d.lengthPreview('--lua-desync=test:x=-#bad!')) fail('invalid negative length');
    if (!d.lengthPreview('--lua-desync=test:x=1') || !d.lengthBox.hidden) fail('stale preview');

    modal = null;
    d = open({ });
    if (d.textArea.value != '--filter-tcp=443\n--lua-desync=multisplit') fail('NFQWS2_OPT is read from the settings as before: ' + JSON.stringify(d.textArea.value));
    if (!all(modal.body, n => n.tag == 'option').some(n => n.attrs.value == '--filter-tcp=443')) fail('the NFQWS2_OPT window keeps the filters in Insert');
    if (!all(modal.body, n => n.tag == 'h4' && text(n) == 'Profiles').length) fail('the NFQWS2_OPT window keeps the profile table');
    d.textArea.value = '--filter-tcp=443\n--lua-desync=multisplit:pos=2';
    await d.handleSave();
    if (uciSet.length != 1 || uciSet[0][2] != 'NFQWS2_OPT' || uciSet[0][3] != '\n--filter-tcp=443\n--lua-desync=multisplit:pos=2\n') fail('NFQWS2_OPT is saved to the settings as before: ' + JSON.stringify(uciSet));
    console.log('ok');
})();
