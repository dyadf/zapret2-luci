const { execFileSync } = require('child_process');
const fsn = require('fs'), os = require('os'), path = require('path');
const run = (rows, env) => {
    const d = fsn.mkdtempSync(path.join(os.tmpdir(), 'zapret2-res-'));
    const f = path.join(d, 'res.txt');
    fsn.writeFileSync(f, rows.join('\n') + '\n');
    try {
        return execFileSync(process.execPath, [ path.join(__dirname, 'atui-results.js') ], { env: Object.assign({}, process.env, { RES_FILE: f }, env || {}) }).toString();
    } finally {
        fsn.rmSync(d, { recursive: true, force: true });
    }
};
const pair = (p) => [
    p + '|3|6|100|catalog|--payload=tls_client_hello --lua-desync=multisplit:pos=1',
    p + '|3|6|110|catalog|--payload=tls_client_hello --lua-desync=multidisorder:pos=2',
    p + '|2|6|90|current|--payload=tls_client_hello --lua-desync=hostfakesplit',
    p + '|0|6|0|baseline|--payload=tls_client_hello --lua-desync=pass',
    '#sites|' + p + '|1|2|--payload=tls_client_hello --lua-desync=multisplit:pos=1',
    '#sites|' + p + '|1|2|--payload=tls_client_hello --lua-desync=multidisorder:pos=2',
    '#doms|' + p + '|a.example|--payload=tls_client_hello --lua-desync=multisplit:pos=1',
    '#doms|' + p + '|b.example|--payload=tls_client_hello --lua-desync=multidisorder:pos=2',
];
const auto = (p) => [
    p + '|6|6|80|catalog|--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:ip_autottl=-4,3-20 --lua-desync=multidisorder:pos=2',
    p + '|6|6|120|catalog|--payload=tls_client_hello --lua-desync=multisplit:pos=1',
    p + '|2|6|90|current|--payload=tls_client_hello --lua-desync=hostfakesplit',
    p + '|0|6|0|baseline|--payload=tls_client_hello --lua-desync=pass',
    '#confirmed|' + p + '|--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:ip_autottl=-4,3-20 --lua-desync=multidisorder:pos=2',
    '#confirmed|' + p + '|--payload=tls_client_hello --lua-desync=multisplit:pos=1',
];
const ST1 = '--payload=tls_client_hello --lua-desync=multisplit:pos=1', ST2 = '--payload=tls_client_hello --lua-desync=multisplit:pos=3';
const play = [
    'tls|6|6|80|catalog|' + ST1,
    'tls|6|6|120|catalog|' + ST2,
    'tls|0|6|0|baseline|--payload=tls_client_hello --lua-desync=pass',
    '#confirmed|tls|' + ST1, '#confirmed|tls|' + ST2,
    '#player|tls|7|8|3|3|' + ST1, '#player|tls|8|8|2|2|' + ST2,
    '#hard|tls|rr1.example,rr2.example', '#hardn|tls|2|6|' + ST1, '#hardn|tls|5|6|' + ST2,
    '#sites|tls|2|2|' + ST1, '#sites|tls|2|2|' + ST2,
];
const FK = '--payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_ack=-66000:tcp_ts_up --lua-desync=fakeddisorder:pos=1';
const fk = (p) => [
    p + '|6|6|70|catalog|' + FK,
    p + '|6|6|120|catalog|--payload=tls_client_hello --lua-desync=multidisorder_legacy:pos=6,midsld+2',
    p + '|2|6|90|current|--payload=tls_client_hello --lua-desync=hostfakesplit',
    p + '|0|6|0|baseline|--payload=tls_client_hello --lua-desync=pass',
    '#confirmed|' + p + '|' + FK,
    '#confirmed|' + p + '|--payload=tls_client_hello --lua-desync=multidisorder_legacy:pos=6,midsld+2',
];
const fkpair = (p) => [
    p + '|3|6|100|catalog|' + FK,
    p + '|3|6|110|catalog|--payload=tls_client_hello --lua-desync=multidisorder:pos=2',
    p + '|0|6|0|baseline|--payload=tls_client_hello --lua-desync=pass',
    '#sites|' + p + '|1|2|' + FK, '#sites|' + p + '|1|2|--payload=tls_client_hello --lua-desync=multidisorder:pos=2',
    '#doms|' + p + '|a.example|' + FK, '#doms|' + p + '|b.example|--payload=tls_client_hello --lua-desync=multidisorder:pos=2',
];
const L1 = '--payload=tls_client_hello --lua-desync=multidisorder_legacy:pos=6,midsld+2';
const M1 = '--payload=tls_client_hello --lua-desync=multisplit:pos=2';
const C1 = '--payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld';
const hmx = (win, fake) => [
    'google|6|6|80|catalog|' + L1, 'google|6|6|70|catalog|' + M1, 'google|6|6|90|current|' + C1,
    'google|0|6|0|baseline|--payload=tls_client_hello --lua-desync=pass',
    '#confirmed|google|' + L1, '#confirmed|google|' + M1, '#confirmed|google|' + C1,
    '#sites|google|2|2|' + L1, '#sites|google|2|2|' + M1, '#sites|google|2|2|' + C1,
    '#hard|google|rr1---sn-ixh7yn7e.googlevideo.com', '#hardn|google|3|6|' + L1, '#hardn|google|5|6|' + M1,
    '#ispcache|google|rr1---sn-xguxaxjvh-304e.googlevideo.com',
    '#hardmixr|google|18|16|9|72',
    '#hardmix|google|1|18|1|300|5115|0|10|0.0010|control|--payload=tls_client_hello --lua-desync=pass',
    '#hardmix|google|9|18|8|250|2950|0|0|1.0000|current|' + C1,
    '#hardmix|google|' + (win ? '16|18|15|220|820|8|1|0.0195' : '10|18|9|230|2630|3|2|0.5000') + '|cand|' + L1,
    '#hardmix|google|9|18|9|200|2900|2|2|0.6875|cand|' + M1,
].concat(fake ? [ 'google|6|6|60|catalog|' + FK, '#confirmed|google|' + FK, '#sites|google|2|2|' + FK,
    '#hardmix|google|17|18|16|210|500|9|1|0.0107|cand|' + FK ] : [ ]);
