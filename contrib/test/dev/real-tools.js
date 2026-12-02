const fs = require('fs'), path = require('path');
const src = fs.readFileSync(process.env.OLD_TOOLS || path.join(__dirname, '../../../htdocs/luci-static/resources/view/zapret2/tools.js'), 'utf8');
module.exports = function(E, doc, fsStub) {
    const document = doc ? Object.assign(doc, Object.assign({ head: { append() {} }, addEventListener() {} }, doc)) : { head: { append() {} }, addEventListener() {} };
    const t = new Function('baseclass', 'fs', 'rpc', 'ui', 'uci', 'env_tools', 'E', '_', 'L', 'document', src)(
        { extend: o => o }, fsStub || {}, { declare: () => () => {} }, { createHandlerFn: (c, f) => f }, {}, { load_env() {} }, E, x => x, {}, document);
    const out = { tip: t.tip.bind(t), fold: t.fold.bind(t), TIP_STYLE: t.TIP_STYLE, LOG_TAIL: t.LOG_TAIL, tailLines: t.tailLines.bind(t) };
    if (t.shown) Object.assign(out, { shown: t.shown.bind(t), onShow: t.onShow.bind(t) });
    if (t.seg) out.seg = t.seg.bind(t);
    if (doc) Object.assign(out, { POLLER: function(o) { const p = Object.create(t.POLLER); p.__init__(o); return p; },
                                  execAndRead: t.execAndRead.bind(t), promiseAllDict: t.promiseAllDict.bind(t), getLineCount: t.getLineCount.bind(t) });
    return out;
};
