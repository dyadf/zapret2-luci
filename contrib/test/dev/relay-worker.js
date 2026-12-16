const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const worker = fs.readFileSync(path.join(__dirname, '../../../tools/root/usr/share/zapret2-luci/tg-worker.js'), 'utf8')
    .replace(/^import .*$/m, '').replace('export default', 'return')
    .replace('__KEY__', 'test-local').replace('__DOMAINS__', 't.me,telegram.org');
const fetch = new Function(worker)().fetch;
async function check() {
    const headers = { Authorization: 'Bearer test-local' };
    const base = 'https://relay.test/relay';
    for (const url of ['http://relay.test/relay', 'https://relay.test/test-local']) {
        assert.equal((await fetch(new Request(url, {headers}))).status, 404);
    }
    assert.equal((await fetch(new Request(base))).status, 404);
    const ok = await fetch(new Request(base, {headers}));
    assert.equal(await ok.text(), 'ok');
    assert.equal(ok.headers.get('Cache-Control'), 'no-store');
    headers.Upgrade = 'websocket';
    const sent = [];
    class Pair {
        constructor() {
            this.client = {};
            this.server = { accept() {}, send(b) { sent.push(b.byteLength); }, close(code) { sent.push(code); } };
        }
    }
    const probe = new Function('WebSocketPair', 'Response', worker)(Pair, class {
        constructor(body, init) { Object.assign(this, init); }
    });
    assert.equal((await probe.fetch(new Request(base + '?probe=1', {headers}))).status, 101);
    assert.deepEqual(sent, [32768, 1000]);
    for (const query of ['h=eviltelegram.org&p=443', 'h=t.me&p=80', 'h=127.0.0.1&p=443',
                         'h=149.154.167.51&p=22', 'h=149.154.167.999&p=443']) {
        assert.equal((await fetch(new Request(base + '?' + query, { headers }))).status, 403);
    }
    console.log('Worker policy passed');
}
check().catch(e => { console.error(e); process.exitCode = 1; });
