const fsn = require('fs');
const VD = require('path').join(__dirname, '../../../tools/htdocs/luci-static/resources/view/zapret2');
const src = fsn.readFileSync(VD + '/diagnost.js', 'utf8');
const ysrc = fsn.readFileSync(VD + '/youtube.js', 'utf8');
const psrc = fsn.readFileSync(VD + '/pins.js', 'utf8');
function E(tag, attrs, children) {
    if (Array.isArray(tag)) { children = tag; tag = "#fragment"; attrs = {}; }
    if (Array.isArray(attrs) || typeof attrs === 'string' || (attrs && attrs.tag)) { children = attrs; attrs = {}; }
    const n = { tag, attrs: attrs || {}, style: {}, children: [], appendChild(c) { this.children.push(c); }, removeChild(c) { this.children = this.children.filter(x => x !== c); }, insertBefore(c, r) { const i = this.children.indexOf(r); if (i < 0) this.children.push(c); else this.children.splice(i, 0, c); },
        setAttribute(k, v) { this.attrs[k] = v; }, cloneNode() { return this; }, querySelectorAll() { return all(this, x => x.tag === "button"); } };
    Object.defineProperty(n, 'firstChild', { get() { return this.children[0]; } });
    const add = c => { if (c == null) return; if (Array.isArray(c)) c.forEach(add); else n.children.push(c); };
    add(children);
    return n;
}
const text = n => n == null ? '' : typeof n === 'string' ? n : (n.children || []).map(text).join(' ');
const all = (n, f, out = []) => { if (n && typeof n === 'object') { if (f(n)) out.push(n); (n.children || []).forEach(c => all(c, f, out)); } return out; };
String.prototype.format = function(...a) { let i = 0; return this.replace(/%[sd%]/g, (m) => m == '%%' ? '%' : a[i++]); };
let sent = null, loadOut = '', ytLog = null;
const fs = { exec: async (c, a) => {
    if (a[0] === 'ytlog') return ytLog;
    if (a[0] === 'load') return { code: 0, stdout: loadOut };
    if (a[1] === 'rate' || a[1] === 'method' || a[1] === 'mode' || a[1] === 'master' || a[1] === 'wintest' || a[1] === 'win' || a[1] === 'syn' || a[1] === 'self' || a[1] === 'item' ||(a[0] === 'skipcache' && a[1] === 'open') || ((a[0] === 'pin' || a[0] === 'ytauto' || a[0] === 'gvn') && a[1] !== 'status')) sent = a;
    return { code: 0, stdout: '' };
} };
const ui = { createHandlerFn: (c, f) => f, showModal: () => {}, hideModal: () => {}, addNotification: () => {} };
const tools = Object.assign({ BTN: { positive: 'p', action: 'a', negative: 'n', neutral: 'u' }, btnRow: (...e) => e, diagPath: '/diag.sh', devicesPath: '/devices.sh', diagLogFN: '/tmp/zapret2.d/diag.log',
    execAndRead: async ({ cmd, callback, ctx }) => { sent = cmd.slice(1); return callback.call(ctx, 0, ''); } }, require('./real-tools.js')(E));
