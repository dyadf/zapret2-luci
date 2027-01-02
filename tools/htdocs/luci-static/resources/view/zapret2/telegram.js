'use strict';
'require baseclass';
'require fs';
'require ui';
'require view.zapret2.tools as tools';

const TG = '/usr/libexec/zapret2-luci/tg.sh';
const NL = String.fromCharCode(10);
const normalizeHost = value => (value || '').trim().toLowerCase().replace(/^https?:\/\//, '').split(/[/?#]/, 1)[0];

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
                let inp = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'aria-label': _('Server address'), 'placeholder': 'relay.example.org', 'style': 'max-width: 32em; width: 100%;', 'input': ev => {
                    const normalized = normalizeHost(ev.target.value);
                    if (normalized != ev.target.value) ev.target.value = normalized;
                    this.wkDirty = true;
                } });
                inp.value = v || '';
                let row = E('div', { 'style': 'display: flex; gap: .5em; align-items: center; margin: .25em 0;' }, [ inp ]);
                let del = E('button', { 'class': tools.BTN.neutral, 'aria-label': _('Remove this address'), 'title': _('Remove this address') }, String.fromCharCode(8722));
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
                let inp = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'aria-label': _('Domain'), 'placeholder': 'example.org', 'style': 'max-width: min(100%, 24em); width: 100%;', 'input': () => { this.stDirty = true; } });
                inp.value = v || '';
                let row = E('div', { 'style': 'display: flex; gap: .5em; align-items: center; margin: .25em 0;' }, [ inp ]);
                let del = E('button', { 'class': tools.BTN.neutral, 'aria-label': _('Remove this address'), 'title': _('Remove this site') }, String.fromCharCode(8722));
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

            errorLabels: function()
            {
                return {
                    client: _('Closed by the device'),
                    idle: _('Idle timeout'),
                    stall: _('Worker did not answer two Pings. Temporarily paused.'),
                    'no-payload': _('Tunnel is open but Telegram did not send any data.'),
                    'error-c': _('Device socket error'),
                    'error-u': _('Worker socket error'),
                    'setup': _('Connection setup failed'),
                    'unavailable': _('No upstream connection available'),
                    'handshake': _('Connection or WebSocket handshake failed'),
                    'connect-timeout': _('TCP connection timed out'),
                    'upgrade-timeout': _('WebSocket handshake timed out'),
                    'ws-close': _('Unexpected WebSocket closure'),
                    'bad-frame': _('Invalid WebSocket frame'),
                    'server-tcp': _('TCP closed without a WebSocket close frame'),
                    'server-close': _('WebSocket closed'),
                    'server-1000-eof': _('Destination closed the connection'),
                    'server-1011-connect': _('Worker could not connect to the destination'),
                    'server-1011-read': _('Worker could not read from the destination'),
                    'server-1011-write': _('Worker could not write to the destination')
                };
            },

            errorLog: function()
            {
                const list = E('div', {style:'max-height:24em;overflow:auto;overflow-wrap:anywhere'});
                const filter = E('select', {'class':'cbi-input-select', 'aria-label':_('Filter by device')});
                const labels = this.errorLabels();
                const totals = E('p');
                let events = [], clock = 0, clipped = false, counts = null;
                const draw = () => {
                    list.replaceChildren();
                    const retained = events.filter(r => !filter.value || filter.value == r[2]);
                    const count = seconds => !filter.value && counts ? +counts[seconds == 3600 ? 1 : 2] :
                        retained.filter(r => +r[1] <= clock && clock - +r[1] < seconds).length;
                    totals.textContent = _('Recorded events in the last hour: %d. Last 24 hours: %d.').format(count(3600), count(86400)) +
                        (clipped ? ' ' + _('Older events may have been overwritten.') : '');
                    for (const [,at,ip,port,kind,code,host,duration,bytes,gap,queued,backup] of events) {
                        if (filter.value && filter.value != ip) continue;
                        const info = [new Date(+at * 1000).toLocaleString(), ip + ':' + port];
                        if (+code) info.push((kind == 'ws-close' ? 'WebSocket ' : 'errno ') + code);
                        if (host != '-') info.push(host);
                        let title = labels[kind] || kind;
                        if (kind === 'error-c') {
                            if (+queued > 0) info.push(_('Device disconnected with data still queued'));
                            else if ((+code === 104 || +code === 32) && +bytes > 0 && +gap >= 0 && +gap < 1500)
                                title = _('Possible cancellation after receiving data');
                            else if (+gap >= 15000 && +bytes >= 65536)
                                info.push(_('Device disconnected after a long download pause. Cause unknown.'));
                            else info.push(_('Device disconnected. Cause unknown.'));
                        }
                        if (+backup) info.push(_('Backup server'));
                        list.appendChild(E('div', {style:'padding:.5em 0;border-bottom:1px solid #8884'}, [
                            E('strong', {}, title),
                            E('div', {}, info.join(' · ')),
                            E('div', {}, _('Elapsed %d ms · Received %s · Queued for device %s').format(+duration,this.size(+bytes),this.size(+queued))),
                            E('div', {}, +gap < 0 ? _('No data received') : _('Last data arrived %d ms before the error').format(+gap))
                        ]));
                    }
                    if (!events.length) list.textContent = _('No recent errors.');
                };
                filter.addEventListener('change', draw);
                const fold = tools.fold(_('Telegram error log'), [
                    E('p', {}, _('Up to 256 recent events across devices. The log stays in RAM until the router restarts.')),
                    filter, totals, list
                ], false);
                let request = 0;
                this.refreshErrors = async () => {
                    if (!fold.open) return;
                    const id = ++request;
                    const res = await L.resolveDefault(fs.exec(TG, ['errors']), null);
                    if (id != request || !fold.open) return;
                    if (!res || res.code) {
                        totals.textContent = '';
                        list.textContent = _('Failed to read the error log.');
                        filter.disabled = true;
                        return;
                    }
                    const rows = (res.stdout || '').split(NL).filter(Boolean);
                    const stamp = rows.find(l => l.startsWith('tgclock|'));
                    clock = stamp ? +stamp.split('|')[1] : Math.floor(Date.now() / 1000);
                    const aggregate = rows.find(l => /^tgcounts[|][0-9]+[|][0-9]+$/.test(l));
                    counts = aggregate ? aggregate.split('|') : null;
                    clipped = rows.filter(l => /^(tgevent|tggap)[|]/.test(l)).length >= 256;
                    events = rows.map(l => l.split('|'))
                        .filter(r => r.length == 12 && r[0] == 'tgevent').reverse();
                    const selected = filter.value;
                    const ips = new Set(events.map(r => r[2]));
                    filter.replaceChildren(E('option', {value:''}, _('All devices')));
                    for (const ip of ips) filter.appendChild(E('option', {value:ip}, ip));
                    filter.disabled = !ips.size;
                    if (ips.has(selected)) filter.value = selected;
                    draw();
                };
                fold.addEventListener('toggle', this.refreshErrors);
                return fold;
            },

            deviceErrors: function(rows, expanded)
            {
                if (!rows.length) return '';
                const labels = this.errorLabels();
                const total = rows.reduce((sum, r) => sum + Number(r[3]), 0);
                const items = rows.sort((a,b) => +b[4] - +a[4]).map(r => {
                    const [, ,kind,count,at,code,bytes,host] = r;
                    const detail = [new Date(+at * 1000).toLocaleString()];
                    if (+code) detail.push((kind == 'ws-close' ? 'WebSocket ' : 'errno ') + code);
                    if (host != '-') detail.push(host);
                    detail.push(_('Received %s').format(this.size(+bytes)));
                    return E('div', { 'style':'margin:.5em 0' }, [
                        E('strong', {}, (labels[kind] || kind) + ' × ' + count),
                        E('div', {}, _('Last occurrence: %s').format(detail.join(' · ')))
                    ]);
                });
                const fold = tools.fold(_('Connection errors (%d)').format(total), items, expanded);
                fold.dataset.peer = rows[0][1];
                return fold;
            },

            showWorkerStatuses: function(workers, endings)
            {
                let expanded = new Set(Array.from(this.wkStatusBox.querySelectorAll('details[open]'), el => el.dataset.worker));
                this.clear(this.wkStatusBox);
                const reasons = this.errorLabels();
                workers.forEach(f => {
                    let host = f[1], ok = f[2] == 'ok';
                    let status = [host, ' — ', E('span', { 'style': 'color: ' + (ok ? '#2ea256' : '#c60') },
                        ok ? _('Available') : _('Unavailable'))];
                    let q = this.metrics.find(x => x[1] == host);
                    const timing = (this.timings || []).find(x => x[1] == host);
                    const h = this.healthRows.find(x => x[1] == host);
                    if (q && +q[2]) {
                        status.push(' · ' + Math.round(100 * q[3] / q[2]) + '%');
                        if (+q[5]) status.push(' · ' + q[5] + ' ms');
                        if (+q[6]) status.push(' · ' + (+q[6] / 125000).toFixed(1) + ' Mbit/s');
                        if (+q[11] == 0) status.push(' · ' + _('Cooling down'));
                        else if (+q[12]) status.push(' · ' + _('Last used'));
                    }
                    let rows = endings.filter(entry => entry[1] == host).map(entry => {
                        let code = /^(error-u|server)-(\d+)$/.exec(entry[2]);
                        let reason = reasons[entry[2]] || (code
                            ? (code[1] == 'error-u' ? _('Worker socket error (%s)') : _('WebSocket closed (%s)')).format(code[2])
                            : entry[2]);
                        return E('tr', { 'class': 'tr' }, [reason, entry[3]].map(value => E('td', { 'class': 'td' }, value)));
                    });
                    if (!rows.length && !q) {
                        this.wkStatusBox.appendChild(E('div', {}, status));
                        return;
                    }
                    let headers = [_('Connection closed: reason'), _('Count')];
                    let details = E('details', { 'data-worker': host, 'style': 'margin: .25em 0;' }, [
                        E('summary', { 'style': 'cursor: pointer;' }, status),
                        timing ? E('p', {}, _('First data, app %s ms · media %s ms · Idle gaps %s').format(+timing[3] || '—', +timing[4] || '—', timing[2])) : '',
                        h ? E('p', {}, _('Media score %s/100 · Active speed %s · Gaps %s').format(h[2], +h[3] ? this.size(h[3]) + '/s' : '—', h[4])) : '',
                        h ? E('p', {}, _('Ping replies %s/%s · Slow replies %s · Timeouts %s').format(h[6], h[5], h[7], h[8])) : '',
                        q ? E('p', {}, _('Sent %s, received %s. App score %s/100, web score %s/100.').format(this.size(q[7]), this.size(q[8]), q[9], q[10])) : '',
                        !rows.length ? '' : E('table', { 'class': 'table' }, [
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
                else if (!on) text = _('Direct connection (relay off)');
                else if (relay && nft) { text = _('Relay running'); color = '#2ea256'; }
                else if (!ups.length) { text = _('On, but no Cloudflare domain answers now. It is tried again every minute.'); color = '#c60'; }
                else { text = _('On, but the relay is not running. It is started again within a minute.'); color = '#c60'; }
                const runtime = get('runtime');
                if (relay && runtime.length === 3) {
                    text += ' · ' + (runtime[1] ? _('Running build r%s').format(runtime[1]) : _('Running build unknown'));
                    if (+runtime[2] >= 0) text += ' · ' + _('Update pending. Restart at idle or on the first check after %d s.').format(+runtime[2]);
                }
                this.stateLine.textContent = text;
                this.stateLine.style.color = color;

                this.clear(this.statBox);
                const expanded = new Set(Array.from(this.deviceBox.querySelectorAll('details[open]'), el => el.dataset.peer));
                this.clear(this.deviceBox);
                const errors = lines.filter(r => r[0] == 'deverr' && r.length == 8);
                const peers = lines.filter(r => r[0] == 'device' && r.length == 10);
                const race = get('race');
                if (race.length)
                    this.deviceBox.appendChild(E('p', {}, _('Parallel connections: %d. Backup won: %d.').format(+race[1], +race[2])));
                if (!peers.length)
                    this.deviceBox.appendChild(E('p', {}, _('No recent app connections.')));
                for (const r of peers) {
                    const rates = (this.transitions || []).find(x => x[1] == r[1]);
                    const [,ip,active,opened,failed,retries,max,rx,bulk,wins] = r;
                    this.deviceBox.appendChild(E('div', { 'style':'padding:.5em 0;overflow-wrap:anywhere' }, [
                        E('strong', {}, ip),
                        rates ? E('div', {}, _('Media samples across relay change · %s → %s Mbps').format((+rates[2]/125000).toFixed(2), (+rates[3]/125000).toFixed(2))) : '',
                        E('div', {}, _('Active %d · Opened %d · Failed %d · Retries %d').format(+active,+opened,+failed,+retries)),
                        E('div', {}, _('Longest setup %d ms · Backup wins %d').format(+max,+wins)),
                        E('div', {}, _('Received %s · Connections with at least 64 KiB received: %d').format(this.size(+rx),+bulk)),
                        this.deviceErrors(errors.filter(e => e[1] == ip), expanded.has(ip))
                    ]));
                }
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
                this.wkLine.textContent = !on || !wks.length || wok ? '' : _('Private servers unavailable. Using public domains when available.');
                this.wkLine.style.color = !wks.length || !on ? '' : wok == wks.length ? '#2ea256' : '#c60';
                let month = get('month'), used = (+month[1] || 0) / 1e9, limit = +month[2] || 0;
                if (document.activeElement !== this.limit) this.limit.value = limit || '';
                this.month.textContent = _('Estimated this month: %s GB').format(used.toFixed(2)) +
                    (limit ? _(' · %s GB left').format(Math.max(0,limit-used).toFixed(2)) : '');
                for (let r of lines.filter(f => f[0] == 'resource'))
                    this.statBox.appendChild(E('div', {}, _('%s · RAM %s · CPU %s ticks').format(r[1], this.size(+r[2]*1024), r[3])));
                this.transitions = lines.filter(f => f[0] == 'rates');
                this.timings = lines.filter(f => f[0] == 'timing');
                this.healthRows = lines.filter(f => f[0] == 'health');
                this.metrics = lines.filter(f => f[0] == 'quality');
                // Export only known counters. Hostnames, timestamps and log text stay on the router.
                this.report = {
                    enabled:on, running:relay, firewall:nft,
                    servers:wks.map((f,i) => {
                        let q = this.metrics.find(r => r[1] == f[1]) || [];
                        let [attempts,opened,handshake_ms,first_byte_ms,bytes_per_second,tx,rx,app,web] =
                            Array.from({length:9}, (_,k) => Number(q[k+2]) || 0);
                        let closes = lines.filter(r => r[0]=='wkcl' && r[1]==f[1])
                            .map(r => [/^(client|idle|stall|no-payload|bad-frame|error-[cu](-[0-9]+)?|server-[0-9]+(-(connect|read|write|eof))?)$/.test(r[2]) ? r[2] : 'other', +r[3] || 0]);
                        return {id:i+1, available:f[2]=='ok',attempts,opened,handshake_ms,first_byte_ms,bytes_per_second,tx,rx,app,web,closes,
                            media:(this.healthRows.find(r => r[1] == f[1]) || []).slice(2,9).map(Number)};
                    }),
                    resources:lines.filter(f => f[0]=='resource' && ['tg','tg.tls'].includes(f[1]))
                        .map(f => ({process:f[1],rss_kib:+f[2],cpu_ticks:+f[3]}))
                };
                this.changes.textContent = lines.filter(f => f[0] == 'change').map(f => new Date(+f[1] * 1000).toLocaleTimeString() + '  ' + f[2] + '  ' + f[3]).reverse().join(NL);
                this.warning.textContent = get('tls')[1] == 'missing' ? _('Install stunnel and ca-bundle to use private servers.') : get('legacy')[1] == 'yes' ? _('Some saved Workers still use an older key. Deploy the current code to each server and check the list again. Keep the old code until every server is available.') : '';
                this.prefer.replaceChildren(E('option', {value:'-'}, _('Auto')), ...wks.map(f => E('option', {value:f[1]}, f[1])));
                this.prefer.value = get('prefer')[1] || '-';
                this.prefer.hidden = wks.length < 2;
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
                return Promise.all([
                    L.resolveDefault(fs.exec(TG, [ 'status' ]), null).then(res => this.show((res && res.stdout) || '')),
                    this.refreshErrors()
                ]);
            },

            act: function(args)
            {
                this.stateLine.textContent = _('Working...');
                this.stateLine.style.color = '';
                return L.resolveDefault(fs.exec(TG, args), null).then(res => {
                    let out = ((res && res.stdout) || '').trim();
                    if (args[0] == 'worker' && res && res.code === 0 && !/^ERROR/.test(out)) this.wkDirty = false;
                    if (res && res.code && !out) out = 'ERROR: ' + _('Failed');
                    if (/does not answer to the key/.test(out)) ui.addNotification(null, E('p', { }, _('The Worker did not accept this router key. Deploy the current code copied from this router and check that its key matches. HTTP 404 can mean the code or key is outdated. For a Go relay, check its certificate and /relay address.')));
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
                this.deviceBox = E('div', {});
                this.statBox = E('div', { 'style': 'margin-top: .6em;' });
                this.chkBox = E('div', { 'style': 'margin-top: .6em;' });
                this.listLine = E('span', { 'style': 'color:#888' }, '');
                this.domInput = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'aria-label': _('My domain:'), 'placeholder': 'example.com', 'style': 'max-width: min(100%, 24em);' });
                this.btn_check = mk(_('Check the domains'), tools.BTN.action, () => this.act([ 'check' ]));
                this.btn_refresh = mk(_('Refresh'), tools.BTN.neutral, () => this.refresh());
                this.btn_dom = mk(_('Save'), tools.BTN.action, () => {
                    let v = (this.domInput.value || '').trim().toLowerCase().replace(/[ ;]+/g, ',');
                    return this.act([ 'domain', v || '-' ]);
                });
                this.wkBox = E('div', { });
                this.wkStatusBox = E('div', { 'style': 'margin-top: .5em;overflow-wrap:anywhere' });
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
                this.month = E('div', {});
                this.limit = E('input', {type:'number', min:0, max:999999, placeholder:'GB', 'aria-label':_('Monthly limit in GB'), style:'width:8em'});
                let saveLimit = mk(_('Save'),tools.BTN.action, () => {
                    if (this.limit.reportValidity()) return this.act(['limit',this.limit.value || '0']);
                });
                let comparison = E('div', {role:'status',style:'white-space:pre-wrap;overflow-wrap:anywhere'});
                let compare = mk(_('Compare servers'),tools.BTN.action, async () => {
                    comparison.textContent = _('Working...');
                    let r = await L.resolveDefault(fs.exec(TG,['compare']),null);
                    comparison.textContent = !r || !r.stdout ? _('No samples yet') :
                        _('DNS / TCP / TLS / first byte, cumulative ms') + NL +
                        r.stdout.trim().split(NL).map(l => {
                            let [h,code,dns,tcp,tls,first,bytes,total] = l.split('|');
                            let times = [dns,tcp,tls,first];
                            let payload = code == '101' && +bytes >= 32772 && +bytes <= 32900;
                            let result = code == 'LEGACY' ? _('Legacy Worker · deploy current code to check transfer') :
                                payload ? 'WSS · 32 KiB · ' + Math.round(total*1000) + ' ms' :
                                code == '404' ? 'HTTP 404 · ' + _('Check that this address serves the deployed code and its key matches this router.') :
                                'HTTP ' + code + ' · ' + _('Transfer not confirmed');
                            return h + ' · ' + times.map(v => Math.round(+v*1000)).join(' / ') + ' · ' + result;
                        }).join(NL);
                });
                this.warning = E('p', {role:'status'});
                this.changes = E('div', {style:'white-space:pre-wrap;overflow-wrap:anywhere'});
                this.prefer = E('select', { 'aria-label': _('Preferred server'), 'change': () => this.act(['prefer', this.prefer.value]) });
                this.host = E('input', {'aria-label': _('Hostname from your provider'), placeholder:'relay.example.org', style:'max-width:100%'});
                let name = () => normalizeHost(this.host.value);
                let copy = cmd => {
                    if (!/^[a-z0-9.-]+\.[a-z]+$/.test(name())) { this.copyLine.textContent = _('Enter the server name first.'); return; }
                    const requested = name(), type = deployment.value;
                    return L.resolveDefault(fs.exec(TG, [ cmd, requested ]), null).then(res => {
                    if (requested != name() || type != deployment.value) return;
                    let code = (res && res.stdout) || '', ok = false;
                    if (!code || res.code) { this.copyLine.textContent = _('Failed'); return; }
                    this.codeArea.value = code;
                    this.codeArea.style.display = '';
                    if (this.codeArea.select) { this.codeArea.focus(); this.codeArea.select(); }
                    let done = good => {
                        this.copyLine.textContent = good ? _('Copied') : _('Not copied by the browser: the code is selected below, press Ctrl+C.');
                        if (good) { this.codeArea.value = ''; this.codeArea.style.display = 'none'; }
                    };
                    try { ok = document.execCommand && document.execCommand('copy'); } catch (e) { ok = false; }
                    if (ok) return done(true);
                    if (navigator.clipboard && navigator.clipboard.writeText)
                        return navigator.clipboard.writeText(code).then(() => done(true), () => done(false));
                    done(false);
                });
                };
                this.btn_key = mk(_('Copy server key'), tools.BTN.neutral, () => copy('serverkey'));
                this.btn_rotate = mk(_('Rotate router key'), tools.BTN.neutral, () => {
                    if (window.confirm(_('Replace the shared key for this router? Every saved server must receive the new code.'))) {
                        this.codeArea.value = ''; this.codeArea.style.display = 'none'; this.copyLine.textContent = '';
                        return this.act(['rotate']);
                    }
                });
                this.btn_code = mk(_('Copy the code of the Worker'), tools.BTN.neutral, () => copy('workercode'));
                const options = [
                    ['Cloudflare Worker', 'https://dash.cloudflare.com/', _('Cloudflare runs the Worker code. Create a Worker, enter its address below, copy the generated code and deploy it. The code includes the server key.')],
                    ['Oracle Cloud Always Free', 'https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm', _('This runs the Go relay, not Worker code. Create an Always Free VM, point a domain to it, set up HTTPS and run relay-linux-amd64 or relay-linux-arm64. Oracle currently lists 10 TB monthly outbound transfer for Always Free resources. Availability depends on region and capacity.')],
                    ['Google Cloud e2-micro', 'https://cloud.google.com/free/docs/free-cloud-features', _('This runs the Go relay, not Worker code. The VM is free in selected US regions and includes 1 GB monthly outbound transfer. A public IPv4 address costs about $3.65 per month. Create a VM, point a domain to it, set up HTTPS and run relay-linux-amd64.')],
                    ['Docker', '', _('Mount the key file read-only and set KEY_FILE inside the container.')],
                    ['Go', '', _('Set KEY_FILE to the path of the private key file on the server.')]
                ];
                let deployment = E('select', {'aria-label':_('Server type'),style:'max-width:100%'},
                    options.map(([t]) => E('option',{value:t},t)));
                let deploymentHelp = E('div',{style:'line-height:1.55;margin:.8em 0'});
                const clearSecret = () => {
                    this.codeArea.value = ''; this.codeArea.style.display = 'none'; this.copyLine.textContent = '';
                };
                this.host.oninput = () => {
                    const normalized = normalizeHost(this.host.value);
                    if (normalized != this.host.value) this.host.value = normalized;
                    clearSecret();
                };
                deployment.onchange = () => {
                    clearSecret();
                    const [title,url,help] = options[deployment.selectedIndex];
                    this.btn_key.hidden = title == 'Cloudflare Worker';
                    this.btn_code.hidden = !this.btn_key.hidden;
                    this.btn_key.style.display = this.btn_key.hidden ? 'none' : '';
                    this.btn_code.style.display = this.btn_code.hidden ? 'none' : '';
                    this.host.placeholder = this.btn_key.hidden ? 'my-relay.example.workers.dev' : 'relay.example.org';
                    deploymentHelp.replaceChildren(E('p',{},help));
                    if (url) deploymentHelp.appendChild(E('a',{href:url,target:'_blank',rel:'noopener noreferrer'},_('Open %s').format(title)));
                };
                deployment.onchange();
                const insertHost = mk(_('Add to list'),tools.BTN.action, () => {
                    const h = name();
                    if (!/^[a-z0-9.-]+\.[a-z]+$/.test(h)) { this.copyLine.textContent = _('Enter the server name first.'); return; }
                    let row = this.wkRows.find(r => r.inp.value.trim().toLowerCase() == h);
                    if (!row) {
                        row = this.wkRows.find(r => !r.inp.value.trim());
                        if (!row && this.wkRows.length >= 16) { this.copyLine.textContent = _('You can save up to 16 servers.'); return; }
                        if (!row) { this.wkRow(h); row = this.wkRows[this.wkRows.length-1]; }
                        row.inp.value = h;
                        this.wkDirty = true;
                    }
                    clearSecret();
                    row.inp.focus();
                });
                this.btn_wkadd = mk(_('Add server'), tools.BTN.neutral, () => { this.wkDirty = true; this.wkRow(''); });
                this.btn_wkadd.title = _('Add server');
                this.btn_wkadd.setAttribute('aria-label', this.btn_wkadd.title);
                this.btn_stadd.setAttribute('aria-label', this.btn_stadd.title);
                this.btn_wk = mk(_('Check and save'), tools.BTN.positive, () => {
                    let v = this.wkRows.map(r => (r.inp.value || '').trim()).filter(x => x);
                    return this.act([ 'worker', v.join(',') || '-' ]);
                });
                this.show(data.tg);
                let history = E('div', {});
                let report = mk(_('Anonymous report'),tools.BTN.neutral, () => {
                    let link = document.createElement('a');
                    link.href = URL.createObjectURL(new Blob([JSON.stringify(this.report,null,2)],{type:'application/json'}));
                    link.download = 'telegram.json'; link.click(); setTimeout(() => URL.revokeObjectURL(link.href), 1000);
                });
                let graph = tools.fold(_('History and export'), [tools.btnRow(report), this.month, E('p',{},_('Monthly usage is saved every six hours. A restart can lose recent traffic. Charts show up to 24 hours since startup.')), tools.btnRow(_('Monthly limit in GB'),this.limit,saveLimit),history, this.changes], false);
                graph.addEventListener('toggle', async () => {
                    if (!graph.open) return;
                    let res = await L.resolveDefault(fs.exec(TG, ['history']), null);
                    let rows = ((res && res.stdout) || '').trim().split(NL).filter(Boolean).map(l => l.split('|').map(Number));
                    history.replaceChildren();
                    if (!rows.length) { history.textContent = _('No samples yet'); return; }
                    history.appendChild(E('p',{},new Date(rows[0][0]*1000).toLocaleString()+' – '+new Date(rows[rows.length-1][0]*1000).toLocaleString()));
                    for (let [i, unit, div] of [[3,'ms',1],[4,'Mbit/s',125000]]) {
                        let peak = Math.max(...rows.map(r => r[i])) / div;
                        let plot = E('canvas', {width:720,height:76,style:'width:100%;height:76px', 'aria-label':unit, role:'img'});
                        history.appendChild(E('div', {}, _('Peak %s').format(peak.toFixed(1) + ' ' + unit)));
                        history.appendChild(plot);
                        let ctx = plot.getContext('2d');
                        ctx.fillStyle = '#16867f';
                        rows.forEach((r, k) => {
                            let h = peak ? r[i] / div / peak * 74 : 0;
                            ctx.fillRect(720*k/rows.length, 76-h, Math.ceil(720/rows.length), h);
                        });
                    }
                    history.appendChild(mk(_('Export CSV'), tools.BTN.neutral, () => {
                        let link = document.createElement('a');
                        link.href = URL.createObjectURL(new Blob(['unix,tx,rx,handshake_ms,bytes_per_second' + NL + rows.map(r => r.join(',')).join(NL)]));
                        link.download = 'telegram.csv'; link.click(); setTimeout(() => URL.revokeObjectURL(link.href), 1000);
                    }));
                });
                const panel = (heading, children) => E('section', {style:'min-width:0;padding:1em 0;border-top:1px solid #8885;line-height:1.5'},
                    [E('h3',{style:'margin:0 0 .8em'},heading), ...children]);
                const label = (text,input) => E('label',{style:'display:grid;gap:.4em;margin:.8em 0;min-width:0'},[text,input]);
                return E([
                    E('h2', {}, tools.AppName + ' - ' + _('Telegram')),
                    E('div', { 'class':'cbi-section', style:'overflow-wrap:anywhere;display:grid;grid-template-columns:minmax(0,1fr);gap:1em' }, [
                        tools.btnRow(this.segBox, this.stateLine, this.btn_refresh),
                        this.warning, this.wkLine,
                        panel(_('Connection quality'), [
                            this.wkStatusBox, label(_('Preferred server'),this.prefer),
                            tools.btnRow(compare), comparison,
                            E('p',{},_('Compare sends 32 KiB per server. The choice applies to new connections.')),
                            tools.fold(_('App connections by device'), [this.deviceBox], false),
                            this.errorLog(),
                            tools.fold(_('Connection details'), [this.statBox, this.listLine, tools.btnRow(this.btn_check), this.chkBox], false),
                            graph
                        ]),
                        E('div',{style:'display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,25rem),1fr));gap:1.5em;align-items:start'},[
                            panel(_('Set up a server'), [
                                E('p',{},_('Cloudflare hosts Worker code. Oracle Cloud and Google Cloud run the Go relay and use a different key setup. Free plans have limits and regional availability.')),
                                label(_('Server type'),deployment), deploymentHelp,
                                label(_('Hostname from your provider'),this.host),
                                tools.btnRow(this.btn_key, this.btn_code), this.copyLine, this.codeArea,
                                E('p',{},_('Once the server is running, add its address to the list and save.')),
                                tools.btnRow(insertHost),
                                tools.fold(_('Replace router key'),[E('p',{},_('The new key is shared by all servers on this router. Old servers keep working while you update their code.')),tools.btnRow(this.btn_rotate)],false)
                            ]),
                            panel(_('Servers'), [
                                E('p',{},_('Use one address per line. Save checks every server. If a check fails, the previous list is restored.')),
                                this.wkBox, tools.btnRow(this.btn_wkadd, this.btn_wk)
                            ])
                        ]),
                        tools.fold(_('Domains'), [
                            tools.btnRow(this.domInput, this.btn_dom),
                            E('p', {}, _('Separate domains with commas. Leave blank for the public list.'))
                        ], false),
                        tools.fold(_('Additional sites'), [
                            E('p',{},_('Update EXTRA_DOMAINS on Go or deploy the Worker again after changing sites.')),
                            this.stBox, tools.btnRow(this.btn_stadd, this.btn_st), this.stLine, this.autoLine
                        ], false)
                    ])
                ]);
            },

            handleSave     : null,
            handleSaveApply: null,
            handleReset    : null,
        };
    },
});
