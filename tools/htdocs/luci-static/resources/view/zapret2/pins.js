'use strict';
'require fs';
'require ui';
'require baseclass';
'require view.zapret2.tools as tools';

return baseclass.extend({
    parse: function(txt)
    {
        let r = { on: true, dm: '', busy: false, doms: [ ] };
        (txt || '').split('\n').forEach(l => {
            let f = l.split('|');
            if (f[0] == 'pin') r.on = f[1] != 'off';
            else if (f[0] == 'dnsmasq') r.dm = f[1];
            else if (f[0] == 'dom') r.doms.push({ d: f[1], src: f[2], ip: (f[4] && f[4] != '-') ? f[4] : '', dns: f[6] || '', why: f.slice(7).join('|') });
            else if (f[0] == 'new' && !r.doms.some(x => x.d == f[1])) r.doms.push({ d: f[1], src: f[2], ip: '', dns: '', why: '' });
            else if (f[0] == 'busy') r.busy = true;
        });
        return r;
    },

    block: function(ctx)
    {
        const self = this;
        const st = { box: E('div', { }), txt: '', running: false };
        st.log = E('textarea', { 'class': 'cbi-input-textarea', 'readonly': 'readonly', 'rows': 6, 'wrap': 'off',
            'style': 'width: 100%; font-family: monospace; font-size: .85em; display: none' });
        st.load = () => L.resolveDefault(fs.exec(tools.diagPath, [ 'pin', 'status' ]), null).then(r => st.show((r && r.stdout) || ''));
        st.cmd = async (verb, name) => {
            let args = [ 'pin', verb ].concat(name ? [ name ] : [ ]);
            if (verb == 'add' || verb == 'check') {
                st.running = true; st.log.value = ''; st.log.style.display = ''; st.show(st.txt);
                return tools.execAndRead({ cmd: [ tools.diagPath ].concat(args), log: tools.diagLogFN, logArea: st.log, ctx: ctx,
                    callback: (rc, txt) => { st.running = false; if (rc != 0) st.log.value += (txt && txt.startsWith('ERROR') ? txt : 'ERROR: code ' + rc) + '\n'; return st.load(); } });
            }
            let res = await L.resolveDefault(fs.exec(tools.diagPath, args), null);
            if (!res || res.code != 0)
                ui.addNotification(null, E('p', { }, ((res && (res.stdout || res.stderr)) || _('The router did not answer.')).trim()));
            return st.load();
        };
        st.show = (txt) => {
            st.txt = txt;
            let p = self.parse(txt), on = p.on, dm = p.dm;
            let doms = p.doms;
            while (st.box.firstChild) st.box.removeChild(st.box.firstChild);
            let pinned = doms.filter(x => x.ip);
            let line = !on ? _('Off.')
                : pinned.length ? _('On. Pinned: %s.').format(pinned.map(x => x.d + ' → ' + x.ip).join(', '))
                : doms.length ? _('On. Nothing pinned: the names below answer at the addresses DNS gives, or no working address was found.')
                : _('On. No name found blocked by address yet: the checks add them.');
            let warn = on && (dm == 'notaken' || dm == 'nodir');
            if (on && dm == 'notaken') line += ' ' + _('dnsmasq does not answer the pinned addresses yet - the router restarts it once an hour at most.');
            if (on && dm == 'nodir') line += ' ' + _('No configuration directory of dnsmasq found: nothing can be pinned here.');
            if (p.busy) line += ' ' + _('A round runs now.');
            let tip = _('When the provider blocks the address DNS gives for a name, the router finds another address of the same service that answers (checked through zapret2 with the real name and its certificate), and its DNS gives that one for this name. The names come from the checks (sites, the check before a strategy selection) and from you; the names of YouTube are on the YouTube tab. Every name is checked again every 30 minutes: a pin that stops working is replaced or dropped. A device with a DNS of its own (Private DNS, DoH in the browser) does not see the pins.');
            st.box.appendChild(E('div', { 'class': 'cbi-value' }, [
                E('label', { 'class': 'cbi-value-title' }, [ _('Pin working addresses'), ' ', tools.tip(tip) ]),
                E('div', { 'class': 'cbi-value-field', 'style': 'display: flex; flex-wrap: wrap; gap: .5em 1em; align-items: center;' }, [
                    tools.seg(ctx, on ? 'on' : 'off', (m) => st.cmd(m)), E('span', { 'style': warn ? 'color:#c00; font-weight: bold' : '' }, line) ]),
            ]));
            let src = { site: _('Sites check'), pre: _('the check before a selection'), user: _('by hand') };
            let mk = (label, fn, cls) => { let b = E('button', { 'class': cls || tools.BTN.neutral }, label); b.onclick = ui.createHandlerFn(ctx, fn); b.disabled = st.running; return b; };
            let rows = doms.map(x => E('tr', { 'class': 'tr' }, [
                E('td', { 'class': 'td' }, E('b', { }, x.d)),
                E('td', { 'class': 'td' }, src[x.src] || x.src),
                E('td', { 'class': 'td', 'title': x.why }, x.ip ? _('pinned: %s (DNS gives %s)').format(x.ip, x.dns || '-') : (x.why || _('waits for the next minute'))),
                E('td', { 'class': 'td' }, mk(_('Remove'), () => st.cmd('del', x.d))),
            ]));
            st.input = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': 'www.instagram.com' });
            let add = mk(_('Add'), () => { let v = (st.input.value || '').trim(); return v ? st.cmd('add', v) : null; }, tools.BTN.action);
            let chk = mk(_('Check now'), () => st.cmd('check'), tools.BTN.action);
            let head = E('tr', { 'class': 'tr table-titles' }, [ E('th', { 'class': 'th' }, _('Name')), E('th', { 'class': 'th' }, _('Found by')), E('th', { 'class': 'th' }, _('State')), E('th', { 'class': 'th' }, '') ]);
            st.box.appendChild(ctx.fold('pindoms', false, _('Names (%d)').format(doms.length), [
                rows.length ? E('table', { 'class': 'table' }, [ head ].concat(rows)) : E('p', { 'style': 'color:#888' }, _('No name yet.')),
                tools.btnRow(st.input, add, chk), st.log ]));
        };
        return st;
    },
});
