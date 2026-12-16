const { execFileSync } = require('child_process');
const fsn = require('fs'), os = require('os'), path = require('path');
const run = (rows) => {
    const d = fsn.mkdtempSync(path.join(os.tmpdir(), 'zapret2-dns-'));
    const f = path.join(d, 'res.txt');
    fsn.writeFileSync(f, rows.join('\n') + '\n');
    try {
        return execFileSync(process.execPath, [ path.join(__dirname, 'atui-results.js') ], { env: Object.assign({}, process.env, { RES_FILE: f }) }).toString();
    } finally {
        fsn.rmSync(d, { recursive: true, force: true });
    }
};
const S1 = '--payload=tls_client_hello --lua-desync=multisplit:pos=1', S2 = '--payload=tls_client_hello --lua-desync=multisplit:pos=2';
const nothing = [
    'tls|0|6|0|catalog|' + S1, 'tls|0|6|0|current|' + S2, 'tls|0|6|0|baseline|--lua-desync=pass',
    '#sites|tls|0|2|' + S1, '#sites|tls|0|2|' + S2,
    '#dead|tls|a.example', '#dead|tls|b.example',
];
const works = [
    'tls|6|6|100|catalog|' + S1, 'tls|0|6|0|current|' + S2, 'tls|0|6|0|baseline|--lua-desync=pass',
    '#sites|tls|2|2|' + S1, '#sites|tls|0|2|' + S2, '#confirmed|tls|' + S1,
];
const ways = [ '#dnsdoh|cloudflare|ok', '#dnsdoh|google|fail', '#dnsdot|dns.google|ok', '#dnsdot|cloudflare-dns.com|fail' ];
const spoof = [ '#dns|tls|a.example|spoof|10.0.0.1|104.16.1.1|10.0.0.1', '#dnsplain|tampered|a.example', '#dnsenc||0' ];
let fails = 0;
const check = (name, cond) => { console.log((cond ? '  [PASS] ' : '  [FAIL] ') + name); if (!cond) fails++; };

let o = run(nothing.concat(ways, spoof));
check('nothing opened + a spoofed domain: DNS named as the cause', /No strategy opened any blocked domain: the router DNS gives wrong addresses/.test(o) && /Domains: a\.example\./.test(o));
check('...what answers from here: DoH cloudflare, DoT dns.google, port 53 replaced', /DoH answers from this router: cloudflare\./.test(o) && /DoT \(port 853\) gets through to: dns\.google\./.test(o) && /replaced even on the way to 8\.8\.8\.8/.test(o));
check('...what to do on plain OpenWrt, the answers and automatic encrypted-DNS setup', /https-dns-proxy/.test(o) && /Choose and configure a working encrypted DNS server/.test(o) && /a\.example: the router gives 10\.0\.0\.1, the encrypted resolvers 104\.16\.1\.1/.test(o) && /How to get honest DNS answers/.test(o));
check('...the spoofed domain is not called an IP block, the other dead one is', /opened by nothing: b\.example/.test(o) && !/opened by nothing: a\.example/.test(o));

o = run(nothing.concat(ways, [ '#dns|tls|a.example|nodns||104.16.1.1|', '#dnsenc|https-dns-proxy|1' ]));
check('GL.iNet: the panel named; an encrypted DNS service that dnsmasq does not use is pointed out, with no generic installer', /GL\.iNet panel: Network → DNS → Encrypted DNS/.test(o) && /An encrypted DNS service runs on the router \(https-dns-proxy\)/.test(o) && !/Install DoH|Install DoT/.test(o));

o = run(nothing.concat(ways, [ '#dnsplain|clean|', '#dnsenc||0' ]));
check('nothing opened, DNS checked and right: "DNS is not the cause"', /No strategy opened any blocked domain of this profile\./.test(o) && /DNS is not the cause/.test(o) && !/the router DNS gives wrong addresses/.test(o));

o = run(nothing.concat([ '#dnsdoh|cloudflare|fail', '#dnsdoh|google|fail', '#dns|tls|a.example|unknown|31.1.1.1||', '#dns|tls|b.example|unknown|41.1.1.1||' ]));
check('nothing opened, no encrypted resolver answered: "could not compare", check DNS first', /could not compare its DNS answers for a\.example, b\.example/.test(o) && /No DoH server answered from this router\./.test(o));

o = run(nothing);
check('nothing opened, a run without a DNS check: "DNS was not checked"', /DNS was not checked in this run/.test(o));

o = run(works.concat(ways, [ '#dns|tls|b.example|stub|95.1.1.1|41.1.1.1|41.1.1.1' ]));
check('a working profile with a spoofed domain: the warning without "no strategy opened"', /The router DNS gives wrong addresses/.test(o) && !/No strategy opened/.test(o));

o = run(works.concat(ways, [ '#dns|tls|f.example|fakeip|198.18.0.5|61.1.1.1|', '#dns|tls|g.example|differs|71.7.7.7|81.8.8.8|81.8.8.8' ]));
check('fake-IP and another CDN node: only small facts, no warning block', /through a proxy: f\.example/.test(o) && /other DNS answer: g\.example/.test(o) && !/gives wrong addresses/.test(o) && !/No strategy opened/.test(o));

o = run(works.concat(ways, spoof, [ '#dnsfix|a.example|104.16.1.1,104.16.1.2' ]));
check('measured at the DoH addresses: the numbers are real, the devices still need DoH on the router', /measured at the addresses the encrypted resolvers give, so their numbers are real/.test(o) && /until then these domains do not open on the devices/.test(o) && !/their numbers here are not real/.test(o) && /measured at 104\.16\.1\.1, 104\.16\.1\.2/.test(o));
o = run(works.concat(ways, spoof, [ '#dnsfix|a.example|104.16.1.1', '#open|tls|a.example' ]));
check('...open without bypass at the right address: "only DNS keeps them closed"', /a\.example open without any strategy at the right address: only DNS keeps them closed/.test(o));
o = run(nothing.concat(ways, spoof, [ '#dnsfix|a.example|104.16.1.1', '#dead|tls|a.example' ]));
check('nothing opened even at the right addresses: an IP block, not DNS alone', /No strategy opened any blocked domain, not even at the right addresses/.test(o) && /most likely the sites are blocked by address/.test(o) && /opened by nothing: [ab]\.example, [ab]\.example/.test(o));
o = run(nothing.concat(ways, spoof, [ '#dns|tls|b.example|spoof|10.0.0.2|104.16.2.2|10.0.0.2', '#dnsfix|a.example|104.16.1.1' ]));
check('one measured at DoH, one not (no DoH address): both named, the second one "not real"', /Domains: b\.example\. The provider replaces DNS answers: every probe/.test(o) && /Domains: a\.example\. The provider replaces DNS answers\. They were measured/.test(o) && /No strategy opened any blocked domain: the router DNS gives wrong addresses/.test(o));

o = run(works);
check('a working profile, no DNS notes: nothing about DNS', !/DNS/.test(o.replace(/BLOCKCHECK PAGE.*/s, '')));

console.log(fails ? 'FAIL ' + fails : 'PASS');
process.exit(fails ? 1 : 0);
