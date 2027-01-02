'use strict';
'require fs';
'require ui';
'require baseclass';
'require view.zapret2.tools as tools';
'require view.zapret2.pins as pins';
'require view.zapret2.encrypted_dns as encryptedDNS';

const btn_style_action   = tools.BTN.action;
const btn_style_positive = tools.BTN.positive;
const btn_style_neutral  = tools.BTN.neutral;

const YT_PURPOSE = {
    page:    () => _('the site and its API'),
    thumbs:  () => _('video thumbnails'),
    avatars: () => _('channel pictures'),
    fonts:   () => _('fonts of the page'),
    static:  () => _('scripts and images of Google'),
    google:  () => _('a Google service the page calls'),
    ads:     () => _('ads'),
    app:     () => _('the YouTube apps (phone, TV)'),
    links:   () => _('short links'),
    ytstatic: () => _('static files of YouTube'),
    redirector: () => _('picks the video server for this address'),
    signin:  () => _('sign-in'),
};
const ytp = (k) => YT_PURPOSE[k] ? YT_PURPOSE[k]() : (k || '');
const ytcl = (c) => ({
    open: () => _('Without zapret2 it opens too: the provider does not block this name.'),
    name: () => _('Without zapret2 it does not open, under a neutral name at the same address it does: the provider blocks this name, a strategy opens it.'),
    addr: () => _('Without zapret2 it stays silent under any name: the provider filters this address, no strategy opens it for sure.'),
    loss: () => _('Without zapret2 its own name and a neutral one got through only now and then: connections to this address were being lost, the check cannot tell how it is blocked.'),
}[c] || (() => ''))();
const ytlist = (s) => (s || '').split(',').filter(Boolean).join(', ');
const ytdead = (v, c) => {
    if (c == 'open') return _('%s (%s): not one of %s handshakes through the current strategy - %s.').format(v[0], v[1], v[2], ytp(v[3])) + ' ' +
        _('Without zapret2 it opens: the current strategy breaks this host. Pick another strategy for the profile that covers it, or exclude the name from that profile.');
    if (c == 'name') return _('%s (%s): not one of %s handshakes through the current strategy - %s.').format(v[0], v[1], v[2], ytp(v[3])) + ' ' +
        _('Without zapret2 it does not open either, under a neutral name it does: the provider blocks this name and the current strategy does not open it. Check the profile that covers this name (Settings, NFQWS2_OPT) or its host list.');
    if (c == 'addr' || c == 'loss') return _('%s (%s): not one of %s handshakes through the current strategy - %s.').format(v[0], v[1], v[2], ytp(v[3])) + ' ' + ytcl(c);
    return _('%s (%s): not one of %s handshakes through the current strategy - %s. If the page or the player needs it, check the profile that covers this name (Settings, NFQWS2_OPT) or its host list.').format(v[0], v[1], v[2], ytp(v[3]));
};
const ytjoin = (a, b) => b ? a + ' ' + b : a;
const SC_BY = { check: () => _('the YouTube check'), autotune: () => _('a strategy selection'), blockcheck: () => _('Blockcheck') };
const scLine = (v, when) =>
    _('Measured by %s%s from the router: on the same videos at the same time the provider\'s cache answered %d of %d requests within 5 s, Google\'s servers %d of %d.')
        .format(SC_BY[v[6]] ? SC_BY[v[6]]() : (v[6] || ''), when ? ' (' + when + ')' : '', +v[0], +v[1], +v[2], +v[3]);
