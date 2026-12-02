const fsn = require('fs'), path = require('path');
const dir = path.join(__dirname, '../../../htdocs/luci-static/resources/view/zapret2');
const src = fsn.readFileSync(path.join(dir, 'service.js'), 'utf8');
let execs = 0, polls = 0, pending = null;
const fs = { exec: (cmd, args) => { execs++; return Promise.resolve({ code: 0, stdout: 'DAEMON=' + (100 + execs) + ' 2000 ' + execs + '\n' }); } };
class POLLER { start() { polls++; } stopAndWait() { return Promise.resolve(); } }
const tools = {
    BTN: { neutral: '', action: '', positive: '', negative: '' }, POLLER, statusInfoPath: 'status-info.sh', appName: 'zapret2',
    parseStatusInfo: txt => ({ daemons: txt.trim().split('\n').map(l => l.split('=')[1].split(' ')[0]) }),
    execDefferedAction: () => pending,
    makeStatusString: () => '',
};
const L = { resolveDefault: p => p, bind: (f, o) => f.bind(o) };
const uci = { get: () => null };
const ui = { addNotification: () => {} };
const document = { getElementById: () => ({ }) };
const v = new Function('fs', 'uci', 'ui', 'view', 'tools', 'updater', 'L', '_', 'E', 'document', src)(
    fs, uci, ui, { extend: o => o }, tools, {}, L, s => s, () => ({}), document);
v.disableButtons = () => {};
(async () => {
    const a = await v.getExtInfo(), b = await v.getExtInfo();
    const cached = execs == 1 && a.daemons[0] == b.daemons[0];
    v.serviceActionExCallback();
    const c = await v.getExtInfo();
    const afterButton = execs == 2 && c.daemons[0] != a.daemons[0] && polls == 1;
    await v.getExtInfo();
    let done; pending = new Promise(r => { done = r; });
    v.setAppStatus(null, { status: {} });
    done(); await pending; await new Promise(r => setTimeout(r, 5));
    const d = await v.getExtInfo();
    const afterPending = execs == 3 && d.daemons[0] != c.daemons[0];
    const ok = cached && afterButton && afterPending;
    console.log((ok ? 'OK ' : 'FAIL ') + JSON.stringify({ cached, afterButton, afterPending, execs, polls }));
    process.exit(ok ? 0 : 1);
})();
