'use strict';
'require fs';
'require ui';
'require baseclass';
'require view.zapret2.tools as tools';

return baseclass.extend({
    viewDef: function()
    {
        return {
            load: function()
            {
                return tools.baseLoad(this, (data) => Promise.all([
                    L.resolveDefault(fs.exec(tools.diagPath, [ 'fastfail', 'status' ]), null),
                    L.resolveDefault(fs.exec(tools.diagPath, [ 'skipcache', 'status' ]), null),
                    L.resolveDefault(fs.exec(tools.devicesPath, [ 'hosts' ]), null),
                    L.resolveDefault(fs.exec(tools.diagPath, [ 'ytauto', 'status' ]), null),
                ]).then(([ ff, sc, hosts, ya ]) => {
                    this.setHosts(hosts);
                    data.ff = (ff && ff.stdout) || '';
                    data.sc = (sc && sc.stdout) || '';
                    data.ya = (ya && ya.stdout) || '';
                    return data;
                }));
            },

            setHosts: function(res)
            {
                this.hosts = ((res && res.stdout) || '').split('\n').filter(l => l.startsWith('host|')).map(l => {
                    let f = l.split('|');
                    return { mac: (f[1] || '').toLowerCase(), name: f[2] || '', v4: (f[3] || '').split(',').filter(x => x), v6: (f[4] || '').split(',').filter(x => x) };
                });
            },

            devHost: function(e)
            {
                let x = (e || '').toLowerCase().replace(/-/g, ':');
                return (this.hosts || [ ]).find(h => (h.mac && h.mac == x) || h.v4.includes(e) || h.v6.includes(e));
            },

            devName: function(e)
            {
                let h = this.devHost(e);
                return (h && h.name) || e;
            },

            parsePD: function(txt)
            {
                let r = { kv: { }, def: 'off', devs: [ ], cnt: { }, fdev: { }, fcnt: { } };
                (txt || '').split('\n').forEach(l => {
                    let f = l.split('|');
                    if (f[0] == 'default') r.def = f[1];
                    else if (f[0] == 'dev') r.devs.push({ id: f[1], own: f[2], mode: f[3], st: f[4], why: f.slice(6).join('|') });
                    else if (f[0] == 'cnt') r.cnt[f[1]] = f.slice(2).map(x => +x || 0);
                    else if (f[0] == 'fdev') r.fdev[f[1]] = f.slice(2).map(x => +x || 0);
                    else if (f[0] == 'fcnt') r.fcnt[f[1]] = +f[2] || 0;
                    else { let i = l.indexOf('|'); if (i > 0) r.kv[l.substring(0, i)] = l.substring(i + 1); }
                });
                return r;
            },

            loadYT: function()
            {
                return Promise.all([
                    L.resolveDefault(fs.exec(tools.diagPath, [ 'skipcache', 'status' ]), null),
                    L.resolveDefault(fs.exec(tools.diagPath, [ 'fastfail', 'status' ]), null),
                    L.resolveDefault(fs.exec(tools.diagPath, [ 'ytauto', 'status' ]), null),
                ]).then(([ sc, ff, ya ]) => this.showYT((sc && sc.stdout) || '', (ff && ff.stdout) || '', (ya && ya.stdout) || ''));
            },

            showYT: function(sctxt, fftxt, yatxt)
            {
                let sc = this.parsePD(sctxt), ff = this.parsePD(fftxt);
                this.lastFF = fftxt;
                if (!/(^|\n)default\|/.test(sctxt || '')) sc.def = 'auto';
                let ffon = ff.kv.ff == 'on', fst = (ff.kv.stat || '').split('|').map(x => +x || 0);
                let ffdef = ff.kv.cut == 'off' || ff.def == 'off' ? 'off' : 'on';
                let active = (e) => { let c = sc.cnt[e], d = ff.fdev[e]; return (c && (c[0] + c[1] + c[3]) > 0) || (d && d[2] > 0); };
                let own = (e, p) => { let d = p.devs.find(x => x.id == e); return d && d.own != '-'; };
                let ffEx = (e) => ff.devs.some(d => d.id == e && d.own == 'off');
                while (this.ytBox.firstChild) this.ytBox.removeChild(this.ytBox.firstChild);

                let scLine;
                if (sc.def == 'off' && !sc.devs.some(d => d.own == 'on' || d.own == 'auto'))
                    scLine = _('Off: every device uses the cache.');
                else if (!(sc.kv.nets || sc.kv.found))
                    scLine = _('No cache server of the provider is known yet: the router looks for them by itself.');
                else {
                    let act = sc.devs.filter(d => active(d.id));
                    let no = act.filter(d => d.st == 'on').map(d => this.devName(d.id)), yes = act.filter(d => d.st != 'on').map(d => this.devName(d.id));
                    scLine = (sc.def == 'on' ? _('On: the cache is refused.') : _('Automatic.')) + ' ' +
                        (act.length ? [ no.length ? _('Without the cache: %s.').format(no.join(', ')) : '', yes.length ? _('With the cache: %s.').format(yes.join(', ')) : '' ].filter(x => x).join(' ')
                                    : _('No device has watched YouTube since the last change.'));
                }
                let exList = ff.devs.filter(d => d.own == 'off').map(d => this.devName(d.id));
                let ffLine;
                let wv = (ff.kv.win || '').split('|'), wn = wv.slice(1).map(x => +x || 0), winsw = ff.kv.winsw == 'on' ? 'on' : 'off', winLine;
                if (winsw == 'off')
                    winLine = _('Off.');
                else if (!ffon)
                    winLine = _('Waiting for the packet handler.');
                else
                    winLine = (wv[0] == 'on' ? _('On: it helps - answered with it %d of %d, without it %d of %d.')
                        : wv[0] == 'off' ? _('On, but not used: it did not help - answered with it %d of %d, without it %d of %d.')
                        : _('On: being tested - answered with it %d of %d, without it %d of %d.')).format(wn[0], wn[1], wn[2], wn[3]);
                const method = ff.kv.method || 'auto';
                const sv = (ff.kv.ws || '').split('|'), sn = sv.slice(1).map(Number);
                const manual = method == 'wssize' || method == 'wssize_fixer';
                const rateMode = ff.kv.rate || 'auto';
                let methodLine = method == 'off' ? _('Off')
                    : ff.kv.legacy ? _('Requires zapret2 1.0.9 or later.')
                    : !ffon ? _('Waiting for the packet handler.')
                    : ff.kv.wssw == 'offload' ? _('Window scaling: not used, flow offloading is on.')
                    : manual ? method
                    : winsw == 'on' && wv[0] != 'on' && wv[0] != 'off' ? _('Waiting for a positive small-window test.')
                    : sv[0] == 'on' || sv[0] == 'off'
                        ? _('Selected %s.').format(sv[0] == 'on' ? 'wssize_fixer' : 'wssize') + ' ' +
                            _('First 8 s, KB') + ' · wssize_fixer ' + sn[4] + ' / wssize ' + sn[6]
                        : _('Measured connections') + ' · wssize_fixer ' + (sn[5] || 0) + '/10 · wssize ' + (sn[7] || 0) + '/10';
                if (!manual && method == 'auto' && sn.length >= 18 && ffon && ff.kv.wssw != 'offload') {
                    const sample = i => _('%s KiB (%s) · short %s · quiet %s · gaps %s').format(
                        sn[i + 1] ? sn[i] : '—', sn[i + 1], sn[i + 2], sn[i + 3], sn[i + 4]);
                    methodLine += ' · ' + _('Median over 8–30 s') + ' · wssize_fixer ' + sample(8) + ' / wssize ' + sample(13);
                }
                if (manual && !ff.kv.legacy && ffon && winsw == 'on' && ff.kv.wssw != 'offload') winLine = _('Manual selection') + ' · ' + method;
                if (ffon && ffdef != 'off')
                    ffLine = (fst[6] ? _('Running, but it stopped ending handshakes until zapret2 restarts: %d ended and not one repeat got an answer.').format(fst[2])
                        : _('On, running.') + ' ' + _('Handshakes ended so far: %d of %d.').format(fst[2], fst[0]) + ' ' + _('A repeat got its answer %d times.').format(fst[3]))
                        + (exList.length ? ' ' + _('Excluded: %s.').format(exList.join(', ')) : '');
                else if (ffdef == 'off')
                    ffLine = _('Off.');
                else
                    ffLine = ff.kv.why ? _('On: cannot run here - %s').format(ff.kv.why)
                        : ff.kv.hold ? _('On: switched itself off until %s - the answers of the servers went past the firewall (hardware NAT or offloading).').format(new Date(+ff.kv.hold * 1000).toLocaleString())
                        : ff.kv.try ? _('On: the last start failed (%s), the next try a day later; the router\'s log (logread) says why.').format(new Date(+ff.kv.try * 1000).toLocaleString())
                        : (!(ff.kv.nets || ff.kv.found) ? _('On: waits for the filtered video servers (the YouTube check finds them).') : _('On: it starts within a minute.'));
                let row = (title, tip, line, seg, warn) => E('div', { 'class': 'cbi-value' }, [
                    E('label', { 'class': 'cbi-value-title' }, [ title, ' ', tools.tip(tip) ]),
                    E('div', { 'class': 'cbi-value-field', 'style': 'display: flex; flex-wrap: wrap; gap: .5em 1em; align-items: center;' }, [
                        seg, E('span', { 'style': warn ? 'color:#c00; font-weight: bold' : '' }, line) ]),
                ]);
                let tk = (sc.kv.tick || '').split('|'), tickLate = +tk[2] >= 300, bn = (sc.kv.byname || '').split('|')[0];
                if (bn == 'nonftset') scLine += ' ' + _('The dnsmasq of this router cannot list the video servers by name (dnsmasq-full can): a connection to a server of Google the YouTube check did not find is not counted, so a device may get the cache back although it had moved on.');
                else if (bn == 'refused') scLine += ' ' + _('dnsmasq did not start with the list of the video servers and it was taken out: the servers are counted only in the networks the YouTube check found.');
                let v6 = (sc.kv.via6 || '').split('|'), v6Line = v6[0] == 'off' ? _('The way over IPv6 is switched off: the cache is refused.') : _('The way over IPv6 starts within a minute.');
                let op = (sc.kv.open || '').split('|');
                if (v6[0] == 'on') v6Line = _('Over IPv6: a connection to the cache goes on to the same server over IPv6, and the cache itself sends the player to Google\'s servers (%d servers, %d connections so far).').format(+v6[1] || 0, +v6[3] || 0);
                else if (v6[0] == 'nowan6') v6Line = _('The provider gives no IPv6: the cache can only be refused, and a player may stall after a long pause or a long video (reloading the page helps).');
                else if (v6[0] == 'nosock') v6Line = _('The relay over IPv6 needs the ucode socket module (OpenWrt 24.10 or newer): the cache can only be refused.');
                else if (v6[0] == 'nocache6') v6Line = _('No cache server answers over IPv6 yet (the YouTube check finds them): the cache is refused meanwhile.');
                let opLine = op[0] == 'off' ? _('Off.')
                    : op[0] == 'nogain' ? _('Automatic: off - the cache was opened %d times and no video came from it to such a device. Tested again on %s.').format(+op[2] || 0, new Date((+op[1] + 604800) * 1000).toLocaleDateString())
                    : op[0] == 'noname' ? _('Not used: it needs the video servers by name (dnsmasq with nftset).') : _('On. The cache is open now for %d devices; opened %d times so far.').format(+op[1] || 0, +op[2] || 0) + ' ' + _('Connections of such devices that got video from the cache: %d.').format(+op[3] || 0);
                if (sc.def != 'off' && v6[0]) scLine += ' ' + v6Line;
                if (sc.kv.plateau) {
                    const [client, server, rate] = sc.kv.plateau.split('|');
                    scLine += ' ' + _('Sustained low rate for %s from %s · %s Mbps for at least 32 s.').format(client, server, (+rate * 8 / 1000000).toFixed(2));
                }
                let hdf = (sc.kv.hide || '').split('|'), hd = hdf[0] || '', hdMode = hdf[1] || (hd == 'off' ? 'off' : 'on');
                let gn = (sc.kv.gain || '').split('|'), gnDate = new Date((+gn[1] + 604800) * 1000).toLocaleDateString();
                let hdLine = hd == 'off' ? _('Off.')
                    : hd == 'measure' ? _('Automatic: not hidden yet, measuring whether it is worth it - the cache was refused %d times in %d video connections so far (30 connections and an hour are needed).').format(gn[0] == 'm' ? Math.max(0, (+gn[4] || 0) - (+gn[2] || 0)) : 0, gn[0] == 'm' ? Math.max(0, (+gn[5] || 0) - (+gn[3] || 0)) : 0)
                    : hd == 'nogain' ? _('Automatic: not hidden - it would bring nothing: the cache was refused %d times in %d video connections. Measured again on %s.').format(+gn[2] || 0, +gn[3] || 0, gnDate)
                    : hd == 'noalt' ? _('Automatic: not hidden - no video has come to a device from Google\'s servers here in the last 7 days, so a player may have no other server to go to.')
                    : hd == 'pending' ? _('Automatic: not hidden now - a device knocks at the refused cache and has not gone to Google\'s servers yet; the names stay resolved until the cache switch has decided for it.')
                    : hd == 'on' ? _('On: the router\'s DNS answers "no such name" for the cache servers.')
                    : hd == 'mixed' ? _('On, but a device has the cache: the names are resolved for everybody.')
                    : hd == 'via6' ? _('On, not needed now: the cache goes over IPv6.')
                    : hd == 'wait' ? _('On: it starts within a minute.') : _('On, but the dnsmasq of this router cannot do it.');
                if (tickLate) scLine += ' ' + _('The minute step of the router has not run for %d min: nothing is decided meanwhile. The router puts its task back by itself; the reason is in its log (logread).').format(Math.round(+tk[2] / 60));
                this.ytBox.appendChild(row(_('Provider\'s cache'), _('YouTube sends a player to the cache of your provider first. For a video the cache lacks it does not answer for about 10 seconds - longer than a player waits. Automatic tests every device with the cache refused: a device that goes to Google\'s servers stays without the cache, one that keeps knocking at the cache (6 times, not once to Google) gets it back - checked once a minute. Which server is Google\'s and which a cache is told by name: the router\'s DNS lists the address of every *.googlevideo.com a device asks for (dnsmasq with nftset; it restarts once when this starts), Google\'s published networks tell the two apart. With IPv6 from the provider the cache is not refused at all: the router carries a device\'s connection on to the same cache server over IPv6, the cache sees another address than the one in the player\'s link and answers with its own redirect to Google\'s servers - the player takes that as permanent and does not stall after a pause (a refused cache makes it stall: after a pause it goes back to the cache and never leaves it). Without IPv6: while every device is without the cache, the router\'s DNS also stops resolving the names of the cache (a refused connection costs a browser 1-4 seconds, a name that does not resolve costs nothing); a device with its own DNS (DoH) does not see that and is refused as before. On / Off: for every device, no test. The numbers per device: the tooltips below and the router\'s log.'),
                    scLine, tools.seg(this, sc.def, (m) => this.setMode('skipcache', 'others', m), true, [ 'auto', 'on', 'off' ]), tickLate));
                let sf = (ff.kv.self || '').split('|'), selfOn = sf[0] == 'on', tgt = this.ytBox;
                let hand = selfOn ? (sf[3] || '').split(',').filter(x => x) : [ 'open', 'watcher', 'win', 'syn' ].concat(hdMode == 'auto' ? [ ] : [ 'hide' ]);
                let pick = (item, cur) => tools.seg(this, hand.includes(item) ? cur : 'auto', (m) => this.setItem(item, m), true, [ 'auto', 'on', 'off' ]);
                if (selfOn && sf[1] == 'pend') this.ytBox.appendChild(E('p', { 'class': 'cbi-section-descr' }, _('Automatic. zapret2 restarts between 04:00 and 05:00 to apply a decision.')));
                if (sc.def != 'off' && op[0]) tgt.appendChild(row(_('Cache for a stuck player'), _('Where the cache is only refused (no IPv6, or a cache server without an IPv6 address): a device that keeps knocking at the refused cache for more than 15 seconds while no video comes to it from Google\'s servers has a player that is stuck on the cache. The router then lets that device use the cache and the device keeps it (a week without a visit to the cache ends it; a restart or a reboot does not): the video goes on from the cache (slower, and a part the cache lacks may still stall) instead of standing still for good.') + ' ' + _('In Automatic it is measured: opened 3 times with no video from the cache to such a device = switched off, tested again a week later.'),
                    opLine, pick('open', op[0] == 'off' ? 'off' : 'on')));
                if (sc.def != 'off' && hd) tgt.appendChild(row(_('Hide the names of the cache'), _('While every device is without the cache the router\'s DNS answers "no such name" for the servers of the provider\'s cache, so a player gives the cache up at once instead of waiting 1-4 seconds for the refusal. Measured at one provider only. Where a player has no other server to go to the video does not load at all (the browser says the name is not resolved). Automatic hides them only while that is proven not to happen: video came to a device from Google\'s servers in the last 7 days, and every device that knocked at the refused cache since the last change has also gone to Google\'s servers; a device that keeps knocking without going there gets the names back at once (and the cache switch gives it the cache).') + ' ' + _('Automatic also measures the gain first: with the names resolved it counts how often the cache is refused (1-4 seconds for the player each time) over 30 video connections; 6 refusals or more = hidden for a week, fewer = not hidden; then it measures again.'),
                    hdLine + (hd == 'on' && hdMode == 'auto' && gn[0] == 'g' ? ' ' + _('Measured: the cache was refused %d times in %d video connections. The names are resolved again for a new measurement on %s.').format(+gn[2] || 0, +gn[3] || 0, gnDate) : ''), pick('hide', hdMode == 'off' ? 'off' : 'on')));
                let blind = ffon && ff.kv.blind, stale = (ff.kv.stale || '').split('|');
                if (ffon && ff.kv.stale) ffLine += ' ' + _('The code of the last update is not in use yet: zapret2 did not restart (%s). The router tries again by itself; "Restart" on the Service tab does it now.').format(stale.slice(3).join('|') || '-');
                if (selfOn && !hand.includes('watcher') && !ffon && sf[2] == 'night' && !ff.kv.why && (ff.kv.nets || ff.kv.found)) ffLine = _('It starts between 04:00 and 05:00: starting it restarts zapret2.');
                tgt.appendChild(row(_('Quick end of cut handshakes'), _('On the video servers filtered by address the server often acknowledges the ClientHello and its answer never comes: a player waits 5 seconds. The watcher (one more nfqws2, it restarts zapret2 when it starts or stops) ends such a handshake after 1.5 seconds, so the player tries again at once. It watches every device but the excluded ones and decides nothing by itself; it only switches itself off when the firmware takes the answers past it.') + ' ' + _('It measures itself: after 20 ended handshakes without one repeat that got an answer it stops ending them until zapret2 restarts.'),
                    blind ? _('Blind: the answers of the servers go past the firewall (hardware NAT or offloading) - it switches itself off.') : ffLine,
                    pick('watcher', ffdef), blind));
                tgt.appendChild(row(_('Small window'), _('A part of the quick end: the first packets of a device to these servers announce a receive window of 2 bytes (and no window scaling), so the filter sees too little of the server\'s answer to tell it is TLS. When on, it is tested on the first 40 connections (half with it, half without) and used only when it helped.'),
                    winLine, E('span', { 'style': 'display: inline-flex; gap: .5em; flex-wrap: wrap;' }, [ pick('win', winsw) ].concat(
                        !manual && hand.includes('win') && ffon && winsw == 'on' && (wv[0] == 'on' || wv[0] == 'off') ? [ (() => { let b = E('button', { 'class': tools.BTN.action }, _('Test the small window again')); b.onclick = ui.createHandlerFn(this, () => this.winTest()); return b; })() ] : [ ]))));
                const methods = tools.seg(this, method, m => this.setItem('method', m), !ff.kv.legacy,
                    [ 'auto', 'wssize', 'wssize_fixer', 'off' ], { wssize: 'wssize', wssize_fixer: 'wssize_fixer' });
                methods.style.flexWrap = 'wrap';
                tgt.appendChild(row(_('YouTube TCP window'),
                    _('Auto compares at least 10 connections per method. With 5 sustained transfers each it also compares the next 22 seconds. Gaps of 3 seconds can include player pauses. Manual mode skips the test.'),
                    methodLine, methods));
                tgt.appendChild(row(_('Retry at a sustained low rate'),
                    _('Auto samples connection counters independently of TCP window settings and uses available ACKs. On also queues ACKs. Only automatic IPv4 TCP policies allow a two-minute cache retry.'),
                    rateMode == 'off' ? _('Off.') : ff.kv.monitor === 'reduced' ? _('Monitoring reduced under load.')
                        : ff.kv.monitor === 'unavailable' ? _('Connection counters unavailable. ACK samples only when available.')
                        : rateMode == 'auto' ? _('Automatic.') : _('On.'),
                    tools.seg(this, rateMode, m => this.setItem('rate', m), true, [ 'auto', 'on', 'off' ])));
                let sy = (ff.kv.syn || '').split('|').map(x => +x || 0), synsw = ff.kv.synsw == 'on' ? 'on' : 'off';
                let synLine = synsw == 'off' ? _('Off: a connection that gets no answer waits until the player gives it up (about 5 seconds).')
                    : !ffon ? _('Waiting for the packet handler.')
                    : sy[2] ? _('It switched itself off until zapret2 restarts: %d silent connections refused and no device got data after one.').format(sy[0])
                    : _('On. Silent connections refused: %d; data came to the device within 4 seconds after one: %d times.').format(sy[0], sy[1]);
                tgt.appendChild(row(_('Quick end of a silent connection'), _('A part of the quick end. Some connections to the video servers filtered by address get no answer at all (it depends on the source port and the server): the player waits about 5 seconds, gives the request up and repeats it on a new connection, which usually answers. When on, the watcher refuses such a connection for the device after 0.35 seconds without an answer (an answer normally comes in 0.05), so the repeat starts in 1-2 seconds. Only these servers; it switches itself off when 20 refusals brought no data after any of them. Switching it restarts zapret2.'),
                    synLine, pick('syn', synsw)));
                let ya = { }, yaBad = 0;
                (yatxt || '').split('\n').forEach(l => { let f = l.split('|'); if (f[0] == 'auto' || f[0] == 'last' || f[0] == 'running') ya[f[0]] = f[1]; else if (/^@(crit|warn)\|/.test(l)) yaBad++; });
                let yaOn = ya.auto != 'off';
                let yaLine = !yaOn ? _('Off.')
                    : ya.running ? _('On: it runs now.')
                    : ya.last ? _('On. The last one %s: %s.').format(new Date(+ya.last * 1000).toLocaleString(), yaBad ? _('%d findings need attention (the Diagnostics tab)').format(yaBad) : _('nothing that needs attention'))
                    : _('On: it runs a minute after zapret2 starts.');
                this.ytBox.appendChild(row(_('YouTube check after a restart'), _('A minute after zapret2 starts (a restart, a boot) the router runs the YouTube check of the Diagnostics tab by itself, once a day at most, when no strategy selection, Blockcheck or other YouTube check runs. It finds the servers the switches above act on; its findings are shown on the Diagnostics tab until a check of yours replaces them.'),
                    yaLine, tools.seg(this, yaOn ? 'on' : 'off', (m) => this.setAuto(m))));
                let all = [ ], seen = { };
                sc.devs.concat(ff.devs).forEach(d => { if (!seen[d.id]) { seen[d.id] = 1; all.push(d.id); } });
                let first = all.filter(e => active(e) || own(e, sc) || ffEx(e)), rest = all.filter(e => first.indexOf(e) < 0);
                let scTip = (e, d) => { let c = sc.cnt[e]; return [ d.why, c ? _('since the last change: %d new connections to the cache (%d carried data), %d to Google (%d carried data), %d refused').format(c[0] + c[1], c[2], c[3], c[4], c[5] + c[6]) : '' ].filter(x => x).join('\n') || _('no YouTube traffic since the last change'); };
                let scCell = (e) => {
                    let d = sc.devs.find(x => x.id == e) || { own: '-', mode: sc.def, st: 'on', why: '' };
                    let cur = d.own == '-' ? sc.def : d.own;
                    return E('td', { 'class': 'td', 'style': 'white-space: nowrap;' }, [
                        tools.seg(this, cur, (m) => this.setMode('skipcache', e, m == sc.def ? 'default' : m), true, [ 'auto', 'on', 'off' ]), ' ',
                        E('span', { 'title': scTip(e, d), 'style': 'cursor: help; font-size: .85em; color:' + (d.st == 'on' ? '#2ea256' : '#888') }, d.st == 'on' ? _('without cache') : _('with cache')) ]);
                };
                let mk = (label, fn, title) => { let b = E('button', { 'class': tools.BTN.neutral, 'title': title || '' }, label); b.onclick = ui.createHandlerFn(this, fn); return b; };
                let ffTip = (e) => { let f = ff.fdev[e]; return f && f[2] ? _('watched %d, ended %d, it came back after %d').format(f[2], f[0], f[1]) : ''; };
                let ffCell = (e) => E('td', { 'class': 'td', 'style': 'white-space: nowrap;' }, ffEx(e)
                    ? [ E('span', { 'style': 'color:#888; font-size: .85em', 'title': ffTip(e) }, _('excluded')), ' ', mk(_('Include'), () => this.setMode('fastfail', e, 'default')) ]
                    : [ mk(_('Exclude'), () => this.setMode('fastfail', e, 'off'), ffTip(e)) ]);
                let trow = (e) => E('tr', { 'class': 'tr' }, [
                    E('td', { 'class': 'td' }, [ E('b', { }, this.devName(e)), ' ', E('span', { 'style': 'color:#888; font-size: .85em' }, e) ]),
                    scCell(e), ffCell(e) ]);
                let head = E('tr', { 'class': 'tr table-titles' }, [ E('th', { 'class': 'th' }, _('Device')), E('th', { 'class': 'th' }, _('Provider\'s cache')), E('th', { 'class': 'th' }, _('Quick end')) ]);
                let body = [ E('p', { 'class': 'cbi-section-descr' }, _('The cache decides by itself per device; put a device on or off here only when you want it so ("Auto" gives it back). An excluded device is not watched by the quick end.')),
                    E('table', { 'class': 'table' }, [ head ].concat(first.length ? first.map(trow) : [ E('tr', { 'class': 'tr' }, E('td', { 'class': 'td', 'colspan': 3, 'style': 'color:#888' }, _('No device has watched YouTube yet.'))) ])) ];
                if (rest.length)
                    body.push(this.fold('ytrest', false, _('Other devices (%d): no YouTube traffic').format(rest.length), E('table', { 'class': 'table' }, [ head.cloneNode ? head.cloneNode(true) : head ].concat(rest.map(trow)))));
                this.ytBox.appendChild(this.fold('ytdev', false, _('By hand, per device'), body));
            },

            setMode: async function(what, entry, mode)
            {
                let res = await L.resolveDefault(fs.exec(tools.diagPath, [ what, 'mode', entry, mode ]), null);
                if (!res || res.code != 0)
                    ui.addNotification(null, E('p', { }, ((res && (res.stdout || res.stderr)) || _('The router did not answer.')).trim()));
                return this.loadYT();
            },

            winTest: async function()
            {
                if (!confirm(_('zapret2 restarts to test the small window again (a few seconds without bypass for everybody). Go on?'))) return;
                let res = await L.resolveDefault(fs.exec(tools.diagPath, [ 'fastfail', 'wintest' ]), null);
                if (!res || res.code != 0)
                    ui.addNotification(null, E('p', { }, ((res && (res.stdout || res.stderr)) || _('The router did not answer.')).trim()));
                return this.loadYT();
            },

            setAuto: async function(mode)
            {
                let res = await L.resolveDefault(fs.exec(tools.diagPath, [ 'ytauto', mode ]), null);
                if (!res || res.code != 0)
                    ui.addNotification(null, E('p', { }, ((res && (res.stdout || res.stderr)) || _('The router did not answer.')).trim()));
                return this.loadYT();
            },

            setItem: async function(item, mode)
            {
                let rs = ((item == 'win' || item == 'syn' || item == 'method' || item == 'rate') && /^ff\|on$/m.test(this.lastFF || '')) || (item == 'watcher');
                if (rs && !confirm(_('zapret2 may restart now (a few seconds without bypass for everybody). Go on?'))) return;
                let res = await L.resolveDefault(fs.exec(tools.diagPath, (item == 'method' || item == 'rate') ? [ 'fastfail', item, mode ] : [ 'fastfail', 'item', item, mode ]), null);
                if (!res || res.code != 0)
                    ui.addNotification(null, E('p', { }, ((res && (res.stdout || res.stderr)) || _('The router did not answer.')).trim()));
                return this.loadYT();
            },

            fold: function(key, open, summary, content)
            {
                return tools.fold(summary, content, open, this._open = this._open || { }, key);
            },

            render: function(data)
            {
                let node = this.renderPage(data);
                this.showYT(data.sc, data.ff, data.ya);
                tools.onShow(this.ytBox, () => this.loadYT());
                return node;
            },

            // Read only short UMP control responses. A short HTTP 200 on its
            // own is not proof of rejection. Ignore truncated or unknown frames.
            streamRejected: function(content)
            {
                if (!content || content.encoding !== 'base64' || typeof content.text !== 'string' ||
                    content.text.length > 16384) return false;
                let data;
                try { data = atob(content.text); } catch (_) { return false; }
                let pos = 0;
                const read = () => {
                    let b = data.charCodeAt(pos++);
                    if (b < 128) return b;
                    if (b < 192) return (b & 63) + 64 * data.charCodeAt(pos++);
                    return NaN;
                };
                while (pos < data.length) {
                    const type = read(), size = read();
                    if (!Number.isFinite(type + size) || pos + size > data.length) return false;
                    if (type === 58 && size >= 2 && data.charCodeAt(pos) === 8 &&
                        data.charCodeAt(pos + 1) === 3) return true;
                    pos += size;
                }
                return false;
            },

            playbackReport: function(data)
            {
                const entries = data && data.log && data.log.entries;
                if (!Array.isArray(entries)) throw new Error();
                let slow = 0, longest = 0;
                const rates = [];
                let count = 0, rejected = 0, denied = 0, limited = 0, failed = 0, small = 0;
                for (const e of entries) {
                    if (!e || !e.request || !e.response || e.request.method === 'OPTIONS') continue;
                    let url;
                    try { url = new URL(e.request.url); } catch (_) { continue; }
                    if (url.protocol !== 'https:' || !/(^|\.)googlevideo\.com$/.test(url.hostname) ||
                        url.pathname !== '/videoplayback') continue;
                    const r = e.response, body = r.content;
                    count++;
                    const receive = e.timings && e.timings.receive;
                    if ((r.status === 200 || r.status === 206) && body && body.size > 0 &&
                        Number.isFinite(receive) && receive >= 5000) {
                        const bytes = r.bodySize > 0 ? r.bodySize : body.size;
                        if (bytes >= 1000000 && Number.isFinite(bytes))
                            rates.push(bytes * 8 / receive / 1000);
                        if (bytes * 1000 / receive < 131072) {
                            slow++;
                            longest = Math.max(longest, receive);
                        }
                    }
                    if (r.status === 403) denied++;
                    else if (r.status === 429) limited++;
                    else if (r.status === 0 || r.status >= 500) failed++;
                    else if (r.status === 200 && body) {
                        if (body.size > 0 && body.size <= 2048) small++;
                        if (this.streamRejected(body)) rejected++;
                    }
                }
                if (!count) return _('No Google video requests found in this HAR.');
                const summary = _('Requests %d · Small HTTP 200 responses %d · HTTP 403 %d · HTTP 429 %d · Failed or cancelled %d')
                    .format(count, small, denied, limited, failed);
                let advice = _('No confirmed client rejection. Small responses alone do not identify the cause. Check the buffer and request timing.');
                if (rejected) advice = _('YouTube rejected the player verification. Reload in a regular browser with JavaScript enabled. Check extensions and site data before changing TCP settings.');
                else if (limited) advice = _('YouTube limited requests. Pause retries and try later.');
                else if (denied) advice = _('YouTube denied some requests. Reload the video to refresh the session.');
                if (rates.length) {
                    const band = rates.filter(v => v >= 2 && v <= 5).sort((a,b) => a-b);
                    if (band.length >= 2 && band[band.length - 1] <= band[0] * 1.3)
                        advice += '\n' + _('Similar large transfers at 2–5 Mbps (%d). This alone does not identify the cause.').format(band.length);
                    rates.sort((a,b) => a - b);
                    const mid = Math.floor(rates.length / 2);
                    const median = (rates[mid] + rates[Math.floor((rates.length - 1) / 2)]) / 2;
                    advice += '\n' + _('Responses of at least 1 MB and 5 s (%d) · Median %s Mbps · Range %s–%s Mbps')
                        .format(rates.length, median.toFixed(2), rates[0].toFixed(2), rates[rates.length - 1].toFixed(2));
                }
                if (slow) advice += '\n' + _('Slow responses after headers (under 128 KiB/s for 5 s or longer) %d · Longest %d s').format(slow, Math.round(longest / 1000));
                return summary + '\n' + advice;
            },

            flowSnapshot: function(text)
            {
                const flows = new Map();
                for (const line of text.trim().split('\n')) {
                    const [proto, client, port, host, sent, received] = line.split(' ');
                    if (+received >= 65536 && +sent >= 0)
                        flows.set([proto,client,port,host].join(' '), { sent:+sent, received:+received, client, host });
                }
                return flows;
            },

            loadPanel: function()
            {
                const status = E('p', { role:'status', style:'white-space:pre-line' });
                const buttons = [];
                const read = async args => {
                    const res = await fs.exec(tools.diagPath, args);
                    if (res.code) throw new Error();
                    return (res.stdout || '').trim();
                };
                const pause = () => new Promise(resolve => setTimeout(resolve, 5000));
                const run = async mode => {
                    buttons.forEach(b => b.disabled = true);
                    status.textContent = _('Measuring…');
                    try {
                        if (mode === 'log') {
                            const rows = (await read(['ytlog'])).split('\n').map(l => l.split('|'));
                            const out = [], states = { pending:_('Trial started'), improved:_('Faster'),
                                ineffective:_('No clear improvement'), unmeasured:_('No comparable transfer') };
                            const paths = { google:'Google', relay:'Relay', cache:_('Direct cache') };
                            const speed = rate => (+rate * 8 / 1e6).toFixed(2) + ' Mbps';
                            const time = stamp => new Date(+stamp * 1000).toLocaleTimeString();
                            for (const r of rows) {
                                if (r[0] === 'monitor' && r[1] === 'off') out.push(_('Rate monitoring is off.'));
                                else if (r[0] === 'monitor' && r[2] !== '1') out.push(_('Connection byte counters are unavailable.'));
                                if (r[0] === 'trial') {
                                    out.push(time(r[1]) + ' · ' + r[2] + ' · ' + states[r[6]] + ' · ' +
                                        speed(r[4]) + (r[6] === 'pending' || r[6] === 'unmeasured' ? '' : ' → ' + speed(r[5])) +
                                        ' · ' + (r[8] === 'delivering' ? _('Relay sent data') : _('No recent relay data')) +
                                        (r[6] === 'pending' ? '' : ' · ' + _('Retry after %s').format(time(r[7]))));
                                }
                                if (r[0] === 'flow') out.push(time(r[1]) + ' · ' + r[2] + ' / ' + r[3] + ' → ' + r[4] +
                                    ' · ' + r[5].toUpperCase() + ' · ' + (paths[r[7]] || '—') + ' · ' + speed(r[6]) +
                                    (+r[8] ? ' · ' + _('Steady 2–5 Mbps') : '') + (+r[9] ? ' · ' + _('Quiet intervals: %d').format(+r[9]) : ''));
                            }
                            status.style.overflowWrap = 'anywhere';
                            status.style.maxHeight = '26em';
                            status.style.overflowY = 'auto';
                            status.textContent = out.join('\n') || _('No video flows with byte counters available.');
                            return;
                        }
                        if (mode === 'devices') {
                            const rows = await read(['ytdevices']);
                            status.style.overflowWrap = 'anywhere';
                            status.textContent = rows ? [_('Last sample by device address. UDP/443 may be QUIC. HTTP versions are not verified.'),
                                ...rows.split('\n').map(line => {
                                    const [ip, proto, count, rate, slow, gaps, age] = line.split('|');
                                    return ip + ' · ' + (proto == 'tcp' ? 'TCP' : 'UDP/443') + ' · ' +
                                        _('%s Mbps').format((rate / 125000).toFixed(2)) + ' · ' +
                                        _('Flows %s · slow %s · quiet intervals %s').format(count, slow, gaps) + ' · ' +
                                        _('%s s ago').format(age);
                                })].join('\n') : _('No video flows with byte counters available.');
                            return;
                        }
                        if (mode === 'quality') {
                            const rows = await read(['ytquality']);
                            status.textContent = rows ? rows.split('\n').map(s => {
                                const [host, proto, count, rate, low, parallel, stalls] = s.split(' ');
                                return host + ' · ' + proto.toUpperCase() + ' · ' +
                                    _('Median %s Mbps · low rate %s/%s · concurrent fast traffic %s · quiet intervals %s').format(
                                        (+rate * 8 / 1e6).toFixed(2), low, count, parallel, stalls);
                            }).join('\n') : _('No video flows with byte counters available.');
                            return;
                        }
                        if (mode === 'flows') {
                            const before = this.flowSnapshot(await read(['ytflows']));
                            const started = performance.now();
                            await pause();
                            const after = this.flowSnapshot(await read(['ytflows']));
                            const seconds = Math.max(0.001, (performance.now() - started) / 1000);
                            const hits = [];
                            for (const [key, a] of before) {
                                const b = after.get(key);
                                if (!b || b.sent <= a.sent || b.received < a.received) continue;
                                const rate = (b.received - a.received) / seconds / 1024;
                                hits.push(a.client + ' → ' + a.host + ' · ' + key.split(' ')[0].toUpperCase() +
                                    ' · ' + _('%s KiB/s · %s Mbps').format(rate.toFixed(1), (rate * 8192 / 1000000).toFixed(2)));
                            }
                            status.textContent = !before.size || !after.size ? _('No video flows with byte counters available.') :
                                _('Video flows with outgoing traffic over 5 s (%d)').format(hits.length) + '\n' + hits.join('\n');
                            return;
                        }
                        await read(['ytload', mode]);
                        for (let i = 0; i < 24 && status.isConnected; i++) {
                            await pause();
                            const [line, ...results] = (await read(['ytload','status'])).split('\n');
                            const [state, profile, bytes, good, bad, errors, last] = line.split(' ');
                            if (state === 'matrix') {
                                status.textContent = results.map((r, i) => {
                                    const [code, fresh, size, total, first, ip, rc] = r.split(' ');
                                    const mb = [1,5,10,15,25,25,15,10,5,1,1][i];
                                    const speed = +code === 206 && +total > +first ? (+size * 8 / (+total - +first) / 1e6).toFixed(2) : '—';
                                    return (fresh == '0' ? _('Reused') : _('New connection')) + ' · ' + (ip || '—') +
                                        ' · ' + (+size / 1e6).toFixed(2) + '/' + mb + ' MB · ' + speed + ' Mbps · TTFB ' +
                                        Math.round(+first * 1000) + ' ms · HTTP ' + code + ' · curl ' + (rc || '—') + (rc == 28 ? ' · ' + _('Timeout') : '');
                                }).join('\n') || _('Measurement unavailable. No strategy changes made.');
                                return;
                            }
                            if (state === 'running') continue;
                            if (state === 'pair') {
                                status.textContent = _('Same connection · 6 MB at %s Mbps · 15 MB at %s Mbps').format(profile, bytes);
                                if (good) status.textContent += '\n' + _('Received %s/15 MB · TTFB %s / %s ms').format((+good / 1e6).toFixed(2), errors, last) +
                                    (+bad === 28 ? ' · ' + _('Timeout') : '');
                                if (+profile >= 12 && +bytes < +profile / 3)
                                    status.textContent += '\n' + _('Large responses were slower on this connection. The router cannot split HTTPS requests made by the player.');
                                return;
                            }
                            if (state === 'done') {
                                status.textContent = _('%s p · Target reached in %d/12 intervals · Under 64 KiB in %d · Total %d MB').format(profile, +good, +bad, Math.round(bytes / 1000000));
                                if (+errors) {
                                    const reason = { 6:'DNS', 7:'TCP', 28:_('Timeout'), 35:'TLS', 60:'TLS' };
                                    status.textContent += '\n' + _('Failed intervals %d · Last error %s (curl %d)').format(+errors, reason[last] || _('Transfer'), +last);
                                }
                                return;
                            }
                            if (state === 'http') {
                                status.textContent = _('Test request failed (HTTP %s)').format(profile);
                                return;
                            }
                            break;
                        }
                        throw new Error();
                    } catch (error) {
                        status.textContent = _('Measurement unavailable. No strategy changes made.');
                    } finally {
                        buttons.forEach(b => b.disabled = false);
                    }
                };
                const button = (label, mode) => {
                    const b = E('button', { type:'button', 'class':'cbi-button', click:() => run(mode) }, label);
                    buttons.push(b);
                    return b;
                };
                return E('div', {}, [
                    button(_('Check for pauses (5 s)'), 'flows'),
                    E('p', {}, _('One minute of video-only traffic using the active strategy. Synthetic targets, up to 90 or 188 MB.')),
                    button(_('1440p · 12 Mbps'), '1440'), ' ', button(_('4K · 25 Mbps'), '2160'), ' ',
                    button(_('Compare 6 and 15 MB on one connection'), 'pair'), ' ',
                    button(_('1–25 MB in both orders (up to 113 MB)'), 'matrix'), ' ',
                    button(_('Video servers · last hour'), 'quality'),
                    button(_('TCP and QUIC by device'), 'devices'), ' ', button(_('Connection log · last hour'), 'log'), status
                ]);
            },

            playbackPanel: function()
            {
                const label = _('Check video playback');
                const file = E('input', { type: 'file', accept: '.har,.json', 'aria-label': label, style: 'max-width:100%' });
                const result = E('p', { role: 'status', style: 'white-space:pre-line' });
                file.onchange = async () => {
                    const f = file.files[0];
                    if (!f) return;
                    file.disabled = true;
                    result.textContent = '';
                    try {
                        if (f.size > 32 * 1024 * 1024) throw new Error();
                        result.textContent = this.playbackReport(JSON.parse(await f.text()));
                    } catch (err) {
                        result.textContent = _('Choose a valid HAR file up to 32 MB.');
                    } finally {
                        file.value = '';
                        file.disabled = false;
                    }
                };
                return E('details', { 'class': 'cbi-section' }, [
                    E('summary', { style: 'cursor:pointer' }, label),
                    E('p', {}, _('In browser developer tools open Network, reproduce the stall and export a HAR with content. Select the file here. It stays in this browser. Do not share it as it may contain private data.')),
                    file, result, this.loadPanel(),
                ]);
            },

            renderPage: function(data)
            {
                this.ytBox = E('div', { });
                let btn_ytre = E('button', { 'class': tools.BTN.neutral }, _('Refresh'));
                btn_ytre.onclick = ui.createHandlerFn(this, () => this.loadYT());
                return E([
                    E('h2', { 'class': 'fade-in' }, [ tools.AppName + ' - ' + _('YouTube'), ' ',
                        tools.tip(_('The cache switch decides per device by itself (Auto); the quick end watches every device but the excluded ones. The numbers per device are in the tooltips and in the router\'s log (logread).')) ]),
                    E('div', { 'class': 'cbi-section fade-in' }, [
                        E('p', { 'class': 'cbi-section-descr' }, _('The servers these switches act on are found by the YouTube check on the Diagnostics tab.')),
                        this.ytBox,
                        tools.btnRow(btn_ytre),
                    ]),
                    this.playbackPanel(),
                ]);
            },

            handleSave: null,
            handleSaveApply: null,
            handleReset: null,
        };
    }
});