const HEALTH = {
    'glinet':         v => _('GL.iNet firmware %s: its own services manage the firewall, the DNS and the network acceleration; the checks below take that into account.').format(v[0] || ''),
    'conflict':       v => _('Another DPI bypass is running at the same time: %s. Two of them on the same traffic break each other: keep one.').format(v[0]),
    'clock':          v => _('The router clock is wrong (%s): TLS certificates fail to verify and the checks are not reliable.').format(v[0]),
    'notinstalled':   v => _('zapret2 is not installed: install it on the Service page.'),
    'nokmod':         v => _('The kernel cannot hand packets to zapret2: the package kmod-nft-queue is not installed (OpenWrt images do not have it). Without it nothing is bypassed and the strategy selection measures nothing.'),
    'stopped':        v => _('zapret2 is not running.'),
    'disabled':       v => _('nfqws2 is switched off in the settings (NFQWS2_ENABLE=0): nothing is bypassed.'),
    'notable':        v => _('nfqws2 runs but its firewall table (inet %s) is gone: no traffic reaches it. Something reloaded the firewall.').format(v[0]) +
                           (v[1] ? ' ' + _('The GL.iNet firmware does that when its settings are changed.') : ''),
    'norules':        v => _('The firewall table inet %s has no queue rules: no traffic reaches nfqws2.').format(v[0]),
    'nfqunknown': v => _('Could not verify individual packet queues.'),
    'nfqmissing': v => _('Queue %s (%s) has no listener.').format(...v),
    'nfqstats': v => _('Queue %s (%s) · Pending %s · Drops since binding, kernel %s, userspace %s').format(...v),
    'netload': v => _('CPU %s%% · SoftIRQ %s%% · Conntrack %s/%s · Monitoring %s').format(...v),
    'nfqshared': v => _('Queue %s is also referenced by %s. Check for conflicts.').format(...v),
    'nfqtest': v => _('Autotune rule still present for queue %s.').format(...v),
    'nobind':         v => _('One or more required packet queues have no listener.'),
    'running':        v => _('zapret2 is running, its firewall rules are in place.'),
    'offload-on':     v => _('Flow offloading is switched on in the firewall%s: offloaded connections go past zapret2, so sites open now and then. The fix switches it off in the firewall and lets zapret2 manage it (it keeps the first packets of every connection for itself).').format(v[0] == '1' ? ' (' + _('hardware') + ')' : ''),
    'offload-off':    v => _('Flow offloading is off in the firewall.'),
    'offload-zapret': v => _('Flow offloading is managed by zapret2 (FLOWOFFLOAD=%s).').format(v[0]),
    'accel':          v => _('%s is active: accelerated connections go past the firewall and past zapret2. Switch the network acceleration off.').format(v[0]) +
                           (v[1] ? ' ' + _('GL.iNet panel: Network - Network Acceleration.') : ''),
    'ipv6':           v => _('The router has global IPv6 addresses while zapret2 does not process IPv6 (DISABLE_IPV6=1): devices reach blocked sites over IPv6 without the bypass.'),
    'mem-low':        v => _('Low memory: nfqws2 takes %s MB, %s MB of %s MB are free; the host lists have %s entries. When memory runs out the kernel kills nfqws2: use smaller host lists.').format(v[0], v[1], v[2], v[3]),
    'mem-lists':      v => _('The host lists have %s entries: loaded into nfqws2 they take about %s MB of the %s MB this router has. Use smaller lists.').format(v[0], v[1], v[2]),
    'mem-ok':         v => _('Memory: nfqws2 takes %s MB, %s MB of %s MB are free; host lists: %s entries.').format(v[0], v[1], v[2], v[3]),
    'podkop-list':    v => _('Podkop answers the DNS of the router, yet it does not send these names of its own list through its proxy - they get their real addresses: %s. That happens when Podkop did not take its list at its last start. Restart Podkop; if it stays, check the list on the pages of Podkop.').format(v[0]),
    'dns-router':     v => _('The provider replaces DNS answers and the router passes them on (checked: %s): sites resolve to wrong addresses and no strategy helps. Use an encrypted resolver (DoH/DoT) on the router.').format(v[0]) +
                           (v[1] ? ' ' + _('GL.iNet panel: Network - DNS - Encrypted DNS.') : ''),
    'dns-isp':        v => _('The provider replaces plain DNS answers (checked: %s), the router does not use them%s. Devices with a plain DNS server set by hand (8.8.8.8) still get the wrong ones.').format(v[0], v[1] ? ' (' + v[1] + ')' : ''),
    'dns-ok':         v => _('Plain DNS answers match the encrypted ones: no DNS spoofing seen.'),
    'dpi': v => _('Possible block page: %s').format(v[0]),
    'http400': v => _('HTTPS reached, but the server rejected the root request (HTTP 400). Availability unknown: %s').format(v[0]),
    'ipblock': v => _('TCP connection failed. Check the route and destination: %s').format(v[0]),
    'dnsaddr': v => _('An alternate DNS address worked. Check DNS and routing: %s').format(v[0]),
    'freeze': v => _('Transfer stopped after the response began: %s').format(v[0]),
    'sitecause': v => _('Site checks need attention: %s').format(v[0]),
    'sites-ok':       v => _('%s of %s test sites open through the current strategy.').format(v[0], v[1]),
    'yt-svc':         v => ytjoin(_('%s (%s): opens through the current strategy, %s ms - %s.').format(v[0], v[1], v[2], ytp(v[3])), ytcl(v[4])),
    'yt-svc-bad':     v => ytjoin(_('%s (%s): only %s of %s handshakes through the current strategy - %s.').format(v[0], v[1], v[2], v[3], ytp(v[4])), ytcl(v[5])),
    'yt-svc-dead':    v => ytdead(v, v[4]),
    'yt-svc-nodns':   v => _('%s: the router DNS gives no address - %s.').format(v[0], ytp(v[1])),
    'yt-svc-sum':     v => [ _('%s of %s hosts of a YouTube session open through the current strategy every time.').format(v[0], v[1]),
                             v[2] ? _('The provider blocks them by name, the strategy opens them: %s.').format(ytlist(v[2])) : '',
                             v[3] ? _('Not blocked by the provider: %s.').format(ytlist(v[3])) : '',
                             v[4] ? _('Filtered by address, opened this time: %s.').format(ytlist(v[4])) : '',
                             v[5] ? _('Not told apart without zapret2: %s.').format(ytlist(v[5])) : '',
                             v[6] ? _('Reached through a proxy on the router (198.18.0.0/15, for example Podkop), not checked: %s.').format(ytlist(v[6])) : '',
                           ].filter(Boolean).join(' '),
    'yt-sc':          v => scLine(v, ''),
    'yt-sc-skip':     v => v[0] == 'stopped' ? _('The provider\'s cache was not measured against Google\'s servers: zapret2 is not running.')
                                             : _('The provider\'s cache was not measured against Google\'s servers: YouTube names no cache of the provider for this address.'),
    'yt-svc-proxy':   v => _('%s (%s): a stand-in address of a proxy on the router (198.18.0.0/15, for example Podkop): devices reach this name through that proxy, not through zapret2, so it is not checked here - %s.').format(v[0], v[1], ytp(v[2])),
    'yt-map-isp':     v => _('YouTube maps this address to the cache "%s" of your provider: the player asks its video servers first.').format(v[0]),
    'yt-map-google':  v => _('YouTube maps this address to its own servers ("%s"), not to a cache of the provider.').format(v[0]),
    'yt-noapi':       v => _('YouTube did not tell which video servers it gives this address (its player service did not answer): only the servers named below were checked.'),
    'yt-nonames':     v => _('YouTube did not tell which video servers it gives this address and none were named: nothing to check. Open a video, copy a server name (rr...googlevideo.com) from the browser network panel into the Domains field and run the check again.'),
    'yt-noraw':       v => _('The check "without zapret2" could not be set up (no nftables): servers blocked by name and servers filtered by address cannot be told apart.'),
    'yt-rawbad':      v => _('The check "without zapret2" does not work on this router: %s, a site nobody blocks, did not open that way. Servers blocked by name and servers filtered by address cannot be told apart here; the counts through zapret2 below are valid.').format(v[0]),
    'yt-rawok':       v => _('Control: without zapret2 a site nobody blocks (%s) opens %s times of %s - so a server that stays silent that way is really filtered.').format(v[0], v[1], v[2]),
    'yt-protocol': v => _('%s · HTTP 204 · First byte %s s · Total %s s').format(v[0] == 'quic' ? 'QUIC / HTTP/3' : 'TCP / TLS', v[1], v[2]),
    'yt-protocol-failed': v => _('%s · YouTube check failed (HTTP %s).').format(v[0] == 'quic' ? 'QUIC / HTTP/3' : 'TCP / TLS', v[1] || '—'),
    'yt-protocol-error': v => {
        const proto = v[0] == 'quic' ? 'QUIC / HTTP/3' : 'TCP / TLS';
        const reasons = { 6: _('DNS lookup failed'), 7: _('Connection failed'), 28: _('Request timed out'), 35: _('TLS handshake failed'), 60: _('Certificate check failed') };
        return proto + ' · ' + (reasons[v[1]] || _('Transport error')) + ' (curl ' + v[1] + ')';
    },
    'yt-no-h3': () => _('QUIC was not tested. No HTTP/3 client is available.'),
    'yt-front':       v => _('www.youtube.com opens through the current strategy (%s ms).').format(v[0]),
    'yt-front-bad':   v => _('www.youtube.com itself opens only %s times of %s through the current strategy: pick a strategy for the Google profile on the Autotune tab first.').format(v[0], v[1]),
    'yt-quic':        v => _('QUIC (HTTP/3) to YouTube works.'),
    'yt-quic-closed': v => _('QUIC (HTTP/3) to YouTube does not get through: a browser tries it first and falls back to TCP within a fraction of a second - not what makes a video wait.'),
    'yt-cache':       v => _('%s is a video server of your provider (its YouTube cache) and opens (%s ms). A video that is not in the cache yet gets no answer from it within the 5 seconds a player waits, then the player goes to a Google server: that wait is the server, no strategy changes it.').format(v[0], v[1]),
    'yt-cache-bad':   v => _('%s, a video server of your provider, opens only %s times of %s through the current strategy: the Google profile does not cover it or its strategy does not work - see the Autotune tab.').format(v[0], v[1], v[2]),
    'yt-open':        v => _('%s opens without zapret2: not blocked.').format(v[0]),
    'yt-name':        v => _('%s is blocked by name only and opens through the current strategy (%s ms).').format(v[0], v[1]),
    'yt-name-bad':    v => _('%s is blocked by name and opens only %s times of %s through the current strategy: pick another one for the Google profile on the Autotune tab.').format(v[0], v[1], v[2]),
    'yt-addr-ok':     v => _('%s is filtered by address (silent even under a name nobody blocks), yet all %s connections got through just now. That changes from minute to minute.').format(v[0], v[2]),
    'yt-addr':        v => _('%s is filtered by address, not by name: %s of %s connections got through. On such servers every strategy gets through only now and then (about 6 of 10 at best in our measurements), and each failure costs a player about 5 seconds: videos that land there start late or fail. A strategy cannot fix it; the Autotune tab compares the candidates side by side on these servers.').format(v[0], v[1], v[2]),
    'yt-addr-dead':   v => _('%s is filtered by address and none of %s connections got through: videos that land on it will not start until the filter lets up or YouTube gives another server.').format(v[0], v[1]),
};
const FIXES = {
    'start':   () => _('Start'),
    'restart': () => _('Restart zapret2'),
    'offload': () => _('Fix'),
    'pin':     () => _('Pin a working address'),
    'kmod':    () => _('Install kmod-nft-queue'),
    'ipv6':    () => _('Enable IPv6'),
    'podkop':  () => _('Restart Podkop'),
    'dns-encrypted': () => _('Choose and configure a working encrypted DNS server'),
};
const LEVEL = {
    ok:   { mark: '✓', color: '#2ea256' },
    info: { mark: 'i', color: '#3b78c4' },
    warn: { mark: '!', color: '#c77700' },
    crit: { mark: '✗', color: '#c00' },
};
const KINDS = {
    'health':  () => _('Health'),
    'sites':   () => _('Sites'),
    'dns':     () => _('DNS'),
    'youtube': () => _('YouTube'),
    'tcp1620': () => _('TCP 16-20'),
};

