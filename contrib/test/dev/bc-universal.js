const fs = require('fs');
const src = fs.readFileSync(process.argv[2] || require("path").join(__dirname, "../../../tools/htdocs/luci-static/resources/view/zapret2/blockcheck.js"), "utf8");
const f = new Function('baseclass', 'tools', 'fs', 'ui', '_', 'E', 'atui', src);
const v = f({ extend: o => o }, { BTN: { positive: 'p', action: 'a', negative: 'n', neutral: 'u' }, POLLER: function() {} }, {}, {}, s => s, () => ({}), { viewDef: () => ({}) }).viewDef();
const log = `### Thu blockcheck: a.com b.org/x c.net d.ru | level=quick ipv=4
* SUMMARY
curl_test_https_tls13 ipv4 a.com : nfqws2 --payload=tls_client_hello --lua-desync=fake:blob=x
curl_test_https_tls13 ipv4 a.com : nfqws2 --lua-desync=multisplit:pos=1
curl_test_https_tls13 ipv4 b.org : nfqws2 --lua-desync=multisplit:pos=1
curl_test_https_tls13 ipv4 b.org : nfqws2 --payload=tls_client_hello --lua-desync=fake:blob=x
curl_test_https_tls13 ipv4 c.net : nfqws2 --lua-desync=multisplit:pos=1
curl_test_https_tls13 ipv4 d.ru : working without bypass
curl_test_http3 ipv4 a.com : nfqws2 --lua-desync=fake:blob=q
curl_test_http3 ipv4 b.org : not working
### blockcheck2 exit code 0`;
console.log(JSON.stringify(v.universal(log), (k, x) => x instanceof Set ? [...x] : x, 1));
