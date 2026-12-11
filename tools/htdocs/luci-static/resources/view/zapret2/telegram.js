'use strict';
'require baseclass';
'require fs';
'require ui';
'require view.zapret2.tools as tools';

const TG = '/usr/libexec/zapret2-luci/tg.sh';
const NL = String.fromCharCode(10);

return baseclass.extend({
    viewDef: function()
    {
        return {
            load: function()
            {
                return tools.baseLoad(this, (data) => {
                    return L.resolveDefault(fs.exec(TG, [ 'status' ]), null).then(res => {
                        data.tg = (res && res.stdout) || '';
                        return data;
                    });
                });
            },

            clear: function(el) { while (el.firstChild) el.removeChild(el.firstChild); },

            wkRow: function(v)
            {
                let inp = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': 'https://name.account.workers.dev', 'style': 'max-width: 32em; width: 100%;', 'input': () => { this.wkDirty = true; } });
                inp.value = v || '';
                let row = E('div', { 'style': 'display: flex; gap: .5em; align-items: center; margin: .25em 0;' }, [ inp ]);
                let del = E('button', { 'class': tools.BTN.neutral, 'title': _('Remove this address') }, String.fromCharCode(8722));
                del.onclick = ui.createHandlerFn(this, () => {
                    this.wkDirty = true;
                    this.wkRows = this.wkRows.filter(r => r.row !== row);
                    this.wkBox.removeChild(row);
                    if (!this.wkRows.length) this.wkRow('');
                });
                row.appendChild(del);
                this.wkRows.push({ row: row, inp: inp });
                this.wkBox.appendChild(row);
            },

            stRow: function(v)
            {
                let inp = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': 'instagram.com', 'style': 'max-width: 24em; width: 100%;', 'input': () => { this.stDirty = true; } });
                inp.value = v || '';
                let row = E('div', { 'style': 'display: flex; gap: .5em; align-items: center; margin: .25em 0;' }, [ inp ]);
                let del = E('button', { 'class': tools.BTN.neutral, 'title': _('Remove this site') }, String.fromCharCode(8722));
                del.onclick = ui.createHandlerFn(this, () => {
                    this.stDirty = true;
                    this.stRows = this.stRows.filter(r => r.row !== row);
                    this.stBox.removeChild(row);
                    if (!this.stRows.length) this.stRow('');
                });
                row.appendChild(del);
                this.stRows.push({ row: row, inp: inp });
                this.stBox.appendChild(row);
            },

            size: function(n)
            {
                n = +n || 0;
                if (n >= 1048576) return _('%s MB').format((n / 1048576).toFixed(1));
                if (n >= 1024) return _('%s KB').format((n / 1024).toFixed(0));
                return _('%d B').format(n);
            },

            showWorkerStatuses: function(workers, endings)
            {
                let expanded = new Set(Array.from(this.wkStatusBox.querySelectorAll('details[open]'), el => el.dataset.worker));
                this.clear(this.wkStatusBox);
                let reasons = {
                    client: _('Closed by the device'),
                    idle: _('Idle timeout'),
                    stall: _('No reply from Worker. Switched to another Worker.'),
                    'error-c': _('Device socket error'),
                    'error-u': _('Worker socket error'),
                    'bad-frame': _('Invalid WebSocket frame'),
                    'server-tcp': _('TCP closed without a WebSocket close frame'),
                    'server-close': _('WebSocket closed'),
                    'server-1000-eof': _('Destination closed the connection'),
                    'server-1011-connect': _('Worker could not connect to the destination'),
                    'server-1011-read': _('Worker could not read from the destination'),
                    'server-1011-write': _('Worker could not write to the destination')
                };
                workers.forEach(f => {
                    let host = f[1], ok = f[2] == 'ok';
                    let status = [host, ' — ', E('span', { 'style': 'color: ' + (ok ? '#2ea256' : '#c60') },
                        ok ? _('Worker responds') : _('Worker does not respond'))];
                    let rows = endings.filter(entry => entry[1] == host).map(entry => {
                        let code = /^(error-u|server)-(\d+)$/.exec(entry[2]);
                        let reason = reasons[entry[2]] || (code
                            ? (code[1] == 'error-u' ? _('Worker socket error (%s)') : _('WebSocket closed (%s)')).format(code[2])
                            : entry[2]);
                        return E('tr', { 'class': 'tr' }, [reason, entry[3]].map(value => E('td', { 'class': 'td' }, value)));
                    });
                    if (!rows.length) {
                        this.wkStatusBox.appendChild(E('div', {}, status));
                        return;
                    }
                    let headers = [_('Connection closed: reason'), _('Count')];
                    let details = E('details', { 'data-worker': host, 'style': 'margin: .25em 0;' }, [
                        E('summary', { 'style': 'cursor: pointer;' }, status),
                        E('table', { 'class': 'table' }, [
                            E('tr', { 'class': 'tr table-titles' }, headers.map(label => E('th', { 'class': 'th' }, label))),
                            ...rows
                        ])
                    ]);
                    details.open = expanded.has(host);
                    this.wkStatusBox.appendChild(details);
                });
            },

            show: function(txt)
            {
                let lines = (txt || '').split(NL).filter(l => l).map(l => l.split('|'));
                let get = k => lines.find(f => f[0] == k) || [ ];
                let on = get('state')[1] == 'on';
                let sock = get('sock')[1] == 'ok';
                let relay = get('relay')[1] == 'running';
                let nft = get('nft')[1] == 'ok';
                let ups = lines.filter(f => f[0] == 'up');
                let st = get('stat');
                this.on = on;

                this.clear(this.segBox);
                this.segBox.appendChild(tools.seg(this, on ? 'on' : 'off', m => this.act([ m ]), sock || on));

                let text, color = '';
                if (!sock) { text = _('Not available: the ucode socket module is not installed (OpenWrt 24.10 or newer is needed).'); color = '#c00'; }
                else if (!on) text = _('Off.');
                else if (relay && nft) { text = _('Works: Telegram of every device goes through Cloudflare (%d domains in use).').format(ups.length); color = '#2ea256'; }
                else if (!ups.length) { text = _('On, but no Cloudflare domain answers now. It is tried again every minute.'); color = '#c60'; }
                else { text = _('On, but the relay is not running. It is started again within a minute.'); color = '#c60'; }
                this.stateLine.textContent = text;
                this.stateLine.style.color = color;

                this.clear(this.statBox);
                if (on && st.length) {
                    let dcs = lines.filter(f => f[0] == 'dc').map(f => _('DC%s: %d').format(f[1], +f[2])).join(', ');
                    this.statBox.appendChild(E('div', { }, _('Connections: %d taken, %d opened, %d failed, %d not Telegram; open now: %d.').format(+st[1], +st[2], +st[3], +st[4], +st[7])));
                    this.statBox.appendChild(E('div', { }, _('Data: %s sent, %s received.').format(this.size(st[5]), this.size(st[6]))));
                    let hs = get('hs'), why = get('why');
                    if (+hs[1] > 0) this.statBox.appendChild(E('div', { }, _('Opening a connection: %d ms on average, %d ms the longest; tried again: %d.').format(+hs[2], +hs[3], +hs[4])));
                    if (why.length && +st[4] > 0) this.statBox.appendChild(E('div', { 'style': 'color:#888' }, _('Not Telegram: no data %d, TLS %d, HTTP %d, another protocol %d, test data center %d, data center unknown %d.').format(+why[1], +why[2], +why[3], +why[4], +why[5], +why[6])));
                    let nl = lines.filter(f => f[0] == 'learned').length, np = lines.filter(f => f[0] == 'pool').length;
                    if (nl || np) this.statBox.appendChild(E('div', { 'style': 'color:#888' }, _('Addresses outside the table: %d learned, %d being learned; wrong data centers tried: %d.').format(nl, np, +(get('tr')[1] || 0))));
                    if (dcs) this.statBox.appendChild(E('div', { 'style': 'color:#888' }, _('By data center: %s').format(dcs)));
                    if (nft) this.statBox.appendChild(E('div', { 'style': 'color:#888' }, _('Connections of devices caught by the firewall rule: %d').format(+get('nft')[2] || 0)));
                }

                this.clear(this.chkBox);
                let chk = lines.filter(f => f[0] == 'chk');
                if (chk.length) {
                    this.chkBox.appendChild(E('table', { 'class': 'table' }, [
                        E('tr', { 'class': 'tr table-titles' }, [ E('th', { 'class': 'th' }, _('Domain')), E('th', { 'class': 'th' }, _('Answer')) ])
                    ].concat(chk.map(f => E('tr', { 'class': 'tr' }, [
                        E('td', { 'class': 'td' }, f[1]),
                        E('td', { 'class': 'td', 'style': 'color: ' + (f[2] == 'ok' ? '#2ea256' : '#c00') },
                            f[2] == 'ok' ? _('Telegram answers (%s)').format(f[3]) : _('no answer (code %s)').format(f[3] || '000')),
                    ])))));
                }

                let wks = lines.filter(f => f[0] == 'worker' && f[1]), wok = wks.filter(f => f[2] == 'ok').length, raw = get('raw');
                if (!this.wkDirty) {
                    this.clear(this.wkBox);
                    this.wkRows = [ ];
                    (wks.length ? wks.map(f => f[1]) : [ '' ]).forEach(h => this.wkRow(h));
                }
                this.wkLine.textContent = !wks.length ? '' : !on ? _('Saved. It is used when the switch above is on.')
                    : wok ? _('Connected (%d of %d): Telegram goes through it. Connections of the apps: %d, of browsers to the sites of Telegram: %d.').format(wok, wks.length, +(raw[2] || 0), +(raw[1] || 0))
                    : _('The Worker does not answer now: the public domains are used. It is asked again every minute.');
                this.wkLine.style.color = !wks.length || !on ? '' : wok == wks.length ? '#2ea256' : '#c60';
                this.showWorkerStatuses(on ? wks : [], lines.filter(f => f[0] == 'wkcl'));
                let sl = lines.filter(f => f[0] == 'site').map(f => f[1]), al = lines.filter(f => f[0] == 'autosite').map(f => f[1]), ss = get('sites');
                this.autoLine.textContent = al.length ? _('Added by themselves (blocked by address, no working address found; taken out again when they open directly): %s').format(al.join(', ')) : '';
                if (!this.stDirty) {
                    this.clear(this.stBox);
                    this.stRows = [ ];
                    (sl.length ? sl : [ '' ]).forEach(h => this.stRow(h));
                }
                this.stLine.textContent = ss[1] == 'nonftset' ? _('Not available: dnsmasq on this router cannot fill a firewall set (the package dnsmasq-full is needed).')
                    : !sl.length && !al.length ? '' : !wok ? _('Needs a Worker of your own that answers (the section above).')
                    : !on ? _('Saved. It works when the switch above is on.')
                    : ss[1] == 'on' ? _('On: addresses of these sites seen: %d, connections sent through the Worker: %d.').format(+ss[2] || 0, +ss[3] || 0) : _('Waiting for the Worker.');
                this.stLine.style.color = ss[1] == 'nonftset' ? '#c00' : '';
                let own = get('own')[1] || '';
                if (document.activeElement !== this.domInput) this.domInput.value = own;
                let lst = get('list');
                this.listLine.textContent = own ? _('Only these domains are used.')
                    : +lst[1] > 0 ? _('The public list is in use: %d domains, read %s.').format(+lst[1], lst[2] ? new Date(+lst[2] * 1000).toLocaleString() : '-')
                    : _('The public list is not read yet.');
            },

            refresh: function()
            {
                return L.resolveDefault(fs.exec(TG, [ 'status' ]), null).then(res => this.show((res && res.stdout) || ''));
            },

            act: function(args)
            {
                this.stateLine.textContent = _('Working...');
                this.stateLine.style.color = '';
                return L.resolveDefault(fs.exec(TG, args), null).then(res => {
                    let out = ((res && res.stdout) || '').trim();
                    if (/does not answer to the key/.test(out)) ui.addNotification(null, E('p', { }, _('The Worker at this address does not answer to the key of this router. Open the Worker in Cloudflare, press Edit code, replace all of its code with the one from the button "Copy the code of the Worker", press Deploy, then save the address again.')));
                    else if (/^ERROR/.test(out)) ui.addNotification(null, E('p', { }, out));
                    return this.refresh();
                });
            },

            render: function(data)
            {
                if (!data) return;
                let mk = (label, cls, fn) => { let b = E('button', { 'class': cls }, label); b.onclick = ui.createHandlerFn(this, fn); return b; };
                this.segBox = E('span', { });
                this.stateLine = E('span', { 'style': 'font-weight: bold;' }, '');
                this.statBox = E('div', { 'style': 'margin-top: .6em;' });
                this.chkBox = E('div', { 'style': 'margin-top: .6em;' });
                this.listLine = E('span', { 'style': 'color:#888' }, '');
                this.domInput = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': 'example.com', 'style': 'max-width: 24em;' });
                this.btn_check = mk(_('Check the domains'), tools.BTN.action, () => this.act([ 'check' ]));
                this.btn_refresh = mk(_('Refresh'), tools.BTN.neutral, () => this.refresh());
                this.btn_dom = mk(_('Save'), tools.BTN.action, () => {
                    let v = (this.domInput.value || '').trim().toLowerCase().replace(/[ ;]+/g, ',');
                    return this.act([ 'domain', v || '-' ]);
                });
                this.wkBox = E('div', { });
                this.wkStatusBox = E('div', { 'style': 'margin-top: .5em;' });
                this.stBox = E('div', { });
                this.stRows = [ ];
                this.stDirty = false;
                this.stLine = E('span', { 'style': 'font-weight: bold;' }, '');
                this.autoLine = E('div', { 'style': 'color:#888; margin-top: .4em;' }, '');
                this.btn_stadd = mk('+', tools.BTN.neutral, () => { this.stDirty = true; this.stRow(''); });
                this.btn_stadd.title = _('Add one more site');
                this.btn_st = mk(_('Save'), tools.BTN.action, () => {
                    let v = this.stRows.map(r => (r.inp.value || '').trim()).filter(x => x);
                    this.stDirty = false;
                    return this.act([ 'sites', v.join(',') || '-' ]);
                });
                this.wkRows = [ ];
                this.wkDirty = false;
                this.wkLine = E('span', { 'style': 'font-weight: bold;' }, '');
                this.codeArea = E('textarea', { 'readonly': true, 'rows': 12, 'wrap': 'off', 'style': 'width:100% !important; font-family: monospace; display: none; margin-top: .5em;' });
                this.copyLine = E('span', { 'style': 'font-weight: bold;' }, '');
                this.btn_code = mk(_('Copy the code of the Worker'), tools.BTN.action, () => L.resolveDefault(fs.exec(TG, [ 'workercode' ]), null).then(res => {
                    let code = (res && res.stdout) || '', ok = false;
                    this.codeArea.value = code;
                    this.codeArea.style.display = '';
                    if (this.codeArea.select) { this.codeArea.focus(); this.codeArea.select(); }
                    let done = good => {
                        this.copyLine.textContent = good ? _('Copied. Paste it into the editor of the Worker.') : _('Not copied by the browser: the code is selected below, press Ctrl+C.');
                        this.copyLine.style.color = good ? '#2ea256' : '#c60';
                    };
                    try { ok = code && typeof(document) == 'object' && document.execCommand && document.execCommand('copy'); } catch (e) { ok = false; }
                    if (ok) return done(true);
                    if (code && typeof(navigator) == 'object' && navigator.clipboard && navigator.clipboard.writeText)
                        return navigator.clipboard.writeText(code).then(() => done(true), () => done(false));
                    done(false);
                }));
                this.btn_wkadd = mk('+', tools.BTN.neutral, () => { this.wkDirty = true; this.wkRow(''); });
                this.btn_wkadd.title = _('Add one more Worker');
                this.btn_wk = mk(_('Save'), tools.BTN.action, () => {
                    let v = this.wkRows.map(r => (r.inp.value || '').trim()).filter(x => x);
                    this.wkDirty = false;
                    return this.act([ 'worker', v.join(',') || '-' ]);
                });
                this.show(data.tg);
                return E([
                    E('h2', { 'class': 'fade-in' }, tools.AppName + ' - ' + _('Telegram')),
                    E('div', { 'class': 'cbi-section fade-in' }, [
                        E('p', { 'class': 'cbi-section-descr' }, [ _('For a provider that blocks the addresses of Telegram: the router takes the connections of the Telegram apps and carries them to Telegram through Cloudflare. Nothing is set up on the devices.'), ' ',
                            tools.tip(_('A strategy cannot open an address that is blocked: the connection never starts. Telegram has an entry for web clients (WebSocket), and a domain behind Cloudflare can point at it. The router catches the TCP connections of the devices to the networks of Telegram, checks that it is the Telegram protocol, and passes the same bytes inside a WebSocket to such a domain. The messages stay encrypted by Telegram: neither the router nor Cloudflare can read them. Not covered: calls (they use UDP), the web version and links of t.me in a browser.')) ]),
                        tools.btnRow(this.segBox, this.stateLine),
                        this.statBox,
                        E('div', { 'style': 'margin-top: .8em;' }, [ tools.btnRow(this.btn_check, this.btn_refresh) ]),
                        this.chkBox,
                    ]),
                    E('div', { 'class': 'cbi-section fade-in' }, [
                        E('h3', { }, [ _('Domains'), ' ',
                            tools.tip(_('By default the public list of the tg-ws-proxy project is read from GitHub once a day and the first domains that answer are used. They are shared by many people and may stop answering. A domain of your own is steadier: add it to Cloudflare (proxied), set SSL/TLS to Flexible and make the records kws1 149.154.175.50, kws2 149.154.167.51, kws3 149.154.175.100, kws4 149.154.167.91, kws5 149.154.171.5, kws203 91.105.192.100. Several domains are written with commas. An empty field returns to the public list.')) ]),
                        tools.btnRow(E('span', { }, _('My domain:')), this.domInput, this.btn_dom, this.listLine),
                    ]),
                    E('div', { 'class': 'cbi-section fade-in' }, [
                        E('h3', { }, [ _('My Worker'), ' ',
                            tools.tip(_('A Cloudflare Worker is a small free program in your own Cloudflare account that opens a connection to Telegram for the router. With its address in the field below Telegram of every device goes through it and not through the public domains, which are shared by many people; t.me, telegram.org and the web version open in a browser as well. With the field empty, or when the Worker does not answer, the public domains are used. The code lets through only the networks and the sites of Telegram and only requests that carry the key of this router, so nobody else can use it. The address of the Worker is kept on the router only.')) ]),
                        E('ol', { 'style': 'margin: .4em 0 .6em 1.4em;' }, [
                            E('li', { }, _('Open dash.cloudflare.com and create a free account (or sign in).')),
                            E('li', { }, _('Choose Compute - Workers & Pages, then Create application - Start with Hello World! - Deploy.')),
                            E('li', { }, _('Press the button "Copy the code of the Worker" below, then in Cloudflare press Edit code, delete everything on the left and paste.')),
                            E('li', { }, _('Press Deploy and copy the address of the Worker (name.account.workers.dev).')),
                            E('li', { }, _('Paste the address into the field below and press Save. One more Worker (for example in another account, with the same code) is added with the + button, each in a line of its own: they are used in turn, and one that stops answering is left out.')),
                        ]),
                        tools.btnRow(this.btn_code, this.copyLine),
                        this.codeArea,
                        E('div', { 'style': 'margin-top: .8em;' }, [ E('div', { }, _('Addresses of my Workers:')), this.wkBox, tools.btnRow(this.btn_wkadd, this.btn_wk, this.wkLine), this.wkStatusBox ]),
                    ]),
                    E('div', { 'class': 'cbi-section fade-in' }, [
                        E('h3', { }, [ _('Other sites through my Worker'), ' ',
                            tools.tip(_('For a site blocked by its address, which no strategy can open. The router learns the addresses of these names from the answers of its DNS and sends the HTTPS connections of the devices to them through your Worker; the Worker connects to the site by its name from abroad. HTTP/3 (QUIC) to these addresses is refused, so that a browser uses HTTPS over TCP. Not covered: devices with a DNS of their own (secure DNS in a browser), sites that are themselves behind Cloudflare. The free plan of Cloudflare allows 100,000 connections through Workers a day. After an update of the plugin copy the code of the Worker again.')) ]),
                        E('p', { 'class': 'cbi-section-descr' }, _('One name per row; its subdomains are included (instagram.com covers www.instagram.com). A site the check of blocked addresses (Diagnostics) finds blocked by its address, with no working address to put in its place, is added by itself.')),
                        this.stBox,
                        tools.btnRow(this.btn_stadd, this.btn_st, this.stLine),
                        this.autoLine,
                    ]),
                ]);
            },

            handleSave     : null,
            handleSaveApply: null,
            handleReset    : null,
        };
    },
});