const SCHEDULES = [
    [ '17 * * * *',   () => _('every hour') ],
    [ '17 */6 * * *', () => _('every 6 hours') ],
    [ '17 5 * * *',   () => _('once a day') ],
];

return baseclass.extend({
    healthText: function(f) { return HEALTH[f[1]] ? HEALTH[f[1]](f.slice(3)) : f.slice(1).join(' '); },
    fixLabel: function(id) { return FIXES[id] ? FIXES[id]() : null; },

    viewDef: function()
    {
        return {
            load: function()
            {
                return tools.baseLoad(this, (data) => {
                    tools.load_feat_env();
                    return Promise.all([
                        tools.loadPrefs('diagnostics'),
                        L.resolveDefault(fs.exec(tools.diagPath, [ 'watch-status' ]), null),
                        L.resolveDefault(fs.exec(tools.diagPath, [ 'pin', 'status' ]), null),
                        L.resolveDefault(fs.exec(tools.diagPath, [ 'last' ]), null),
                    ]).then(([ prefs, watch, pin, ya ]) => {
                        data.pin = (pin && pin.stdout) || '';
                        data.last = (ya && ya.stdout) || '';
                        data.prefs = prefs;
                        data.watch = (watch && watch.code == 0) ? watch.stdout : '';
                        return data;
                    });
                });
            },

            appendLog: function(msg, end = '\n')
            {
                this.logArea.value += msg + end;
                this.logArea.scrollTop = this.logArea.scrollHeight;
            },

            setBusy: function(busy)
            {
                [ this.btn_health, this.btn_sites, this.btn_dns, this.btn_tcp, this.btn_yt, this.btn_wnow ].forEach(b => b.disabled = busy);
                this.healthBox.querySelectorAll('button').forEach(b => b.disabled = busy);
                if (this.btn_export) this.btn_export.disabled = busy;
                if (this.btn_dns_settings) this.btn_dns_settings.disabled = busy;
            },

            getDomains: function(el)
            {
                let v = (el || this.domainInput).value.trim().replace(/[\s;,]+/g, ',').replace(/^,+|,+$/g, '');
                if (v && !/^[A-Za-z0-9.,-]+$/.test(v)) {
                    ui.addNotification(null, E('p', _('Domains may contain only letters, digits, dots and dashes')));
                    return null;
                }
                return v;
            },

            showHealth: function(txt)
            {
                let rows = (txt || '').split('\n').filter(l => l.startsWith('@')).map(l => l.substring(1).split('|'));
                while (this.healthBox.firstChild) this.healthBox.removeChild(this.healthBox.firstChild);
                if (!rows.length) return;
                let order = { crit: 0, warn: 1, info: 2, ok: 3 };
                rows.sort((a, b) => (order[a[0]] ?? 9) - (order[b[0]] ?? 9));
                let line = (f) => {
                    let lv = LEVEL[f[0]] || LEVEL.info;
                    let text = HEALTH[f[1]] ? HEALTH[f[1]](f.slice(3)) : f.slice(1).join(' ');
                    let fix = FIXES[f[2]] ? E('button', {
                        'class': f[2] == 'dns-encrypted' ? btn_style_neutral : btn_style_positive, 'style': 'margin-left: 0.6em;',
                        'click': ui.createHandlerFn(this, () => this.fix(f[2])),
                    }, FIXES[f[2]]()) : '';
                    return E('div', { 'style': 'display: flex; align-items: flex-start; gap: 0.6em; padding: 0.35em 0;' }, [
                        E('span', { 'style': 'flex: 0 0 1.4em; text-align: center; font-weight: bold; color: ' + lv.color }, lv.mark),
                        E('span', { 'style': 'flex: 1 1 auto;' + (f[0] == 'crit' || f[0] == 'warn' ? ' font-weight: bold;' : '') }, [ text, fix ]),
                    ]);
                };
                let bad = rows.filter(f => f[0] == 'crit' || f[0] == 'warn'), fine = rows.filter(f => f[0] != 'crit' && f[0] != 'warn');
                if (!bad.length)
                    this.healthBox.appendChild(E('div', { 'style': 'padding: .35em 0; color:#2ea256; font-weight: bold' }, _('Nothing that needs attention.')));
                bad.forEach(f => this.healthBox.appendChild(line(f)));
                if (fine.length)
                    this.healthBox.appendChild(this.fold('healthok', false, _('Fine and for information: %d').format(fine.length), fine.map(line)));
            },

            showDnsChoice: function(log)
            {
                const box = this.dnsChoice;
                if (!box) return;
                while (box.firstChild) box.removeChild(box.firstChild);
                box.hidden = true;
                const line = (log || '').split('\n').find(s => s.startsWith('GL-DNS|'));
                if (!line) return;
                const [, good, ms, total, proto, provider, profile, url, ip] = line.split('|');
                if (good == 'failed' || good == 'unavailable') {
                    box.appendChild(E('p', {}, good == 'failed' ?
                        _('No firmware DNS preset returned enough valid answers. Keep your current settings and retry.') :
                        _('No compatible DNS presets were found in this GL.iNet firmware.')));
                } else {
                    if (!['dot', 'doh'].includes(proto) || !url || !ip || !provider || !profile ||
                        ![good, ms, total].every(x => /^\d+$/.test(x)) || +good < 2 || +good > +total) return;
                    const transport = proto == 'dot' ? 'DoT' : 'DoH';
                    box.appendChild(E('strong', {}, _('Recommended before strategy selection')));
                    box.appendChild(E('div', {}, [ transport + ' · ' + provider + ' / ' + profile, ' · ',
                        _('%s/%s valid DNS answers, %s ms on average').format(good, total, ms) ]));
                    box.appendChild(E('code', { style: 'overflow-wrap:anywhere' }, url + '  (' + ip + ')'));
                    box.appendChild(E('div', {}, _('GL.iNet panel: Network → DNS → Encrypted DNS (DNS over HTTPS or TLS).')));
                    box.appendChild(E('div', {}, _('Select this preset and repeat the DNS check before scanning. No settings were changed.')));
                }
                box.hidden = false;
            },

            run: async function(mode, extra)
            {
                let args = [ tools.diagPath, mode ].concat(extra || [ ]);
                if (mode == 'sites' || mode == 'dns' || mode == 'youtube') {
                    let d = this.getDomains();
                    if (d === null) return;
                    if (d) args.push(d);
                }
                this.setBusy(true);
                this.showDnsChoice('');
                this.logArea.value = '';
                if (mode == 'health' || mode == 'youtube') {
                    this.showHealth('');
                    this.healthBox.appendChild(E('em', { 'class': 'spinning' }, _('Running, this takes up to a minute...')));
                }
                if (this.logFold && mode != 'health' && mode != 'youtube' && mode != 'fix') this.logFold.setAttribute('open', '');
                this.appendLog(_('Running, this takes up to a minute...'));
                return tools.execAndRead({
                    cmd: args,
                    log: tools.diagLogFN,
                    logArea: this.logArea,
                    callback: (rc, txt) => {
                        this.setBusy(false);
                        if (rc != 0) {
                            this.appendLog(txt && txt.startsWith('ERROR') ? txt : 'ERROR: code ' + rc);
                        }
                        if (mode == 'dns' && rc == 0) this.showDnsChoice(this.logArea.value);
                        if (mode == 'health' || mode == 'youtube') this.showHealth(this.logArea.value);
                        if (mode == 'youtube' || mode == 'sites') this.pin.load();
                        if (mode != 'fix') this.loadLast();
                        if (mode == 'fix') { this.pin.load(); return this.run('health'); }
                        if (mode == 'watch') return this.loadWatch();
                    },
                    ctx: this,
                });
            },

            fix: function(id)
            {
                if (id == 'dns-encrypted') return encryptedDNS.open(() => this.run('health'));
                return this.run('fix', [ id ]);
            },

            showLast: function(txt, findings)
            {
                let lines = (txt || '').split('\n').map(l => l.split('|'));
                let kinds = lines.filter(f => f[0] == 'kind' && KINDS[f[1]]);
                let find = lines.find(f => f[0] == 'find');
                while (this.lastRow.firstChild) this.lastRow.removeChild(this.lastRow.firstChild);
                if (kinds.length) {
                    this.lastRow.appendChild(E('span', { 'style': 'color:#888' }, _('Last results:')));
                    kinds.forEach(f => {
                        let b = E('button', { 'class': btn_style_neutral, 'title': new Date(+f[2] * 1000).toLocaleString() },
                            KINDS[f[1]]() + ' · ' + new Date(+f[2] * 1000).toLocaleTimeString([ ], { hour: '2-digit', minute: '2-digit' }));
                        b.onclick = ui.createHandlerFn(this, () => this.openLast(f[1], +f[2]));
                        this.lastRow.appendChild(b);
                    });
                }
                if (!findings || !find || this.healthBox.firstChild) return;
                let found = (txt || '').split('\n').filter(l => l.startsWith('F@')).map(l => l.substring(1));
                if (!found.length) return;
                this.showHealth(found.join('\n'));
                this.stamp(find[1], +find[2]);
            },

            stamp: function(kind, when)
            {
                this.healthBox.insertBefore(E('div', { 'style': 'color:#888; padding: .2em 0' },
                    _('%s, %s:').format(KINDS[kind](), new Date(when * 1000).toLocaleString())), this.healthBox.firstChild);
            },

            openLast: function(kind, when)
            {
                return L.resolveDefault(fs.exec(tools.diagPath, [ 'last', kind ]), null).then(res => {
                    let txt = (res && res.stdout) || '';
                    this.showDnsChoice(kind == 'dns' ? txt : '');
                    this.logArea.value = txt;
                    this.logArea.scrollTop = 0;
                    if (kind == 'health' || kind == 'youtube') {
                        this.showHealth(txt);
                        this.stamp(kind, when);
                    } else if (this.logFold) {
                        this.logFold.setAttribute('open', '');
                    }
                });
            },

            loadLast: function()
            {
                return L.resolveDefault(fs.exec(tools.diagPath, [ 'last' ]), null).then(res => this.showLast((res && res.stdout) || '', false));
            },

            exportReport: async function()
            {
                const kinds = [ 'health', 'sites', 'dns', 'youtube', 'tcp1620' ];
                this.btn_export.disabled = true;
                let checks, load;
                try {
                    checks = await Promise.all(kinds.map(async kind => {
                        const res = await L.resolveDefault(fs.exec(tools.diagPath, [ 'last', kind ]), null);
                        const lines = ((res && res.stdout) || '').split('\n');
                        const check = { kind, available: !!(res && res.code == 0 && lines.some(line => line.trim())), timestamp: null, findings: [] };

                        lines.forEach(line => {
                            const finding = line.replace(/^F@/, '@');
                            const fields = finding.startsWith('@') ? finding.substring(1).split('|') : line.split('|');
                            if (fields[0] == 'kind' && fields[1] == kind && /^\d+$/.test(fields[2] || ''))
                                check.timestamp = +fields[2];
                            if (!finding.startsWith('@') || !/^(crit|warn|info|ok)$/.test(fields[0] || '') || !/^[a-z0-9_-]+$/i.test(fields[1] || ''))
                                return;

                            check.findings.push({ severity: fields[0], code: fields[1] });
                        });

                        return check;
                    }));

                    const res = await L.resolveDefault(fs.exec(tools.diagPath, [ 'load' ]), null);
                    const values = {};
                    ((res && res.stdout) || '').split('\n').forEach(line => {
                        const fields = line.split('|');
                        if (fields[0] == 'cpu' && fields.slice(1, 3).every(v => /^\d+$/.test(v)))
                            values.cpu = { percent: +fields[1], cores: +fields[2] };
                        else if (fields[0] == 'load' && fields.slice(1, 4).every(v => /^\d+(\.\d+)?$/.test(v)))
                            values.load_average = fields.slice(1, 4).map(Number);
                        else if (fields[0] == 'mem' && fields.slice(1, 3).every(v => /^\d+$/.test(v)))
                            values.memory_mb = { total: +fields[1], free: +fields[2] };
                        else if (fields[0] == 'ct' && fields.slice(1, 3).every(v => /^\d+$/.test(v)))
                            values.connections = { current: +fields[1], limit: +fields[2] };
                        else if (fields[0] == 'nfq' && fields.slice(2, 4).every(v => /^\d+$/.test(v))) {
                            values.nfqws2 = values.nfqws2 || { processes: 0, memory_mb: 0, cpu_ticks: 0 };
                            values.nfqws2.processes++;
                            values.nfqws2.memory_mb += +fields[2];
                            values.nfqws2.cpu_ticks += +fields[3];
                        }
                    });
                    load = Object.keys(values).length ? values : null;
                }
                finally {
                    this.btn_export.disabled = false;
                }
                const report = {
                    schema: 1,
                    created_at: new Date().toISOString(),
                    router_load: load,
                    checks
                };
                const link = document.createElement('a');
                link.href = URL.createObjectURL(new Blob([ JSON.stringify(report, null, 2) ], { type: 'application/json' }));
                link.download = 'zapret2-diagnostics.json';
                link.click();
                setTimeout(() => URL.revokeObjectURL(link.href), 1000);
            },

            fold: function(key, open, summary, content)
            {
                return tools.fold(summary, content, open, this._open = this._open || { }, key);
            },

            loadLoad: function()
            {
                return L.resolveDefault(fs.exec(tools.diagPath, [ 'load' ]), null).then(res => {
                    let kv = { }, nfq = [ ];
                    ((res && res.stdout) || '').split('\n').forEach(l => { let f = l.split('|'); if (f[0] == 'nfq') nfq.push(f); else if (f[0]) kv[f[0]] = f.slice(1); });
                    let parts = [ ];
                    if (kv.cpu) parts.push(_('CPU %d %% (%d cores, load %s)').format(+kv.cpu[0], +kv.cpu[1], (kv.load || [ '-' ])[0]));
                    if (kv.mem) parts.push(_('memory: %d of %d MB free').format(+kv.mem[1], +kv.mem[0]));
                    if (kv.ct) parts.push(_('connections: %d of %d').format(+kv.ct[0], +kv.ct[1]));
                    if (nfq.length) parts.push(_('nfqws2: %d, %d MB, %d %% of one core').format(nfq.length, nfq.reduce((a, f) => a + (+f[2] || 0), 0), nfq.reduce((a, f) => a + (+f[3] || 0), 0)));
                    this.loadBox.textContent = parts.length ? _('Router: %s.').format(parts.join(' · ')) : '';
                });
            },

            showWatch: function(txt)
            {
                let lines = (txt || '').split('\n').filter(l => l);
                let cfg = (lines.find(l => l.startsWith('#cfg|')) || '#cfg|0|17 * * * *|').split('|');
                let st = lines.filter(l => l.startsWith('#state|')).map(l => l.substring(7).split('|'));
                let log = lines.filter(l => !l.startsWith('#'));
                let hist = lines.filter(l => l.startsWith('#hist|')).map(l => l.split('|'));
                if (!this.watchLoaded) {
                    this.watchLoaded = true;
                    this.w_enable.checked = cfg[1] == '1';
                    if (SCHEDULES.some(s => s[0] == cfg[2])) this.w_sched.value = cfg[2];
                    this.w_domains.value = (cfg[3] || '').replace(/,/g, '\n');
                }
                while (this.w_state.firstChild) this.w_state.removeChild(this.w_state.firstChild);
                if (st.length) {
                    let head = st[0], bad = st.slice(1).filter(f => f[1] != 'OK' && f[1] != 'PROXY' && f[1] != 'REJECTED');
                    const rejected = st.slice(1).filter(f => f[1] == 'REJECTED').map(f => f[0]);
                    if (rejected.length) this.w_state.appendChild(E('div', {}, _('HTTP 400. Availability unknown: %s').format(rejected.join(', '))));
                    let when = new Date(+head[0] * 1000).toLocaleString();
                    this.w_state.appendChild(E('div', { 'style': 'font-weight: bold; color: ' + (bad.length ? '#c00' : rejected.length ? 'inherit' : '#2ea256') },
                        bad.length ? _('Last check %s: %s of %s open. Not opening: %s').format(when, head[1], head[2], bad.map(f => f[0] + ' (' + f[1] + ')').join(', '))
                                   : rejected.length ? _('Checked %s: %d of %d sites open.').format(when, +head[1], +head[2])
                                   : _('Last check %s: all %s sites open.').format(when, head[2])));
                } else {
                    this.w_state.appendChild(E('div', {}, _('No check has run yet.')));
                }
                if (hist.length) {
                    let hv = hist.some(f => +f[6] > 0);
                    this.w_state.appendChild(E('table', { 'class': 'table', 'style': 'margin-top: 0.5em;' }, [ E('tr', { 'class': 'tr table-titles' }, [
                        E('th', { 'class': 'th' }, _('Day')), E('th', { 'class': 'th' }, _('Checks')),
                        E('th', { 'class': 'th', 'title': _('The fewest watched sites that opened in one check of that day') }, _('Sites open (worst check)')),
                        hv ? E('th', { 'class': 'th', 'title': _('Google video servers filtered by address, found by the YouTube check: connections that got through over the day, and the worst single check. When a player fails at some hours, this shows whether the filter of the provider moved then.') }, _('Video servers through')) : '',
                    ]) ].concat(hist.map(f => E('tr', { 'class': 'tr' }, [
                        E('td', { 'class': 'td' }, f[1]), E('td', { 'class': 'td' }, f[2]),
                        E('td', { 'class': 'td', 'style': +f[3] < +f[4] ? 'color:#c00' : '' }, f[3] + ' / ' + f[4]),
                        hv ? E('td', { 'class': 'td' }, +f[6] > 0 ? Math.round(+f[5] * 100 / +f[6]) + ' % (' + _('worst check %s %').format(f[7]) + ')' : '-') : '',
                    ])))));
                }
                if (log.length) {
                    this.w_state.appendChild(E('pre', { 'style': 'max-height: 12em; overflow: auto; margin-top: 0.5em;' }, log.reverse().join('\n')));
                }
            },

            loadWatch: function()
            {
                return L.resolveDefault(fs.exec(tools.diagPath, [ 'watch-status' ]), null).then(res => {
                    this.showWatch((res && res.code == 0) ? res.stdout : '');
                });
            },

            saveWatch: async function()
            {
                let d = this.getDomains(this.w_domains);
                if (d === null) return;
                let res = await fs.exec(tools.diagPath, [ 'watch-set', this.w_enable.checked ? '1' : '0', this.w_sched.value, d || '-' ]);
                if (res.code != 0) {
                    ui.addNotification(null, E('p', (res.stdout || res.stderr || 'ERROR').trim()));
                    return;
                }
                ui.addNotification(null, E('p', this.w_enable.checked ? _('The scheduled check is on.') : _('The scheduled check is off.')), 'info');
            },

            render: function(data)
            {
                let node = this.renderPage(data);
                if (node) {
                    tools.bindPrefs('diagnostics', data.prefs || { }, { domains: this.domainInput });
                    this.showWatch(data.watch);
                    this.pin.show(data.pin);
                    this.showLast(data.last, true);
                    this.loadLoad();
                }
                return node;
            },

            renderPage: function(data)
            {
                if (!data) {
                    return;
                }
                this.domainInput = E('input', {
                    'type': 'text',
                    'class': 'cbi-input-text',
                    'style': 'width: 100%;',
                    'placeholder': _('empty = built-in list (youtube, discord, x.com, instagram, rutracker, steam, ...)'),
                });
                let DESCR = {
                    health: _('what on this router keeps zapret2 from working: the service and its firewall rules, flow offloading and vendor network acceleration (GL.iNet too), IPv6, memory for the host lists, DNS spoofing by the provider, sites blocked by IP address.'),
                    sites: _('HTTPS to every domain, and the reason of a failure: IP block (no TCP connection), DPI (TLS stalls/resets), DNS (the router answer fails but the DoH one works), 16-20 KB freeze.'),
                    dns: _('router resolver vs plain 8.8.8.8 / 1.1.1.1 vs DoH: shows ISP DNS spoofing.'),
                    tcp: _('sends 64 KB to test hosts on Cloudflare, AWS, Akamai, Hetzner, OVH, ...; a freeze means the ISP cuts connections to that hosting after 16-20 KB (hyperion-cs/dpi-checkers list).'),
                    yt: _('checks every host a YouTube session connects to (the site, thumbnails, channel pictures, fonts, ads, sign-in, the hosts of the apps) at its address through zapret2 and without it, then asks YouTube which video servers it gives this address and tries each one the same way: blocked by name (a strategy opens it), filtered by address (opens only now and then with any strategy), or the cache of the provider. Server names typed into Domains are checked as well.'),
                };
                let btn = (cls, label, descr, mode) => { let b = E('button', { 'class': cls, 'title': descr }, label); b.onclick = ui.createHandlerFn(this, () => this.run(mode)); return b; };
                this.btn_health = btn(btn_style_positive, _('Health check'), DESCR.health, 'health');
                this.btn_sites = btn(btn_style_action, _('Sites check'), DESCR.sites, 'sites');
                this.btn_dns = btn(btn_style_action, _('DNS check'), DESCR.dns, 'dns');
                this.btn_dns_settings = E('button', { 'class': btn_style_neutral, 'click': () => encryptedDNS.open() }, _('Encrypted DNS'));
                this.btn_tcp = btn(btn_style_action, _('TCP 16-20 check'), DESCR.tcp, 'tcp1620');
                this.btn_yt = btn(btn_style_action, _('YouTube check'), DESCR.yt, 'youtube');
                this.btn_export = E('button', { 'class': btn_style_neutral }, _('Export anonymous report'));
                this.btn_export.onclick = ui.createHandlerFn(this, () => this.exportReport());
                this.dnsChoice = E('div', { hidden: true, 'class': 'cbi-section-descr', style: 'margin:.6em 0; padding:.45em .8em; border-left:3px solid #498bc2; line-height:1.6' });
                this.healthBox = E('div', { });
                this.loadBox = E('span', { });

                this.logArea = E('textarea', {
                    'readonly': true,
                    'style': 'width:100% !important; font-family: monospace;',
                    'rows': 18,
                    'wrap': 'off',
                });
                this.lastRow = tools.btnRow();
                this.logFold = this.fold('log', false, _('The log of the check'), [ this.logArea ]);

                this.pin = pins.block(this);

                this.w_enable = E('input', { 'type': 'checkbox' });
                this.w_sched = E('select', { 'class': 'cbi-input-select' }, SCHEDULES.map(s => E('option', { 'value': s[0] }, s[1]())));
                this.w_domains = E('textarea', { 'class': 'cbi-input-textarea', 'rows': 4, 'style': 'width: 100%; font-family: monospace;' });
                this.w_state = E('div', { });
                this.btn_wsave = E('button', { 'class': btn_style_positive }, _('Save'));
                this.btn_wsave.onclick = ui.createHandlerFn(this, () => this.saveWatch());
                this.btn_wnow = E('button', { 'class': btn_style_action }, _('Check now'));
                this.btn_wnow.onclick = ui.createHandlerFn(this, () => this.run('watch'));

                let field = function(title, descr, elems) {
                    return E('div', { 'class': 'cbi-value' }, [
                        E('label', { 'class': 'cbi-value-title' }, (typeof descr == 'string' && descr) ?
                            [ title, ' ', tools.tip(descr) ] : title),
                        E('div', { 'class': 'cbi-value-field' }, elems),
                    ]);
                };
                let wOn = /^#cfg\|1\|/m.test(data.watch || '');

                this.labPre = E('pre', { 'style': 'white-space: pre-wrap; max-height: 28em; overflow: auto; margin-top: .5em;' }, '');
                this.labPm = E('p', { }, '');
                let lb = (label, cls, fn) => { let b = E('button', { 'class': cls }, label); b.onclick = ui.createHandlerFn(this, fn); return b; };
                this.labFold = this.fold('ytlab', false, _('Test: methods for the servers filtered by address'), [
                    E('p', { 'class': 'cbi-section-descr' }, _('From the router itself, apart from the running zapret2 and from the devices: the strategy in use on 10 pairs (source port, server), then every pair that failed again from up to 3 other source ports, then the failed pairs once more. About 30 connections to the filtered video servers, 3 seconds apart, about 3 minutes; a streak of failures can make the provider stop answering that range for some tens of seconds, so YouTube may hesitate meanwhile. It changes nothing: it only reports.')),
                    this.labPm,
                    tools.btnRow(lb(_('Start the test'), tools.BTN.action, () => this.labRun('start')), lb(_('Show the result'), tools.BTN.neutral, () => this.labRun('status')), lb(_('Stop'), tools.BTN.negative, () => this.labRun('abort'))),
                    this.labPre ]);
                if (this.labFold.addEventListener) this.labFold.addEventListener('toggle', () => { if (this.labFold.open) this.labPairs(); });
                return E([
                    E('h2', { 'class': 'fade-in' }, [ tools.AppName + ' - ' + _('Diagnostics'), ' ',
                        tools.tip(_('The checks run on the router through the running zapret2 configuration. They do not change anything; a fix offered by the health check is applied only when its button is pressed.')) ]),
                    E('div', { 'class': 'cbi-section-descr fade-in', 'style': 'color:#888' }, [ this.loadBox, ' ',
                        E('a', { 'href': '#', 'click': ui.createHandlerFn(this, (ev) => { ev.preventDefault(); return this.loadLoad(); }) }, _('refresh')) ]),
                    E('div', { 'class': 'cbi-section fade-in' }, [
                        E('h3', { }, _('Checks')),
                        field(_('Domains'), _('Comma separated. Used by "Sites check" and "DNS check".'), [ this.domainInput ]),
                        field('', null, [ tools.btnRow(this.btn_health, this.btn_sites, this.btn_dns, this.btn_tcp, this.btn_yt, this.btn_export, this.btn_dns_settings),
                            this.fold('checks', false, _('What each check does'), E('div', { 'class': 'cbi-section-descr' }, [
                                E('b', _('Health check')), ': ', DESCR.health, E('br'),
                                E('b', _('Sites check')), ': ', DESCR.sites, E('br'),
                                E('b', _('DNS check')), ': ', DESCR.dns, E('br'),
                                E('b', _('TCP 16-20 check')), ': ', DESCR.tcp, E('br'),
                                E('b', _('YouTube check')), ': ', DESCR.yt ])) ]),
                        E('div', { 'style': 'margin-top: .5em' }, [ this.dnsChoice, this.healthBox, E('div', { 'style': 'margin: .4em 0' }, [ this.lastRow ]), this.logFold, this.labFold ]),
                    ]),
                    E('div', { 'class': 'cbi-section fade-in' }, [
                        E('h3', { }, _('Blocked addresses')),
                        this.pin.box,
                    ]),
                    E('div', { 'class': 'cbi-section fade-in' }, [
                        this.fold('watch', wOn, _('Scheduled check'), [
                            E('div', { 'class': 'cbi-section-descr' },
                                _('Looks at the sites below on a schedule, through the running zapret2, and writes down when one stops or starts opening - a provider changes its filters without notice. Nothing is switched automatically: the result is shown here and on the Service page.')),
                            field(E('label', [ this.w_enable, ' ', _('Check on a schedule') ]), null, [ this.w_sched ]),
                            field(_('Sites'), _('One domain per line, up to 24. Empty = www.youtube.com, discord.com, x.com, rutracker.org.'), [ this.w_domains ]),
                            field(_('Result'), null, [ this.w_state, tools.btnRow(this.btn_wsave, this.btn_wnow) ]),
                        ]),
                    ]),
                ]);
            },

            labPairs: async function()
            {
                let res = await L.resolveDefault(fs.exec(tools.diagPath, [ 'fastfail', 'status' ]), null);
                let l = ((res && res.stdout) || '').split('\n').filter(x => /^pairs\|/.test(x))[0] || '';
                let pm = l.split('|').slice(1).map(x => +x || 0);
                this.labPm.textContent = pm[1] ? _('Real connections of the devices to these servers since %s: %d pairs (source port, server) seen, %d answered, %d never answered (%d of %d SYNs went to them), %d answered only at times.').format(new Date(pm[0] * 1000).toLocaleString(), pm[1], pm[2], pm[3], pm[6], pm[5], pm[4]) : _('Real connections of the devices to these servers: none counted yet.');
            },

            labRun: async function(verb)
            {
                if (verb == 'start' && !confirm(_('About 30 test connections to the filtered video servers during about 3 minutes. Start?'))) return;
                if (verb != 'status') {
                    let r = await L.resolveDefault(fs.exec(tools.autotunePath, [ 'lab', verb ]), null);
                    if (!r || r.code != 0) ui.addNotification(null, E('p', { }, ((r && (r.stdout || r.stderr)) || _('The router did not answer.')).trim()));
                }
                let res = await L.resolveDefault(fs.exec(tools.autotunePath, [ 'lab', 'status', '60' ]), null);
                let lines = ((res && res.stdout) || '').split('\n');
                let st = lines.filter(l => /^state\|/.test(l)).map(l => l.split('|')[1])[0];
                let log = lines.filter(l => /^log\|/.test(l)).map(l => l.substring(4)).join('\n');
                if (this.labPre) this.labPre.textContent = (st == 'running' ? _('The test runs.') : _('The test does not run.')) + '\n' + (log || _('No result yet.'));
            },

            handleSave     : null,
            handleSaveApply: null,
            handleReset    : null,
        };
    },
});
