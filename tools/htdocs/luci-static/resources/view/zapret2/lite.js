'use strict';
'require baseclass';
'require fs';
'require ui';
'require view.zapret2.tools as tools';
'require view.zapret2.diagnost as diag';
'require view.zapret2.encrypted_dns as encryptedDNS';

const NAMES = {
    tls:    () => _('General TLS profile'),
    google: () => _('Google profile'),
    quic:   () => _('QUIC profile'),
    voice:  () => _('Discord voice'),
    vtls:   () => _('Discord voice gateway'),
};

const STAGES = {
    service: () => _('checking that zapret2 runs'),
    health:  () => _('checking the router'),
    update:  () => _('updating the strategy catalogs'),
    select:  () => _('measuring the strategies on the sites'),
    youtube: () => _('YouTube: everything automatic'),
    apply:   () => _('applying the best strategies'),
    verify:  () => _('checking the sites with the new strategies'),
    done:    () => _('done'),
    failed:  () => _('failed'),
    aborted: () => _('stopped'),
};

const NL = String.fromCharCode(10);

return baseclass.extend({
    viewDef: function()
    {
        return {
            POLL: new tools.POLLER({ }),

            load: function()
            {
                return tools.baseLoad(this, (data) => {
                    return L.resolveDefault(fs.exec(tools.litePath, [ 'status' ]), null).then(res => {
                        data.lite = (res && res.stdout) || '';
                        return data;
                    });
                });
            },

            clear: function(el) { while (el.firstChild) el.removeChild(el.firstChild); },

            show: function(txt)
            {
                const wasBusy = this.running || this.repairing;
                this.lastStatus = txt;
                let raw = (txt || '').split(NL).filter(l => l);
                let lines = raw.filter(l => l[0] != '@').map(l => l.split('|'));
                let get = k => lines.find(f => f[0] == k) || [ ];
                let running = get('run')[1] == 'running';
                let st = get('stage');
                this.running = running;
                this.btn_abort.disabled = !running || !!this.pendingAction;
                let when = st[2] ? new Date(+st[2] * 1000).toLocaleString() : '';
                let name = STAGES[st[1]] ? STAGES[st[1]]() : '';
                let detail = (st[1] == 'select' && st[3]) ? ' (' + st[3] + ')' : '';
                this.stateLine.textContent = running ? _('Running: %s').format(name + detail)
                    : st[1] ? _('%s: %s').format(when, name) : _('Not run yet.');
                this.stateLine.style.color = (st[1] == 'failed') ? '#c00' : '';

                let lm = get('lite'), off = lm[1] == 'off', changed = off ? (lm[3] || '').split(',').filter(x => x) : [ ];
                this.clear(this.modeBox);
                if (off)
                    this.modeBox.appendChild(E('div', { 'style': 'font-weight: bold; color: #c60' },
                        _('External changes since %s · %s. Other profiles are still available.').format(new Date(+lm[2] * 1000).toLocaleString(),
                            changed.map(x => NAMES[x] ? NAMES[x]() : x == 'youtube' ? _('the YouTube switches') : x).join(', '))));
                else if (lm[1] == 'on')
                    this.modeBox.appendChild(E('div', { 'style': 'color: #2ea256' }, _('Lite mode is on.')));

                const [, id, phase, detailText] = get('repair');
                this.repairing = !!this.pendingFix || phase == 'applying' || phase == 'checking';
                if (wasBusy && !running && !this.repairing && this.updateMonitor) this.updateMonitor();
                const busy = running || this.repairing || !!this.pendingAction;
                this.btn_start.disabled = busy;
                const current = this.pendingFix || id;
                const result = this.pendingFix ? 'applying' : phase;
                const progress = {
                    applying: _('Applying changes…'), checking: _('Checking the router again…'),
                    done: _('The check passed. The warning has cleared.'),
                    remains: _('The warning is still present. Try again or open Diagnostics.'),
                    failed: _('Could not apply the change.'), unchecked: _('Could not verify the change.'),
                };
                const feedback = () => {
                    const el = E('div', { 'class': 'z2-feedback', role: 'status', 'data-state': result });
                    el.textContent = (progress[result] || '') + (result == 'failed' && detailText ? ' ' + detailText : '');
                    return el;
                };
                this.clear(this.healthBox);
                let found = false;
                raw.filter(l => l[0] == '@').map(l => l.substring(1).split('|')).forEach(f => {
                    const fix = diag.fixLabel(f[2]);
                    const selected = current && f[2] == current;
                    if (selected) found = true;
                    const row = E('div', { 'class': 'z2-finding', 'data-level': f[0] });
                    const summary = E('div', { 'class': 'z2-finding-main' }, [ E('span', {}, diag.healthText(f)) ]);
                    if (fix && !(selected && this.repairing)) {
                        const button = E('button', { type: 'button', 'class': f[2] == 'dns-encrypted' ? tools.BTN.neutral : tools.BTN.positive,
                            click: ui.createHandlerFn(this, () => this.fix(f[2])) }, fix);
                        button.disabled = busy;
                        summary.appendChild(button);
                    }
                    row.appendChild(summary);
                    if (selected && result != 'done') row.appendChild(feedback());
                    this.healthBox.appendChild(row);
                });
                if (current && !found && progress[result])
                    this.healthBox.appendChild(E('div', { 'class': 'z2-finding', 'data-level': result },
                        [ E('strong', {}, diag.fixLabel(current) || ''), feedback() ]));

                this.clear(this.verifyBox);
                let v = get('verify');
                if (v.length) {
                    let bad = (v[4] || '').split(',').filter(d => /^[A-Za-z0-9.-]+$/.test(d));
                    const rejected = v[5] || '';
                    if (rejected) this.verifyBox.appendChild(E('div', {}, _('HTTP 400. Availability unknown: %s').format(rejected)));
                    this.verifyBox.appendChild(E('div', { 'style': 'font-weight: bold; color: ' + (rejected && !bad.length ? 'inherit' : bad.length ? '#c60' : '#2ea256') },
                        bad.length ? _('Checked %s: %d of %d sites open. Not opening: %s').format(new Date(+v[1] * 1000).toLocaleTimeString(), +v[2], +v[3], bad.join(', '))
                                   : rejected ? _('Checked %s: %d of %d sites open.').format(new Date(+v[1] * 1000).toLocaleTimeString(), +v[2], +v[3])
                                   : _('Checked %s: all %d sites open.').format(new Date(+v[1] * 1000).toLocaleTimeString(), +v[3])));
                }
                if (get('service')[1] == 'stopped' && !running)
                    this.verifyBox.appendChild(E('div', { 'style': 'color:#c00; font-weight: bold;' }, _('zapret2 is not running: the setup starts it.')));

                let profs = lines.filter(f => f[0] == 'profile');
                let any = profs.some(f => +f[3] > 0);
                const untested = new Set(lines.filter(f => f[0] == 'untested').map(f => f[1]));
                this.clear(this.resBox);
                if (any || untested.size) {
                    this.resBox.appendChild(tools.fold(_('What is in use'), [ E('table', { 'class': 'table' }, [
                        E('tr', { 'class': 'tr table-titles' }, [ E('th', { 'class': 'th' }, _('Profile')), E('th', { 'class': 'th' }, _('In use')), E('th', { 'class': 'th' }, _('Strategy')) ])
                    ].concat(profs.map(f => E('tr', { 'class': 'tr' }, [
                        E('td', { 'class': 'td' }, NAMES[f[1]] ? NAMES[f[1]]() : f[1]),
                        E('td', { 'class': 'td' }, changed.includes(f[1]) ? _('changed outside Lite mode') : +f[3] && !+f[2] ? _('No reliable selection') : +f[3] > 0 ? _('%d of %d that opened the sites').format(+f[2], +f[3]) : untested.has(f[1]) ? _('No measurements for this profile. Settings unchanged.') : _('nothing opened its sites: left as it was')),
                        E('td', { 'class': 'td', 'style': 'font-family: monospace; font-size: .85em; word-break: break-all;' }, f.slice(4).join('|')),
                    ])))) ], false, this._open = this._open || { }, 'res'));
                }
                const locked = p => changed.includes(p) || changed.includes('settings');
                const left = k => profs.some(f => k.includes(f[1]) && +f[3] > 0 && (+f[3] > 1 || !+f[2]));
                let has = k => profs.some(f => k.includes(f[1]));
                [ [ this.btn_yt, [ 'google' ] ], [ this.btn_quic, [ 'quic' ] ], [ this.btn_sites, [ 'tls' ] ], [ this.btn_dc, [ 'voice', 'vtls' ] ] ].forEach(x => {
                    x[0].disabled = busy || x[1].some(locked) || !left(x[1]);
                    x[0].title = x[1].some(locked) ? _('Resume this profile first.') : left(x[1]) ? '' : _('No alternative saved.');
                    x[0].style.display = has(x[1]) ? '' : 'none';
                });
                this.btn_back.disabled = busy || !get('rollback').length;
                this.btn_add.disabled = busy;
                this.moreBox.style.display = any || get('measured').length || get('stable').length || off ? '' : 'none';
                this.savedProfiles(profs, lines, locked, busy);
                if (st[1] == 'failed' && st[3]) this.stateLine.textContent += ' · ' + st.slice(3).join('|');
                let sites = (get('sites')[1] || '').split(',').filter(d => d);
                this.sitesLine.textContent = sites.length ? _('Added: %s').format(sites.join(', ')) : '';
            },

            savedProfiles: function(profs, lines, locked, busy)
            {
                const state = JSON.stringify([profs, busy, lines.filter(f => ['lite','measured','stable','limited'].includes(f[0]))]);
                if (this.panelState == state) return;
                this.panelState = state;
                this.clear(this.savedBox);
                const labels = {ok:_('OK'), partial:_('Partial'), stall:_('Unstable'), refused:_('Rejected'),
                    limited:_('Server rate limit'), ipv6:_('Check IPv6'), unknown:_('No data'), http:_('HTTP error')};
                for (const [, p, pos, total] of profs) {
                    if (!NAMES[p]) continue;
                    const paused = locked(p);
                    const row = E('details', { 'class':'z2-saved' }, [
                        E('summary', {}, NAMES[p]() + ' · ' + (+pos || '—') + ' / ' + total)
                    ]);
                    const buttons = [];
                    const add = (title, cmd, disabled, question) => {
                        const b = this.mk(title, tools.BTN.action, () => this.act([cmd, p], question));
                        b.disabled = busy || disabled;
                        buttons.push(b);
                    };
                    if (paused) add(_('Resume saved results'), 'resume', false, _('Keep the current settings and resume switching this profile?'));
                    const confirmChange = _('Change only this profile and restart zapret2?');
                    const one = paused || !+total || (+total == 1 && +pos == 1);
                    add(_('Previous'), 'prev', one, confirmChange);
                    add(_('Next'), 'next', one, confirmChange);
                    add(_('Save as stable'), 'save', paused || !+pos, _('Have you checked that this strategy works on your device?'));
                    if (lines.some(f => f[0]=='stable' && f[1]==p)) add(_('Restore stable'), 'stable', paused, confirmChange);
                    add(_('Recheck profile'), 'rescan', false, _('Measure this profile again and apply its best reliable result?'));
                    row.appendChild(tools.btnRow(...buttons));
                    if (lines.some(f => f[0]=='limited' && f[1]==p)) row.appendChild(E('p', {}, _('Server rate limit')));
                    const box = E('div', {});
                    row.appendChild(box);
                    row.open = this.openProfile == p;
                    const load = async () => {
                        if (busy || !+total || box.childNodes.length) return;
                        box.textContent = _('Working...');
                        const res = await L.resolveDefault(fs.exec(tools.litePath, ['choices',p]), null);
                        if (!res || res.code != 0) { box.textContent = _('The router did not answer.'); return; }
                        const rows = res.stdout.trim().split(NL).filter(Boolean).map(s => s.split('|'));
                        this.clear(box);
                        if (!rows.length) return;
                        const select = E('select', {'aria-label':NAMES[p](), 'class':'cbi-input-select'}, rows.map(f =>
                            E('option', {value:f[0]}, '#' + f[0] + ' · ' + (labels[f[1]] || f[1]) + ' · ' + f[2] + '/' + f[3])));
                        const note = E('div', {}), code = E('code', {});
                        const apply = this.mk(_('Apply selected'), tools.BTN.positive, () => this.act(['pick',p,select.value], confirmChange));
                        select.onchange = () => {
                            const f = rows[select.selectedIndex];
                            apply.disabled = paused || f[0] == pos;
                            code.textContent = f.slice(8).join('|');
                            note.textContent = [f[4] && 'IPv4 ' + labels[f[4]], f[5] && 'IPv6 ' + labels[f[5]],
                                f[6] && '60 s ' + labels[f[6]], f[7] && _('Video score') + ' ' + f[7]].filter(Boolean).join(' · ');
                        };
                        if (+pos && +pos <= rows.length) select.value = pos;
                        select.onchange();
                        box.appendChild(tools.btnRow(select, apply));
                        box.appendChild(note);
                        box.appendChild(code);
                    };
                    row.ontoggle = () => {
                        if (row.open) { this.openProfile = p; load(); }
                        else if (this.openProfile == p) this.openProfile = null;
                    };
                    this.savedBox.appendChild(row);
                    if (row.open) load();
                }
            },

            refresh: function()
            {
                return L.resolveDefault(fs.exec(tools.litePath, [ 'status' ]), null).then(res => {
                    if (res && res.code == 0 && res.stdout && !this.pendingFix) this.show(res.stdout);
                    if (tools.shown(this.logArea)) return this.fillLog();
                });
            },

            fillLog: function()
            {
                return L.resolveDefault(fs.exec(tools.litePath, [ 'log' ]), null).then(res => {
                    this.logArea.value = (res && res.stdout) || '';
                    this.logArea.scrollTop = this.logArea.scrollHeight;
                });
            },

            poll: function()
            {
                this.ticks = (this.ticks || 0) + 1;
                return this.refresh().then(() => { if (!this.running && !this.repairing && this.ticks > 8) this.POLL.stop(); });
            },

            act: function(args, question)
            {
                if (this.pendingAction || this.repairing || (question && !confirm(question))) return;
                this.pendingAction = args[0];
                this.actionStatus.dataset.state = 'applying';
                this.actionStatus.textContent = _('Working...');
                this.show(this.lastStatus);
                return L.resolveDefault(fs.exec(tools.litePath, args), null).then(res => {
                    let out = ((res && (res.stdout || res.stderr)) || '').trim();
                    if (res && res.code == 4 && ['next','prev'].includes(args[0])) out = _('No reliable alternative. Select a saved result manually or recheck this profile.');
                    if (/unrestricted TLS profile/.test(out)) out = _('The general TLS rule precedes Google and can intercept it. Check the profile order.');
                    if (/nfqws2 did not start/i.test(out)) out = _('nfqws2 did not start. Previous settings restored.');
                    if (/settings were NOT applied/i.test(out)) out = _('The settings failed validation. The previous strategy is still active.');
                    this.pendingAction = null;
                    const failed = !res || res.code != 0;
                    this.actionStatus.dataset.state = failed ? 'failed' : 'done';
                    this.actionStatus.textContent = failed ? out || _('The router did not answer.')
                        : ['pick','stable','prev','next'].includes(args[0]) ? _('Strategy applied.')
                        : args[0] == 'save' ? _('Stable strategy saved.')
                        : args[0] == 'resume' ? _('Saved results available again.')
                        : args[0] == 'rollback' ? _('Previous configuration restored.') : '';
                    this.show(this.lastStatus);
                    if (args[0] == 'add' && res && res.code == 0) this.siteInput.value = '';
                    this.ticks = 0;
                    this.POLL.start(500);
                    return this.refresh();
                });
            },

            fix: function(id)
            {
                if (this.running || this.repairing) return;
                const run = async () => {
                    if (this.pendingFix) return;
                    this.pendingFix = id;
                    this.actionStatus.textContent = '';
                    this.show(this.lastStatus);
                    const res = await L.resolveDefault(fs.exec(tools.litePath, ['repair', id]), null);
                    this.pendingFix = null;
                    if (!res || res.code != 0) {
                        this.show(this.lastStatus);
                        this.actionStatus.dataset.state = 'failed';
                        this.actionStatus.textContent = ((res && (res.stdout || res.stderr)) || _('The router did not answer.')).trim();
                        return;
                    }
                    this.ticks = 0;
                    this.POLL.start(500);
                    await this.refresh();
                };
                return id == 'dns-encrypted' ? encryptedDNS.open(run) : run();
            },

            historyPanel: function(mk)
            {
                const out = E('div', { role:'status', 'class':'z2-stats' });
                let serial = 0;
                const read = async (span, label) => {
                    const id = ++serial;
                    this.clear(out);
                    out.textContent = _('Checking…');
                    try {
                        const res = await fs.exec(tools.diagPath, ['devicehistory', String(span)]);
                        if (id != serial) return;
                        if (res.code) throw new Error();
                        out.textContent = label;
                        const lines = (res.stdout || '').trim().split('\n').filter(Boolean);
                        if (!lines.length) out.textContent += ' · ' + _('No recent samples');
                        for (const line of lines) {
                            const [ip, type, samples, rate, slow, gaps] = line.split('|');
                            const name = type == 'tg' ? 'Telegram' : 'YouTube ' + type.toUpperCase();
                            const result = type == 'tg' ? _('Errors %s').format(gaps) :
                                _('Slow flows %s · quiet intervals %s').format(slow, gaps);
                            out.appendChild(E('div', {}, [E('strong', {}, ip + ' · ' + name),
                                E('div', {}, _('Samples %s · mean %s Mbps').format(samples, (+rate / 125000).toFixed(2)) + ' · ' + result)]));
                        }
                    } catch (e) {
                        if (id == serial) out.textContent = _('The router did not answer.');
                    }
                };
                const buttons = [[15,_('15 minutes')],[60,_('1 hour')],[1440,_('24 hours')]]
                    .map(([n,label]) => mk(label, tools.BTN.action, () => read(n,label)));
                const panel = E('details', {}, [
                    E('summary', {}, _('Device history')),
                    E('p', {}, _('Five-minute intervals in RAM. Telegram rates cover active minutes. YouTube counts sampled flows.')),
                    tools.btnRow(...buttons), out
                ]);
                panel.addEventListener('toggle', () => { if (!panel.open) { serial++; this.clear(out); } });
                return panel;
            },

            monitor: function(mk)
            {
                const rows = E('div', { 'class':'z2-net', 'aria-live':'polite' });
                const stamp = E('small');
                const missing = _('No recent samples');
                const speed = rate => _('%s Mbps').format((rate / 125000).toFixed(2));
                const row = (title, state, detail, page) => {
                    const status = { good:_('OK'), warn:_('Check'), idle:_('No data'), off:_('Off') };
                    const link = E('a', { href:L.url('admin', 'services', 'zapret2', page) }, title);
                    rows.appendChild(E('div', { 'data-state':state }, [
                        link, E('strong', {}, status[state]), E('span', {}, detail)
                    ]));
                };
                let busy = false;
                const update = async () => {
                    if (busy) return;
                    busy = true;
                    button.disabled = true;
                    stamp.textContent = _('Checking…');
                    try {
                        const res = await fs.exec(tools.diagPath, ['monitor']);
                        if (res.code || !/^time\|\d+/.test(res.stdout)) throw new Error();
                        const data = res.stdout.trim().split('\n').map(l => l.split('|'));
                        const all = key => data.filter(r => r[0] == key);
                        const one = key => all(key)[0] || [];
                        this.clear(rows);
                        const [, zap, absent, total] = one('zap');
                        row('Zapret2', zap == 'ok' ? 'good' : zap == 'unknown' ? 'idle' : 'warn',
                            zap == 'stopped' ? _('Service stopped') : total > 0 ?
                                _('Queues connected %s/%s').format(total - absent, total) : _('Queue status unavailable'), 'service');
                        const video = all('video');
                        const visibility = one('visibility')[1];
                        const transports = ['tcp','udp'].map(proto => {
                            const items = video.filter(v => v[1] == proto);
                            return items.length ? (proto == 'tcp' ? 'TCP ' : 'UDP/443 ') +
                                speed(items.reduce((sum,v) => sum + +v[3], 0)) : '';
                        }).filter(Boolean);
                        const slow = video.reduce((sum,v) => sum + +v[4], 0);
                        const gaps = video.reduce((sum,v) => sum + +v[5], 0);
                        if (slow || gaps) transports.push(_('Slow flows %s · quiet intervals %s').format(slow, gaps));
                        if (video.length) transports.push(_('%s s ago').format(video[0][6]));
                        const warning = visibility == 'offload' ? _('Flow offloading may hide traffic') :
                            visibility ? _('Connection byte counters are disabled') : '';
                        if (warning) transports.push(warning);
                        row('YouTube', slow || gaps || visibility ? 'warn' : video.length ? 'good' : 'idle', transports.join(' · ') || missing, 'youtube');
                        const [, tg, rate] = one('tg');
                        row('Telegram', tg == 'off' ? 'off' : tg == 'ok' ? 'good' : 'warn',
                            tg == 'off' ? _('Off') : tg != 'ok' ? _('Check relay and rules') :
                            rate > 0 ? _('Media · %s').format(speed(rate)) : _('Relay running'), 'telegram');
                        const [, dns, ms, protocol, age] = one('dns');
                        if (dns) {
                            const stale = !(age >= 0 && age <= 300);
                            const label = { route:_('Check DNS routing'), down:_('DNS check failed'), plain:_('Plain DNS') };
                            row('DNS', stale ? 'idle' : dns == 'ok' || dns == 'plain' ? 'good' : 'warn',
                                dns == 'running' ? _('dnsmasq running · no probe') : ms ?
                                [label[dns] || protocol, ms + ' ms', _('%s s ago').format(age)].join(' · ') : missing, 'settings');
                        }
                        const [, pod] = one('pod');
                        if (pod) {
                            const keys = {mark:_('Mark overlap'), chain:_('Same hook and priority'), route:_('Check routing table'),
                                device:_('Shared device entries'), dns:_('Multiple DNS redirects')};
                            const risks = all('risk').map(r => keys[r[1]] + ' · ' + r[2]);
                            row('Podkop', risks.length ? 'warn' : pod == 'active' ? 'good' : 'idle',
                                risks.join(' · ') || (pod == 'active' ? _('No overlaps detected') : _('Podkop rules unavailable')), 'diagnost');
                        }
                        const [, load, cpu, soft, ct, max, seconds] = one('load');
                        const fresh = seconds >= 0 && seconds <= 150;
                        const sets = all('set');
                        const queues = all('queue');
                        const owners = {main:'Zapret2', youtube:'YouTube', test:_('Autotune'), other:_('Other')};
                        const lost = queues.some(q => q[2] != 'other' && q[2] != 'test' && +q[3]);
                        const pressure = lost || sets.some(s => !+s[3] || +s[2] >= .8 * s[3]);
                        const info = [fresh ? _('CPU %s%% · SoftIRQ %s%% · Conntrack %s/%s').format(cpu, soft, ct, max) : missing];
                        if (fresh && load == 'reduced') info.push(_('Monitoring reduced'));
                        if (sets.length) info.push(sets.map(s => s[1] + ' ' + s[2] + '/' + (+s[3] || '?')).join(' · '));
                        for (const [, id, group, drops, depth, age] of queues)
                            info.push(_('%s queue %s · depth %s · new drops %s · %s s ago').format(owners[group], id, depth, drops, age));
                        row(_('Router'), pressure || (fresh && load == 'reduced') ? 'warn' : fresh ? 'good' : 'idle', info.join(' · '), 'diagnost');
                        stamp.textContent = new Date(+one('time')[1] * 1000).toLocaleTimeString();
                    } catch (e) {
                        this.clear(rows);
                        stamp.textContent = _('The router did not answer.');
                    } finally { busy = false; button.disabled = false; }
                };
                const button = mk(_('Refresh monitor'), tools.BTN.action, update);
                this.updateMonitor = update;
                update();
                return E('div', { 'class':'cbi-section fade-in' }, [
                    tools.btnRow(E('strong', {}, _('Network monitor')), stamp, button), rows, this.historyPanel(mk)
                ]);
            },


            render: function(data)
            {
                if (!data) return;
                if (!document.getElementById('z2-lite-styles'))
                    document.head.appendChild(E('link', { id: 'z2-lite-styles', rel: 'stylesheet', href: L.resource('view/zapret2/styles.css') }));
                let mk = (label, cls, fn) => { let b = E('button', { 'class': cls }, label); b.onclick = ui.createHandlerFn(this, fn); return b; };
                this.mk = mk;
                this.savedBox = E('div', {});
                let q = _('The next strategy of the last run is put in for it and zapret2 restarts. Go on?');
                this.btn_start = mk(_('Set up the bypass'), tools.BTN.positive, () => this.act([ 'start' ],
                    _('zapret2 is started if it is not running, the router is checked, the strategies are measured on the sites (several minutes; the network keeps working), then the best ones are applied and zapret2 restarts once. Go on?')));
                this.btn_abort = mk(_('Abort'), tools.BTN.negative, () => this.act([ 'abort' ]));
                this.btn_yt = mk(_('YouTube · Google TLS'), tools.BTN.action, () => this.act([ 'next', 'google' ], q));
                this.btn_quic = mk(_('YouTube · QUIC'), tools.BTN.action, () => this.act([ 'next', 'quic' ], q));
                this.btn_sites = mk(_('Other sites'), tools.BTN.action, () => this.act([ 'next', 'sites' ], q));
                this.btn_dc = mk(_('Discord calls'), tools.BTN.action, () => this.act([ 'next', 'discord' ], q));
                this.btn_back = mk(_('Roll back'), tools.BTN.negative, () => this.act([ 'rollback' ], _('Return to the config that was in use before the last change? zapret2 restarts with it.')));
                this.siteInput = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': 'example.com', 'style': 'max-width: 18em;' });
                this.btn_add = mk(_('Add and check'), tools.BTN.action, () => {
                    let v = (this.siteInput.value || '').trim();
                    if (!v) return;
                    return this.act([ 'add', v ], _('The site is added to the ones the strategies are measured on and the general profile is measured again (several minutes). Go on?'));
                });
                this.stateLine = E('span', { 'style': 'font-weight: bold;' }, '');
                this.modeBox = E('div', { 'style': 'margin-top: .4em;' });
                this.healthBox = E('div', { 'class': 'z2-findings', 'aria-live': 'polite' });
                this.actionStatus = E('div', { 'class': 'z2-feedback', 'data-state': 'failed', role: 'status' });
                this.verifyBox = E('div', { 'style': 'margin-top: .6em;' });
                this.resBox = E('div', { 'style': 'margin-top: .6em;' });
                this.sitesLine = E('span', { 'style': 'color:#888' }, '');
                this.moreBox = E('div', { }, [
                    E('h3', { }, [ _('Something does not work'), ' ',
                        tools.tip(_('Switch between reliable results in a loop. Expand a profile to select any measured option manually. Roll back restores the whole previous configuration.')) ]),
                    tools.tip(_('For h2 try Google TLS. For h3 try QUIC. The QUIC profile is shared with other sites.')),
                    tools.btnRow(this.btn_yt, this.btn_quic, this.btn_sites, this.btn_dc, this.btn_back),
                    this.savedBox,
                    E('div', { 'style': 'margin-top: .8em;' }, [ tools.btnRow(E('span', { }, _('A site of mine does not open:')), this.siteInput, this.btn_add, this.sitesLine) ]),
                ]);
                this.logArea = E('textarea', { 'readonly': true, 'rows': 16, 'wrap': 'off', 'style': 'width:100% !important; font-family: monospace;' });
                let logFold = tools.fold(_('Log'), [ this.logArea ], false, this._open = this._open || { }, 'log');
                tools.onShow(this.logArea, () => this.fillLog());
                this.show(data.lite);
                this.POLL.init(L.bind(this.poll, this), 3000, this.btn_start);
                if (this.running || this.repairing) this.POLL.start(500);
                return E([
                    E('h2', { 'class': 'fade-in' }, tools.AppName + ' - ' + _('Lite mode')),
                    E('div', { 'class': 'cbi-section fade-in' }, [
                        E('p', { 'class': 'cbi-section-descr' }, [ _('One click sets the bypass up.'), ' ',
                            tools.tip(_('Lite expands the search for weak profiles. Google video tests can transfer up to 105 MB per round. YouTube and Telegram use automatic settings. Manual changes pause only the affected profile.')) ]),
                        tools.btnRow(this.btn_start, this.btn_abort, this.stateLine),
                        this.modeBox,
                        this.healthBox, this.actionStatus,
                        this.verifyBox,
                        this.resBox,
                    ]),
                    this.monitor(mk),
                    E('div', { 'class': 'cbi-section fade-in' }, [ this.moreBox ]),
                    E('div', { 'class': 'cbi-section fade-in' }, [ logFold ]),
                ]);
            },

            handleSave     : null,
            handleSaveApply: null,
            handleReset    : null,
        };
    },
});