const L = { resolveDefault: (p, d) => Promise.resolve(p).catch(() => d) };
const pmod = new Function('baseclass', 'fs', 'ui', 'tools', 'E', '_', 'L', 'document', psrc)({ extend: o => o }, fs, ui, tools, E, s => s, L, {});
const mod = new Function('baseclass', 'fs', 'ui', 'tools', 'pins', 'E', '_', 'L', 'document', src)({ extend: o => o }, fs, ui, tools, pmod, E, s => s, L, {});
const ymod = new Function('baseclass', 'fs', 'ui', 'tools', 'pins', 'E', '_', 'L', 'document', ysrc)({ extend: o => o }, fs, ui, tools, pmod, E, s => s, L, {});
const fail = (m) => { console.log('FAIL: ' + m); process.exit(1); };
global.confirm = () => true;
const flat = n => text(n).replace(/\s+/g, ' ');
const btn = (n, label) => all(n, x => x.tag === 'button' && text(x) === label)[0];
(async () => {
    const d = mod.viewDef(), y = ymod.viewDef();
    d.dnsChoice = E('div');
    d.showDnsChoice('GL-DNS|3|24|3|dot|google_dns|Default|tls://dns.google|8.8.8.8');
    if (d.dnsChoice.hidden || !/DoT.*google_dns.*3\/3.*24 ms.*tls:\/\/dns.google.*8.8.8.8/.test(flat(d.dnsChoice))) fail('GL DNS result');
    d.showDnsChoice('GL-DNS|failed');
    if (!/No firmware DNS preset/.test(flat(d.dnsChoice)) || /google_dns/.test(flat(d.dnsChoice))) fail('stale GL DNS result');
    d.showDnsChoice('clean OpenWrt');
    if (!d.dnsChoice.hidden || d.dnsChoice.firstChild) fail('GL DNS on clean OpenWrt');
    const entry = (status, bytes, host = 'rr1.googlevideo.com') => ({
        request: { url: 'https://' + host + '/videoplayback?token=private', method: 'POST' },
        response: { status, content: { size: bytes.length, encoding: 'base64', text: Buffer.from(bytes).toString('base64') } }
    });
    const panel = y.loadPanel();
    const logButton = all(panel, b => b.tag === 'button' && text(b).includes('Connection log'))[0];
    const status = all(panel, p => p.attrs && p.attrs.role === 'status')[0];
    ytLog = {code:0, stdout:[
        'monitor|auto|1',
        'trial|1321|192.168.8.206|192.0.2.1|430750|600000|improved|1621|idle',
        'flow|1290|192.168.8.206|32100|192.0.2.1|tcp|430750|relay|1|0|4'
    ].join('\n')};
    await logButton.attrs.click();
    if (!status.textContent.includes('3.45 Mbps → 4.80 Mbps') ||
        !status.textContent.includes('192.168.8.206 / 32100') ||
        !status.textContent.includes('Steady 2–5 Mbps')) fail('YouTube log display');
    ytLog = {code:1};
    await logButton.attrs.click();
    if (!status.textContent.includes('Measurement unavailable') || logButton.disabled) fail('YouTube log error');
    const report = (...entries) => y.playbackReport({ log: { entries } });
    const slow = { ...entry(206, [1,2]), timings:{ receive:6100 } };
    if (!report(slow).includes('Slow responses') || report(slow).includes('private')) fail('slow video');
    slow.timings.receive = 20;
    if (report(slow).includes('Slow responses')) fail('fast video');
    if (y.flowSnapshot('tcp 10.1.1.2 4567 10.2.2.3 500 65536').size !== 1 || y.flowSnapshot('').size) fail('flow accounting');
    const long = [[22723000,59890], [24500000,66000], [18550000,48710]].map(([size, receive]) => ({
        ...entry(200, []), response:{status:200, bodySize:size, content:{size}}, timings:{receive}
    }));
    if (!report(...long).includes('Median 3.04 Mbps · Range 2.97–3.05 Mbps')) fail('1440p sustained throughput');
    const reject = entry(200, [47, 2, 8, 0, 58, 4, 8, 3, 16, 10]);
    if (!report(reject).includes('rejected the player') || report(reject).includes('private')) fail('stream rejection or privacy');
    for (const bytes of [[58, 2, 8, 2], [58, 4, 8, 3], [47, 4, 58, 2, 8, 3], [58, 192]]) {
        if (!report(entry(200, bytes)).includes('No confirmed')) fail('false rejection from ' + bytes);
    }
    if (!report(entry(403, [], 'notgooglevideo.com')).includes('No Google')) fail('wrong HAR domain');
    if (!report(entry(403, [])).includes('denied') || !report(entry(429, [])).includes('limited')) fail('HTTP refusal');
    if (!report(entry(0, []), entry(503, [])).includes('cancelled 2')) fail('request failures');
    y.hosts = [ { mac: 'aa:bb:cc:dd:ee:01', name: 'phone', v4: [ '192.168.8.20' ], v6: [] },
                { mac: 'aa:bb:cc:dd:ee:02', name: 'tv', v4: [ '192.168.8.30' ], v6: [] } ];
    y.loadYT = async () => {};
    y.ytBox = E('div');
    const SC = [ 'sc|on', 'nets|85.113.32.0/24', 'built|1700000000', 'default|auto',
        'dev|aa:bb:cc:dd:ee:01|-|auto|off|1700000100|refused 7 times, not one connection to Google\'s servers: it gets the cache',
        'dev|aa:bb:cc:dd:ee:02|-|auto|on||', 'dev|10.0.0.5|on|on|on|1700000000|', 'dev|aa:bb:cc:dd:ee:03|-|auto|on||',
        'cnt|aa:bb:cc:dd:ee:01|5|2|0|0|0|5|2', 'cnt|aa:bb:cc:dd:ee:02|1|0|0|3|2|1|0', 'refused|10|3' ].join('\n');
    const FF = [ 'ff|on', 'nets|74.125.104.0/24', 'stat|9|3|6|1|12|12', 'default|on',
        'dev|aa:bb:cc:dd:ee:02|off|off|off|1700000100|', 'dev|aa:bb:cc:dd:ee:01|-|on|on||', 'dev|aa:bb:cc:dd:ee:03|-|on|on||',
        'fdev|aa:bb:cc:dd:ee:01|6|1|9|0', 'fcnt|*|40' ].join('\n');
    const R = t => y.ytBox.children.find(n => n.attrs && n.attrs['class'] === 'cbi-value' && flat(n).trim().indexOf(t) === 0) || fail('no row "' + t + '"');
    y.showYT(SC, FF);
    let rows = y.ytBox.children.filter(n => n.attrs['class'] === 'cbi-value');
    if (rows.length !== 7) fail('switch lines: ' + rows.length);
    const TITLES = [ 'Provider\'s cache', 'Quick end of cut handshakes', 'Small window', 'YouTube TCP window', 'Retry at a sustained low rate', 'Quick end of a silent connection', 'YouTube check after a restart' ];
    TITLES.forEach((t, i) => { if (flat(rows[i]).trim().indexOf(t) !== 0) fail('row ' + i + ' is not "' + t + '": ' + flat(rows[i])); });
    let l0 = flat(rows[0]), l1 = flat(rows[1]);
    if (!/Automatic\. Without the cache: tv\. With the cache: phone\./.test(l0)) fail('cache line: ' + l0);
    if (!/On, running\. Handshakes ended so far: 6 of 9\..*Excluded: tv\./.test(l1)) fail('watcher line: ' + l1);
    if (!/positive/.test(btn(rows[0], 'Auto').attrs['class']) || /positive/.test(btn(rows[0], 'On').attrs['class'])) fail('the mode in force is not marked');
    if (!btn(rows[1], 'Auto') || !/positive/.test(btn(rows[1], 'On').attrs['class'])) fail('the watcher row: Auto offered, On marked');
    await btn(rows[0], 'On').onclick();
    if (sent.join(' ') !== 'skipcache mode others on') fail('cache on sent: ' + (sent || []).join(' '));
    sent = null; await btn(rows[0], 'Auto').onclick();
    if (sent) fail('pressing the mode in force sent ' + sent.join(' '));
    await btn(rows[1], 'Off').onclick();
    if (sent.join(' ') !== 'fastfail item watcher off') fail('watcher off sent: ' + (sent || []).join(' '));
    let dev = y.ytBox.children.find(n => n.tag === 'details');
    if (!dev || !/By hand, per device/.test(flat(dev.children[0]))) fail('no per-device fold');
    let tables = all(dev, n => n.tag === 'table');
    let first = tables[0].children.filter(n => n.tag === 'tr').slice(1), rest = tables[1] ? tables[1].children.filter(n => n.tag === 'tr').slice(1) : [];
    if (first.length !== 3 || rest.length !== 1) fail('device rows: ' + first.length + ' + ' + rest.length);
    if (!/Other devices \(1\): no YouTube traffic/.test(flat(dev))) fail('the fold of the others');
    let ph = first.find(r => /phone/.test(flat(r))), tv = first.find(r => /tv/.test(flat(r))), ip = first.find(r => /10\.0\.0\.5/.test(flat(r)));
    let cells = (r) => r.children.filter(n => n.tag === 'td');
    if (!ph || !/with cache/.test(flat(cells(ph)[1])) || !btn(cells(ph)[2], 'Exclude')) fail('phone row: ' + flat(ph));
    if (!/excluded/.test(flat(cells(tv)[2])) || !btn(cells(tv)[2], 'Include')) fail('tv row: ' + flat(tv));
    let tip = all(ph, n => n.tag === 'span' && n.attrs.title && /refused 7 times/.test(n.attrs.title));
    if (!tip.length || !/7 new connections to the cache \(0 carried data\), 0 to Google \(0 carried data\), 7 refused/.test(tip[0].attrs.title)) fail('phone cache tooltip');
    await btn(cells(ph)[1], 'Off').onclick();
    if (sent.join(' ') !== 'skipcache mode aa:bb:cc:dd:ee:01 off') fail('device off sent: ' + sent.join(' '));
    await btn(cells(ip)[1], 'Auto').onclick();
    if (sent.join(' ') !== 'skipcache mode 10.0.0.5 default') fail('back to the default sent: ' + sent.join(' '));
    await btn(cells(ph)[2], 'Exclude').onclick();
    if (sent.join(' ') !== 'fastfail mode aa:bb:cc:dd:ee:01 off') fail('watcher exclude sent: ' + sent.join(' '));
    await btn(cells(tv)[2], 'Include').onclick();
    if (sent.join(' ') !== 'fastfail mode aa:bb:cc:dd:ee:02 default') fail('watcher include sent: ' + sent.join(' '));
    y.showYT(SC, FF + '\nwin|test|3|4|1|4\nwinsw|on');
    if (!/^Small window .*On: being tested - answered with it 3 of 4, without it 1 of 4\./.test(flat(R('Small window')).trim())) fail('win test line: ' + flat(R('Small window')));
    if (btn(R('Small window'), 'Test the small window again')) fail('a test-again button while testing');
    if (/Small window/.test(flat(R('Quick end of cut handshakes')))) fail('the small window is still in the line of the quick end');
    y.showYT(SC, FF + '\nwin|off|9|20|10|20\nwinsw|on');
    if (!/On, but not used: it did not help - answered with it 9 of 20, without it 10 of 20\./.test(flat(R('Small window')))) fail('win off line: ' + flat(R('Small window')));
    sent = null; await btn(R('Small window'), 'Test the small window again').onclick();
    if (!sent || sent.join(' ') !== 'fastfail wintest') fail('test again sent: ' + (sent || []).join(' '));
    sent = null; await btn(R('Small window'), 'Off').onclick();
    if (!sent || sent.join(' ') !== 'fastfail item win off') fail('small window off sent: ' + (sent || []).join(' '));
    y.showYT(SC, FF + '\nwin|on|9|10|4|10\nwinsw|off');
    if (!/Off\./.test(flat(R('Small window'))) || btn(R('Small window'), 'Test the small window again')) fail('win switched off line: ' + flat(R('Small window')));
    sent = null; await btn(R('Small window'), 'On').onclick();
    if (!sent || sent.join(' ') !== 'fastfail item win on') fail('small window on sent: ' + (sent || []).join(' '));
    y.showYT(SC, FF + '\nwin|on|9|10|4|10\nwinsw|on\nws|on|9|10|8|10|2100|10|900|10\nwssw|on');
    if (!/Selected wssize_fixer.*2100.*900/.test(flat(R('YouTube TCP window')))) fail('comparison');
    y.showYT(SC, FF + '\nwin|on|9|10|4|10\nwinsw|on\nws|on|9|10|8|10|2100|10|900|10|3210|8|1|1|2|1456|6|2|2|0\nwssw|on');
    if (!/3210 KiB \(8\).*gaps 2.*1456 KiB \(6\)/.test(flat(R('YouTube TCP window')))) fail('sustained comparison');
    for (const mode of ['wssize', 'wssize_fixer', 'off', 'auto']) {
        y.showYT(SC, FF + '\nmethod|' + (mode == 'auto' ? 'wssize' : 'auto'));
        sent = null;
        await btn(R('YouTube TCP window'), mode == 'auto' ? 'Auto' : mode == 'off' ? 'Off' : mode).onclick();
        if (!sent || sent.join(' ') !== 'fastfail method ' + mode) fail('window method ' + mode);
    }
    y.showYT(SC, FF + '\nmethod|off\nwin|on|9|10|4|10\nwinsw|on\nws|on|9|10|8|10|2100|10|900|10');
    if (/Selected|Measured connections/.test(flat(R('YouTube TCP window'))) ||
        !btn(R('Small window'), 'Test the small window again')) fail('TCP switch disabled independent small window');
    y.showYT(SC, FF + '\ncut|off\nmethod|wssize_fixer\nwinsw|off\nrate|auto');
    if (!/Off\./.test(flat(R('Quick end of cut handshakes'))) || !/wssize_fixer/.test(flat(R('YouTube TCP window')))) fail('independent TCP controls');
    sent = null; await btn(R('Retry at a sustained low rate'), 'On').onclick();
    if (!sent || sent.join(' ') !== 'fastfail rate on') fail('rate mode');
    y.showYT(SC, FF + '\nwin|on|9|10|4|10\nwinsw|on\nwssw|offload');
    if (!/Window scaling: not used, flow offloading is on/.test(flat(R('YouTube TCP window')))) fail('offloading');
    y.showYT(SC, FF);
    if (!/^Quick end of a silent connection .*Off: a connection that gets no answer waits until the player gives it up \(about 5 seconds\)\.$/.test(flat(R('Quick end of a silent connection')).trim())) fail('syn off line: ' + flat(R('Quick end of a silent connection')));
    sent = null; await btn(R('Quick end of a silent connection'), 'On').onclick();
    if (!sent || sent.join(' ') !== 'fastfail item syn on') fail('syn on sent: ' + (sent || []).join(' '));
    y.showYT(SC, FF + '\nsynsw|on\nsyn|7|5|0');
    if (!/On\. Silent connections refused: 7; data came to the device within 4 seconds after one: 5 times\.$/.test(flat(R('Quick end of a silent connection')).trim())) fail('syn on line: ' + flat(R('Quick end of a silent connection')));
    sent = null; await btn(R('Quick end of a silent connection'), 'Off').onclick();
    if (!sent || sent.join(' ') !== 'fastfail item syn off') fail('syn off sent: ' + (sent || []).join(' '));
    y.showYT(SC, FF + '\nsynsw|on\nsyn|20|0|1');
    if (!/It switched itself off until zapret2 restarts: 20 silent connections refused and no device got data after one\./.test(flat(R('Quick end of a silent connection')))) fail('syn self-off line: ' + flat(R('Quick end of a silent connection')));
    y.showYT(SC, 'ff|off\nnets|74.125.104.0/24\ndefault|off\nsynsw|on');
    if (!/Waiting for the packet handler\./.test(flat(R('Quick end of a silent connection')))) fail('syn without the watcher: ' + flat(R('Quick end of a silent connection')));
    y.showYT(SC + '\nopen|on|1|3', FF);
    rows = y.ytBox.children.filter(n => n.attrs['class'] === 'cbi-value');
    if (rows.length !== 8) fail('switch lines with the stuck player row: ' + rows.length);
    if (!/^Cache for a stuck player .*On\. The cache is open now for 1 devices; opened 3 times so far\./.test(flat(rows[1]).trim())) fail('stuck player line: ' + flat(rows[1]));
    if (!/^Provider's cache/.test(flat(rows[0]).trim()) || !/^Quick end of cut handshakes/.test(flat(rows[2]).trim())) fail('the rows around the stuck player: ' + flat(rows[0]) + ' / ' + flat(rows[2]));
    sent = null; await btn(rows[1], 'Off').onclick();
    if (!sent || sent.join(' ') !== 'fastfail item open off') fail('stuck player off sent: ' + (sent || []).join(' '));
    y.showYT(SC + '\nopen|noname', FF);
    if (!/Not used: it needs the video servers by name/.test(flat(R('Cache for a stuck player')))) fail('stuck player without names: ' + flat(R('Cache for a stuck player')));
    if (y.ytBox.children.some(n => /^YouTube speed-up/.test(flat(n).trim()))) fail('a group row for the speed-up');
    y.showYT(SC + '\nopen|on|1|3', FF + '\nself|on');
    rows = y.ytBox.children.filter(n => n.attrs['class'] === 'cbi-value');
    if (rows.length !== 8) fail('rows in the automatic mode: ' + rows.map(flat).join(' / '));
    for (const t of [ 'Cache for a stuck player', 'Quick end of cut handshakes', 'Small window', 'YouTube TCP window', 'Retry at a sustained low rate', 'Quick end of a silent connection' ])
        if (!/positive/.test(btn(R(t), 'Auto').attrs['class']) || /positive/.test(btn(R(t), t == 'YouTube TCP window' ? 'wssize' : 'On').attrs['class'])) fail('automatic is not marked: ' + t);
    if (y.ytBox.children.some(n => n.tag === 'details' && /What the router decided/.test(flat(n.children[0])))) fail('a fold over the functions');
    sent = null; await btn(R('Quick end of a silent connection'), 'On').onclick();
    if (!sent || sent.join(' ') !== 'fastfail item syn on') fail('a function by hand sent: ' + (sent || []).join(' '));
    y.showYT(SC, FF + '\nwinsw|on\nself|on|||win');
    if (!/positive/.test(btn(R('Small window'), 'On').attrs['class']) || !/positive/.test(btn(R('Quick end of cut handshakes'), 'Auto').attrs['class'])) fail('one function by hand, the others automatic');
    sent = null; await btn(R('Small window'), 'Auto').onclick();
    if (!sent || sent.join(' ') !== 'fastfail item win auto') fail('back to automatic sent: ' + (sent || []).join(' '));
    y.showYT(SC, FF + '\nself|on|pend');
    if (!y.ytBox.children.some(n => n.tag === 'p' && /Automatic\. zapret2 restarts between 04:00 and 05:00 to apply a decision\./.test(flat(n)))) fail('no note of a pending restart');
    y.showYT(SC, FF, 'auto|on\nlast|1700000000\n@crit|yt-addr-dead|-|rr1---sn-x.googlevideo.com|4\n@ok|yt-cache|-|rr1---sn-a-b.googlevideo.com|30');
    if (!/^YouTube check after a restart .*On\. The last one .*: 1 findings need attention \(the Diagnostics tab\)\./.test(flat(R('YouTube check after a restart')).trim())) fail('auto line: ' + flat(R('YouTube check after a restart')));
    sent = null; await btn(R('YouTube check after a restart'), 'Off').onclick();
    if (!sent || sent.join(' ') !== 'ytauto off') fail('auto off sent: ' + (sent || []).join(' '));
    y.showYT(SC, FF, 'auto|off');
    if (!/Off\.$/.test(flat(R('YouTube check after a restart')).trim())) fail('auto off line: ' + flat(R('YouTube check after a restart')));
    y.showYT(SC, FF, 'auto|on');
    if (!/On: it runs a minute after zapret2 starts\./.test(flat(R('YouTube check after a restart')))) fail('auto never line: ' + flat(R('YouTube check after a restart')));
    y.showYT(SC, 'ff|on\nstat|12|0|0|0|12|0\nblind|1\ndefault|on');
    if (!/Blind: .*switches itself off/.test(flat(R('Quick end of cut handshakes')))) fail('blind line: ' + flat(R('Quick end of cut handshakes')));
    y.showYT('sc|off\ndefault|auto', 'ff|off\ndefault|auto');
    if (!/No cache server of the provider is known yet/.test(flat(y.ytBox.children[0]))) fail('no cache line');
    if (!/On: waits for the filtered video servers/.test(flat(R('Quick end of cut handshakes')))) fail('waiting line: ' + flat(R('Quick end of cut handshakes')));
    y.showYT('sc|off\ndefault|off', 'ff|off\nnets|74.125.104.0/24\ndefault|on\nwhy|kmod-nft-queue is missing');
    if (!/Off: every device uses the cache/.test(flat(y.ytBox.children[0]))) fail('cache off line: ' + flat(y.ytBox.children[0]));
    if (!/On: cannot run here - kmod-nft-queue is missing/.test(flat(R('Quick end of cut handshakes')))) fail('cannot run line');
    y.showYT(SC, 'ff|off\nnets|74.125.104.0/24\ndefault|on\nhold|1700600000');
    if (!/On: switched itself off until .* went past the firewall/.test(flat(R('Quick end of cut handshakes')))) fail('hold line: ' + flat(R('Quick end of cut handshakes')));
    y.showYT(SC, 'ff|off\nnets|74.125.104.0/24\ndefault|on\ntry|1700600000');
    if (!/On: the last start failed .*a day later/.test(flat(R('Quick end of cut handshakes')))) fail('try line: ' + flat(R('Quick end of cut handshakes')));
    y.showYT(SC, 'ff|off\nnets|74.125.104.0/24\ndefault|off');
    if (!/^Quick end of cut handshakes .*Off\.$/.test(flat(R('Quick end of cut handshakes')).trim())) fail('watcher off line: ' + flat(R('Quick end of cut handshakes')));
    const PINS = [ 'pin|on', 'dnsmasq|ok',
        'dom|x.test|user|1700000000|-||1.2.3.4|the address from DNS works (3/3)', 'new|y.test|site' ].join('\n');
    const po = pmod.block(d);
    po.show(PINS);
    let pl = flat(po.box.children[0]);
    if (!/^Pin working addresses .*On\. Nothing pinned/.test(pl.trim())) fail('pin line of Diagnostics: ' + pl);
    let ptr = all(po.box, n => n.tag === 'tr').slice(1);
    if (ptr.length !== 2) fail('pin rows: ' + ptr.length);
    if (!/x\.test .*the address from DNS works/.test(flat(ptr[0])) || !/y\.test .*Sites check .*waits for the next minute/.test(flat(ptr[1]))) fail('pin rows of Diagnostics: ' + ptr.map(flat).join(' / '));
    await btn(ptr[0], 'Remove').onclick();
    if (sent.join(' ') !== 'pin del x.test') fail('remove sent: ' + sent.join(' '));
    po.show('pin|on\ndom|q.test|user|1|9.9.9.9|1|1.1.1.1|x');
    await btn(po.box.children[0], 'Off').onclick();
    if (sent.join(' ') !== 'pin off') fail('pin off sent: ' + sent.join(' '));
    po.show('pin|on');
    po.input.value = ' a.test ';
    await btn(po.box, 'Add').onclick();
    if (sent.join(' ') !== 'pin add a.test') fail('add sent: ' + sent.join(' '));
    await btn(po.box, 'Check now').onclick();
    if (sent.join(' ') !== 'pin check') fail('check sent: ' + sent.join(' '));
    if (!/On\. No name found blocked by address yet/.test(flat(po.box.children[0]))) fail('empty line: ' + flat(po.box.children[0]));
    po.show('pin|on\ndnsmasq|notaken\ndom|q.test|user|1|9.9.9.9|1|1.1.1.1|x');
    if (!/dnsmasq does not answer the pinned addresses/.test(flat(po.box.children[0]))) fail('notaken line');
    po.show('pin|off\ndom|q.test|user|1|9.9.9.9|1|1.1.1.1|x');
    if (!/^Pin working addresses .*Off\.$/.test(flat(po.box.children[0]).trim())) fail('pin off line: ' + flat(po.box.children[0]));
    d.healthBox = E('div'); d.lastRow = E('div'); d.logArea = { value: '', scrollTop: 0 }; d.logFold = null;
    d.showLast('kind|health|1700000000\nkind|sites|1700000100\nkind|youtube|1700000200\nfind|youtube|1700000200\nF@crit|yt-addr-dead|-|rr1---sn-x.googlevideo.com|4', true);
    if (!/^YouTube, .*: .*rr1---sn-x\.googlevideo\.com is filtered by address and none of 4 connections got through/.test(flat(d.healthBox).trim())) fail('last findings: ' + flat(d.healthBox));
    let lb = all(d.lastRow, x => x.tag === 'button').map(text);
    if (lb.length !== 3 || !/^Health/.test(lb[0]) || !/^Sites/.test(lb[1]) || !/^YouTube/.test(lb[2])) fail('last result buttons: ' + lb.join(' | '));
    d.showLast('kind|health|1700000300\nfind|health|1700000300\nF@ok|running|-', true);
    if (!/rr1---sn-x/.test(flat(d.healthBox))) fail('the kept findings replaced what is shown');
    if (all(d.lastRow, x => x.tag === 'button').length !== 1) fail('the row of last results is not rebuilt');
    d.loadBox = { textContent: '' };
    loadOut = 'load|0.31|0.25|0.20\ncpu|7|4\nmem|1024|612\nct|812|65536\nnfq|4846|3|2\nnfq|5001|2|1\n';
    await d.loadLoad();
    if (d.loadBox.textContent !== 'Router: CPU 7 % (4 cores, load 0.31) · memory: 612 of 1024 MB free · connections: 812 of 65536 · nfqws2: 2, 5 MB, 3 % of one core.')
        fail('load line: ' + d.loadBox.textContent);
    tools.AppName = 'zapret2'; tools.bindPrefs = () => {};
    const page = d.renderPage({ watch: '#cfg|0|17 * * * *|' });
    const folds = all(page, n => n.tag === 'details').map(n => flat(n.children[0]));
    for (const f of [ 'What each check does', 'The log of the check', 'Scheduled check' ])
        if (!folds.includes(f)) fail('fold missing: ' + f + ' (have: ' + folds.join(', ') + ')');
    if (all(page, n => n.tag === 'details' && 'open' in n.attrs).length) fail('a fold is open on a fresh page');
    if (d.scBox || d.ffBox || d.btn_ffon) fail('old switch boxes are still built');
    if (d.ytBox || /Provider's cache|Quick end of cut/.test(flat(page))) fail('the YouTube switches are still on the Diagnostics tab');
    if (!/YouTube check/.test(flat(page))) fail('the YouTube check left Diagnostics');
    if (!/Blocked addresses/.test(flat(page)) || !d.pin || !d.pin.box) fail('the blocked addresses left Diagnostics');
    const ypage = y.renderPage({});
    if (!y.ytBox || !/YouTube/.test(flat(ypage)) || !/YouTube check on the Diagnostics tab/.test(flat(ypage)) || !btn(ypage, 'Refresh')) fail('the YouTube tab: ' + flat(ypage));
    if (/Blocked addresses|Temporary bans|Video servers by name|Filtered video servers/.test(flat(ypage)) || y.pin || y.gvBox) fail('a removed block is still on the YouTube tab: ' + flat(ypage));
    d.setBusy(true); if (!d.btn_yt.disabled || !d.btn_wnow.disabled) fail('setBusy');
    console.log('ok');
})().catch(e => fail(e.stack));
