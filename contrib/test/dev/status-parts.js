const s = require('fs').readFileSync(require('path').join(__dirname, '../../../htdocs/luci-static/resources/view/zapret2/tools.js'), 'utf8');
String.prototype.format = function(...a) { let i = 0; return this.replace(/%[sd]/g, () => a[i++]); };
const t = new Function('baseclass', 'fs', 'rpc', 'ui', 'uci', 'env_tools', 'E', '_', 'L', 'document', s)(
    { extend: o => o }, {}, { declare: () => () => {} }, {}, {}, { load_env() {} }, () => ({}), x => x, {}, { head: { append() {} } });
t.appName = 'zapret2';
const fail = (m) => { console.log('FAIL: ' + m); process.exit(1); };
const svc = { autorun: true, dmn: { inited: true, working: 2, total: 2 } };
const ext = { LATEST: 'v1.0.7', LATEST_CMP: 'E', NFQWS2_VERSION: 'github version v1.0.7', AUTOHOST: '3',
              daemons: [ { pid: '10', rss: '5120', up: '60' } ], BACKUP: '1.0.6' };
const pkg = { 'zapret2': '0.9', 'luci-app-zapret2': '1.0-r82' };
const rows = (h) => (h.match(/<tr /g) || [ ]).length;
const main = t.makeStatusString(svc, 'aarch64', pkg, '0', '1.0.7', ext, 'main');
const more = t.makeStatusString(svc, 'aarch64', pkg, '0', '1.0.7', ext, 'more');
const all = t.makeStatusString(svc, 'aarch64', pkg, '0', '1.0.7', ext);
for (const k of [ 'Service daemons status', 'Service autorun status', 'zapret2 version', 'Latest upstream release', 'Auto host list entries' ])
    if (!main.includes(k)) fail('main lacks ' + k);
for (const k of [ 'CPU architecture', 'nfqws2 binary', 'nfqws2 processes', 'Saved for rollback', 'LuCI application' ])
    if (!more.includes(k) || main.includes(k)) fail('more/main wrong for ' + k);
if (rows(main) + rows(more) !== rows(all)) fail('rows lost: ' + rows(main) + ' + ' + rows(more) + ' != ' + rows(all));
if (main.indexOf('Service daemons status') > main.indexOf('zapret2 version')) fail('the service state is not first');
console.log('ok');
