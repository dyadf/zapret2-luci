'use strict';
'require ui';
'require view';
'require view.zapret2.tools as tools';
'require view.zapret2.atui as atui';
'require view.zapret2.blockcheck as bc';
'require view.zapret2.youtube as yt';
'require view.zapret2.diagnost as diag';
'require view.zapret2.lite as lite';
'require view.zapret2.telegram as tg';

const PAGES = {
    lite:     [ _('Lite mode'),   () => lite.viewDef() ],
    youtube:  [ _('YouTube'),     () => yt.viewDef() ],
    telegram: [ _('Telegram'),    () => tg.viewDef() ],
    diagnost: [ _('Diagnostics'), () => diag.viewDef() ],
};

const TABS = [
    [ 'selection',  _('Selection'),         () => atui.viewDef('selection') ],
    [ 'catalog',    _('Strategy catalogs'), () => atui.viewDef('catalog') ],
    [ 'autotune',   _('Autotune'),          () => atui.viewDef('autotune') ],
    [ 'blockcheck', _('Blockcheck'),        () => bc.viewDef() ],
];

return view.extend({
    load: function()
    {
        let dp = (typeof(L) == 'object' && L.env && Array.isArray(L.env.dispatchpath)) ? L.env.dispatchpath : [ ];
        let pg = PAGES[dp.length ? dp[dp.length - 1] : (location.pathname.match(/\/zapret2\/([a-z]+)\/?$/) || [])[1]];
        if (pg) { this.page = pg[1](); return Promise.resolve(this.page.load()); }
        this.tabs = TABS.map(t => ({ id: t[0], title: t[1], def: t[2]() }));
        return Promise.resolve(true);
    },

    open: function(t)
    {
        if (t.started) return;
        t.started = true;
        return Promise.resolve(t.def.load()).catch(() => null).then(data => {
            let node = data ? t.def.render(data) : null;
            if (!node) node = E('em', {}, _('Unable to read the contents'));
            let h = node.querySelector ? node.querySelector('h2') : null;
            if (h) {
                let tip = h.querySelector('span[title]');
                if (tip) {
                    h.parentNode.insertBefore(E('p', {}, [ tip, ' ',
                        E('span', { 'title': tip.getAttribute('title'), 'style': 'cursor: help; border-bottom: 1px dotted;' }, _('What this tab does')) ]), h);
                }
                h.remove();
            }
            t.pane.replaceChildren(node);
        });
    },

    render: function(data)
    {
        tools.execDefferedAction();
        if (this.page) return data ? this.page.render(data) : E('em', {}, _('Unable to read the contents'));
        let panes = this.tabs.map(t => {
            t.pane = E('div', { 'data-tab': t.id, 'data-tab-title': t.title },
                       E('p', { 'class': 'spinning' }, _('Loading...')));
            t.pane.addEventListener('cbi-tab-active', () => this.open(t));
            return t.pane;
        });
        let group = E('div', {}, panes);
        let page = E('div', {}, [
            E('h2', { 'class': 'fade-in' }, tools.AppName + ' - ' + _('Strategy tools')),
            group,
        ]);
        ui.tabs.initTabGroup(group.childNodes);
        this.open(this.tabs.find(t => t.pane.getAttribute('data-tab-active') == 'true') || this.tabs[0]);
        return page;
    },

    handleSave     : null,
    handleSaveApply: null,
    handleReset    : null,
});