const gw = run(pair('tls'), { GUARD: '#guard|tls|1763200000|8|8|2|8|1|3|worse' }), gk = run(pair('tls'), { GUARD: '#guard|tls|1763200000|8|8|8|8|3|3|ok' });
const recOf = (o) => (/Recommended\s*:\s*(.*?) Apply to NFQWS2_OPT/.exec(o.split('BLOCKCHECK PAGE')[0]) || [])[1] || '';
const hw = run(hmx(true, false)).split('BLOCKCHECK PAGE')[0], hn = run(hmx(false, false)).split('BLOCKCHECK PAGE')[0], hf = run(hmx(false, true)).split('BLOCKCHECK PAGE')[0];
const hs = run(hmx(false, false).map(x => x.startsWith('#hardmixr|') ? x + '|sites' : x.replace('|10|18|9|230|2630|3|2|0.5000|cand|', '|4|18|4|230|4430|1|8|0.0195|cand|')).filter(x => !x.startsWith('#hard')||x.startsWith('#hardmix')).concat([ '#drift|google|9|9|2|9' ])).split('BLOCKCHECK PAGE')[0];
const g = run(pair('google')), t = run(pair('tls')), ga = run(auto('google')), ta = run(auto('tls')), pv = run(play).split('BLOCKCHECK PAGE')[0];
const gf = run(fk('google')), tf = run(fk('tls')), gp = run(fkpair('google')).split('BLOCKCHECK PAGE')[0], tp = run(fkpair('tls')).split('BLOCKCHECK PAGE')[0];
const warn = /Careful with this profile/;
const checks = {
    'google results carry the warning': warn.test(g),
    'google: the pair is offered with ONE state for the whole domain (nld=2)': /Apply both \(circular\)/.test(g) && /circular:fails=1:nld=2 /.test(g) && /kept per domain/.test(g),
    'other profiles have no warning': !warn.test(t),
    'other profiles may get the pair, state per host name': /Apply both \(circular\)/.test(t) && /circular:fails=1 /.test(t) && !/nld=/.test(t),
    'hard servers: the two best strategies offered in turn': /Two strategies in turn for the hard servers/.test(pv) && /multisplit:pos=1 — hard servers 2 \/ 6/.test(pv) && /multisplit:pos=3 — hard servers 5 \/ 6/.test(pv),
    'google: a strategy with ip_autottl is never the recommended one': /multisplit:pos=1/.test(recOf(ga)) && !/autottl/.test(recOf(ga)) && /ip_autottl are listed last/.test(ga),
    'like a player: a lost connection of the burst = not recommended, the numbers are shown': /multisplit:pos=3/.test(recOf(pv)) && /7 \/ 8 · 3 \/ 3/.test(pv) && /8 \/ 8 · 2 \/ 2/.test(pv),
    'hard servers: named, counted in their own column': /Filtered by address.*rr1\.example, rr2\.example/.test(pv) && /Hard servers/.test(pv) && /2 \/ 6/.test(pv) && /5 \/ 6/.test(pv) && !/Hard servers/.test(t),
    'other profiles: ip_autottl is recommended as before': /autottl/.test(recOf(ta)) && !/ip_autottl are listed last/.test(ta),
    'google: a strategy with fake packets is judged like any other': /fakeddisorder/.test(recOf(gf)) && !/fake packets are never recommended here/.test(gf),
    'other profiles: the fake strategy with the better numbers is recommended as before': /fakeddisorder/.test(recOf(tf)) && !/fake packets are never recommended here/.test(tf),
    'google: a pair with a fake strategy is offered again': /Apply both \(circular\)/.test(gp) && /Apply both \(circular\)/.test(tp),
    'side by side: the table with control, in use, delays and wins/losses is shown': /Side by side on the servers filtered by address/.test(hw) && /no bypass \(control\)/.test(hw) && /5\.1 s/.test(hw) && /0\.8 s/.test(hw) && /\+8 \/ −1/.test(hw) && /18 rounds \(16 with an answer\), 9 servers, 72 handshakes/.test(hw),
    'side by side: a clear win there makes the recommendation': /multidisorder_legacy:pos=6,midsld\+2/.test(recOf(hw)),
    'side by side: no clear win = nothing to change, even for a faster one': recOf(hn) == '' && /side by side no strategy beat the one in use clearly/.test(hn),
    'side by side: a fake one that wins clearly is recommended like any other': /fakeddisorder/.test(recOf(hf)) && !/fake packets got through here/.test(hf),
    'side by side: no circular pair for the hard servers after it': !/Two strategies in turn for the hard servers/.test(hw) && !/Two strategies in turn for the hard servers/.test(hn),
    'the provider\'s video servers are named with the reason': /provider's video servers: rr1---sn-xguxaxjvh-304e/.test(hw) && /not the DPI/.test(hw),
    'side by side on blocked sites: a clear loser is not recommended, the next one is; no player delay column': /Side by side on the blocked sites/.test(hs) && /multisplit:pos=2/.test(recOf(hs)) && !/Expected delay/.test(hs) && /\+1 \/ −8/.test(hs),
    'guard: worse after an Apply - said in red with both counts, the rollback offered': /Worse since the strategy applied at/.test(gw) && /8 of 8 right before the change, 2 of 8 at the last check/.test(gw) && /Roll back the config/.test(gw) && !/Worse since/.test(gk) && /holds: 8 of 8/.test(gk) && !/Worse since|Watching the strategy/.test(t),
    'drift: the filter changed during the run - said in red with the numbers': /opened 9 of 9 attempts when it was checked and 2 of 9 at the very end/.test(hs) && !/filter of the provider changed/.test(hw),
};
let ok = true;
for (const k in checks) { if (!checks[k]) ok = false; console.log((checks[k] ? 'ok:   ' : 'FAIL: ') + k); }
process.exit(ok ? 0 : 1);
