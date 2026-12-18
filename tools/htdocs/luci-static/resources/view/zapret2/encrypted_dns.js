'use strict';
'require baseclass';
'require fs';
'require ui';
'require view.zapret2.tools as tools';

const SCRIPT = '/usr/libexec/zapret2-luci/encrypted-dns.sh';
const PROVIDER_ORDER = {
    'Control D': 0, 'NextDNS': 1, 'Quad9': 2, 'CleanBrowsing': 3,
    'Cloudflare': 4, 'AdGuard': 5, 'Google': 6, 'OpenDNS': 7,
};

async function request(args) {
    const result = await fs.exec(SCRIPT, args);
    if (result.code != 0)
        throw new Error((result.stdout || result.stderr || _('The router did not answer.')).trim());
    return result.stdout || '';
}

function readStatus(output) {
    const state = {};
    for (const line of output.split('\n')) {
        const index = line.indexOf('=');
        if (index > 0) state[line.slice(0, index)] = line.slice(index + 1);
    }
    return state;
}

function field(label, input, id) {
    input.id = 'zapret-dns-' + id;
    return E('div', { 'class': 'cbi-value' }, [
        E('label', { 'class': 'cbi-value-title', 'for': input.id }, label),
        E('div', { 'class': 'cbi-value-field' }, [ input ]),
    ]);
}

function option(value, label) {
    const el = E('option', { 'value': value });
    el.textContent = label;
    return el;
}

function providerName(name) {
    if (name == 'Google') return 'Google DNS';
    if (name == 'AdGuard') return 'AdGuard DNS';
    if (name == 'Custom') return _('Manual entry');
    return name;
}

function validIPv4(value) {
    const octets = value.split('.');
    return octets.length == 4 && octets.every(o => /^(0|[1-9][0-9]{0,2})$/.test(o) && +o <= 255);
}

function validIP(value) {
    if (!value.includes(':')) return validIPv4(value);
    if (!/^[0-9a-f:]+$/i.test(value)) return false;
    try { return !!new URL('http://[' + value + ']/').hostname; } catch (_) { return false; }
}

function validEndpoint(endpoint, doh) {
    if (endpoint.length > 2048 || /[\s|#\\{}\[\]]/.test(endpoint)) return false;
    const match = doh ? /^https:\/\/([^/?]+)([/?].*)?$/.exec(endpoint) : /^(?:tls:\/\/)?([^/?]+)$/.exec(endpoint);
    if (!match || (match[2] && /%(?![0-9a-f]{2})|["<>^\x60]/i.test(match[2]))) return false;
    const authority = /^([a-z0-9.-]+)(?::([1-9]\d{0,4}))?$/i.exec(match[1]);
    if (!authority || +authority[2] > 65535) return false;
    const host = authority[1];
    if (/^[0-9.]+$/.test(host)) return validIPv4(host);
    return host.length <= 253 && host.split('.').every(label => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i.test(label));
}

return baseclass.extend({
    open: async function(onApplied, container) {
        let state, catalog;
        try {
            state = readStatus(await request([ 'status' ]));
            if (state.GL == '1') {
                if (container) { container.hidden = true; return; }
                ui.addNotification(null, E('p', _('GL.iNet panel: Network → DNS → Encrypted DNS (DNS over HTTPS or TLS).')), 'info');
                return;
            }
            catalog = (await request([ 'list' ])).trim().split('\n').map(l => l.split('|'))
                .filter(f => (f[0] == 'doh' || f[0] == 'dot') && f[1]);
        } catch (e) {
            if (container) throw e;
            const error = E('p');
            error.textContent = e.message;
            ui.addNotification(null, error);
            return;
        }

        const providers = Array.from(new Set(catalog.map(f => f[1])));
        providers.sort((a, b) => (PROVIDER_ORDER[a] ?? 99) - (PROVIDER_ORDER[b] ?? 99));
        const provider = E('select', { 'class': 'cbi-input-select' }, [
            option('auto', _('Automatic')),
            ...providers.map(name => option(name, providerName(name))),
            option('manual', _('Manual entry')),
        ]);
        const protocol = E('select', { 'class': 'cbi-input-select' }, [
            option('doh', 'DNS over HTTPS (DoH)'), option('dot', 'DNS over TLS (DoT)'),
        ]);
        const protocolRow = field(_('Protocol'), protocol, 'protocol');
        const dohUrl = E('input', { 'class': 'cbi-input-text', 'type': 'url', 'placeholder': 'https://cloudflare-dns.com/dns-query' });
        const dotHost = E('input', { 'class': 'cbi-input-text', 'type': 'text', 'placeholder': 'dns.google' });
        const bootstrap = E('input', { 'class': 'cbi-input-text', 'type': 'text', 'placeholder': '1.1.1.1' });
        const address = E('input', { 'class': 'cbi-input-text', 'type': 'text', 'placeholder': '8.8.8.8' });
        const manualDoH = E('div', {}, [
            field(_('DoH URL'), dohUrl, 'url'),
            field(_('Bootstrap DNS (IPv4 or IPv6, optional)'), bootstrap, 'bootstrap'),
            E('p', { 'class': 'cbi-section-descr' }, _('Copy the full HTTPS URL from your provider. If the router cannot resolve the server name, enter a DNS server that can, for example 1.1.1.1. A second bootstrap resolver is added automatically.')),
        ]);
        const manualDoT = E('div', {}, [
            field(_('DoT hostname'), dotHost, 'host'),
            field(_('Server IPv4 or IPv6 address'), address, 'ip'),
            E('p', { 'class': 'cbi-section-descr' }, _('Copy the TLS hostname and IP address of the same resolver. For Google DNS, enter dns.google and 8.8.8.8. The router uses the hostname to verify the certificate.')),
        ]);
        const profileHelp = E('p', { 'class': 'cbi-section-descr' }, _('For a personal NextDNS profile, replace abc123 with your profile ID in https://dns.nextdns.io/abc123 (DoH) or abc123.dns.nextdns.io (DoT).'));
        const detail = E('p', { 'class': 'cbi-section-descr' });
        const active = E('strong');
        const overview = E('section', { 'class': 'z2-dns-overview' });
        const status = E('p', { 'role': 'status', 'aria-live': 'polite' });
        const apply = E('button', { type: 'button', 'class': tools.BTN.positive }, _('Test and apply'));
        const close = E('button', { 'class': tools.BTN.neutral, 'click': ui.hideModal }, _('Dismiss'));
        const saved = (state.OPTIONS || '5|3|15|0|0|||').split('|');
        const filter = E('select', { 'class': 'cbi-input-select' }, [
            option('auto', _('DoH and DoT')), option('doh', 'DoH'), option('dot', 'DoT'),
        ]);
        const filterRow = field(_('Automatic selection'), filter, 'filter');
        function backup(value) {
            const select = E('select', { 'class': 'cbi-input-select' }, [
                option('', _('Automatic or none')),
                ...catalog.map(([type, name]) => option(type + ':' + name, providerName(name) + ' · ' + type.toUpperCase())),
            ]);
            select.value = value || '';
            return select;
        }
        const second = backup(saved[6]), third = backup(saved[7]);
        function numeric(value, max) {
            const input = E('input', { 'class': 'cbi-input-text', type: 'number', min: 1, max, step: 1 });
            input.value = value;
            return input;
        }
        const interval = numeric(saved[0], 1440), threshold = numeric(saved[1], 20), delay = numeric(saved[2], 1440);
        const plain = E('input', { type: 'checkbox' }), force = E('input', { type: 'checkbox' });
        plain.checked = saved[3] == '1';
        force.checked = saved[4] == '1';
        const exceptions = E('input', { 'class': 'cbi-input-text', placeholder: 'office.example@192.168.1.2' });
        exceptions.value = saved[5] || '';
        const advanced = tools.fold(_('Advanced DNS settings'), [
            field(_('Backup server'), second, 'second'), field(_('Additional server'), third, 'third'),
            E('p', {}, _('Automatic mode keeps up to two measured backups. For a fixed server, select backups here.')),
            field(_('Check interval, minutes'), interval, 'interval'),
            field(_('Consecutive failures before switching'), threshold, 'threshold'),
            field(_('Wait before returning to primary, minutes'), delay, 'delay'),
            field(_('Allow unencrypted WAN DNS if all servers fail'), plain, 'plain'),
            field(_('Redirect LAN DNS to this router (TCP/UDP 53)'), force, 'force'),
            field(_('Domain exceptions'), exceptions, 'exceptions'),
            E('p', {}, _('Use domain@IP, separated by commas. These DNS queries go directly to the specified servers without encryption.')),
        ], false);
        const live = E('p', { role: 'status' });
        const plan = E('p', { style: 'overflow-wrap:anywhere' });
        const conflict = E('p', { role: 'alert' });
        const results = E('div', { style: 'overflow-x:auto' });
        const history = E('div', { style: 'white-space:pre-wrap;overflow-wrap:anywhere;max-height:14em;overflow:auto' });
        const button = label => E('button', { type: 'button', 'class': tools.BTN.neutral }, label);
        const measure = button(_('Compare servers')), check = button(_('Check now'));
        const disable = button(_('Disable and restore previous settings'));
        const log = button(_('Switch history'));
        function renderState() {
            showActive();
            if (!state.ACTIVE) {
                active.hidden = false;
                active.textContent = _('Encrypted DNS is not configured by this plugin.');
            }
            const [stamp, result, ms, type, server] = (state.LIVE || '').split('|');
            const labels = { ok: _('DNS checks passed'), down: _('Resolver unavailable'),
                route: _('Check the dnsmasq route'), plain: _('Unencrypted WAN DNS') };
            overview.setAttribute('data-state', state.ACTIVE ? result || 'unknown' : 'unknown');
            live.hidden = !state.ACTIVE;
            live.textContent = stamp ? [labels[result], server, (type || '').toUpperCase(),
                _('Check duration: %s ms').format(ms), new Date(+stamp * 1000).toLocaleString()].join(' · ') : _('Not checked yet');
            plan.hidden = !state.PLAN;
            plan.textContent = _('Priority order') + ' — ' + (state.PLAN || '').split(';').filter(Boolean)
                .map(item => item.split('|').reverse().join(' · ')).join(' → ');
            check.hidden = !state.ACTIVE;
            disable.hidden = state.RESTORE != '1';
            conflict.hidden = !(state.CONFLICTS || '').trim();
            conflict.textContent = conflict.hidden ? '' : _('Other DNS services detected: %s. Applying may replace their settings or interrupt DNS.').format(state.CONFLICTS.trim());
        }
        async function scores() {
            const rows = (await request([ 'results' ])).trim().split('\n').filter(Boolean).map(line => line.split('|'));
            rows.sort((a,b) => +b[0] - +a[0] || +a[1] - +b[1]);
            results.replaceChildren();
            if (!rows.length) return;
            results.appendChild(E('table', { 'class': 'table' }, [
                E('tr', {}, [_('DNS provider'), _('Protocol'), _('Mean latency'), _('Successful queries')].map(t => E('th', {}, t))),
                ...rows.map(([ok, ms, type, name]) => E('tr', {}, [
                    E('td', {}, providerName(name)), E('td', {}, type.toUpperCase()),
                    E('td', {}, +ok ? ms + ' ms' : '—'), E('td', {}, ok + '/3 · ' + Math.round(+ok * 100 / 3) + '%'),
                ])),
            ]));
        }
        function showActive() {
            const [proto, name, host] = (state.ACTIVE || '').split('|');
            active.hidden = !host;
            if (host)
                active.textContent = _('Configured: %s via %s (%s)').format(providerName(name), proto.toUpperCase(), host);
        }
        function showInputs() {
            const name = provider.value, manual = name == 'manual', automatic = name == 'auto';
            const rows = catalog.filter(f => f[1] == name);
            protocolRow.hidden = automatic;
            filterRow.hidden = measure.hidden = !automatic;
            for (const entry of protocol.options)
                entry.disabled = !manual && !automatic && !rows.some(f => f[0] == entry.value);
            if (!manual && !automatic && !rows.some(f => f[0] == protocol.value) && rows.length)
                protocol.value = rows[0][0];
            const doh = protocol.value == 'doh';
            manualDoH.hidden = !manual || !doh;
            manualDoT.hidden = !manual || doh;
            profileHelp.hidden = !manual;
            detail.hidden = manual;
            if (automatic)
                detail.textContent = _('Three queries per server. The router ranks by successful responses, then mean latency. Comparison does not change DNS settings.');
            else if (!manual) {
                const row = rows.find(f => f[0] == protocol.value);
                detail.textContent = row ? (doh ? 'https://' + row[2] + row[4] : row[2]) : '';
            }
        }
        provider.onchange = protocol.onchange = showInputs;
        function setBusy(busy) {
            for (const input of [ provider, protocol, dohUrl, dotHost, bootstrap, address, apply, measure, check, disable, filter, second, third, interval, threshold, delay, plain, force, exceptions ]) input.disabled = busy;
        }
        function validationError(input, message) {
            status.textContent = message;
            input.focus();
            return null;
        }
        function args() {
            if (provider.value == 'auto') return [ 'setup', filter.value ];
            if (provider.value != 'manual') return [ 'setup', 'preset', protocol.value, provider.value ];
            const doh = protocol.value == 'doh';
            const endpoint = (doh ? dohUrl : dotHost).value.trim();
            const ip = (doh ? bootstrap : address).value.trim();
            if (!validEndpoint(endpoint, doh))
                return doh ? validationError(dohUrl, _('Enter the full HTTPS URL from your provider.'))
                    : validationError(dotHost, _('Enter the TLS hostname from your provider.'));
            if ((!doh || ip) && !validIP(ip))
                return validationError(doh ? bootstrap : address, _('Enter a valid IPv4 or IPv6 address.'));
            return [ 'setup', 'manual', protocol.value, 'Custom', endpoint, ip ];
        }
        async function monitor(action, refresh) {
            setBusy(true);
            try {
                do {
                    await new Promise(resolve => setTimeout(resolve, 1500));
                    if (!status.isConnected && !(refresh && onApplied)) return;
                    state = readStatus(await request([ 'status' ]));
                    if (state.LAST) status.textContent = state.LAST;
                    if (status.isConnected && (action == 'measure' || action == 'auto')) await scores();
                } while (state.BUSY == '1');
                renderState();
                if (state.RC == '0') {
                    status.textContent = action == 'measure' ? _('Comparison complete. DNS settings are unchanged.')
                        : action == 'disable' ? _('Previous DNS settings restored.')
                        : action == 'check' ? _('Verification complete.')
                        : _('The router is using the selected encrypted DNS server.');
                    if (refresh && onApplied) await onApplied();
                } else if (!state.LAST) status.textContent = _('Installation failed');
            } catch (e) {
                status.textContent = e.message;
            } finally {
                setBusy(false);
            }
        }
        async function run(command, action, refresh) {
            setBusy(true);
            status.textContent = _('Working...');
            try {
                await request(command);
                await monitor(action, refresh);
            } catch (e) {
                status.textContent = e.message;
                setBusy(false);
            }
        }
        apply.onclick = async () => {
            const command = args();
            if (!command) return;
            for (const input of [interval, threshold, delay]) {
                if (!/^[1-9]\d*$/.test(input.value) || +input.value > (input === threshold ? 20 : 1440))
                    return validationError(input, _('Use 1–1440 minutes and 1–20 failures.'));
            }
            const primary = command[1] == 'preset' ? command[2] + ':' + command[3] : '';
            const keys = [primary, second.value, third.value].filter(Boolean);
            if (new Set(keys).size != keys.length) return validationError(second, _('Choose different DNS servers.'));
            if (!conflict.hidden && !window.confirm(conflict.textContent)) return;
            const options = [interval.value, threshold.value, delay.value, plain.checked ? '1' : '0',
                force.checked ? '1' : '0', exceptions.value.trim(), second.value, third.value];
            if (options.join('|') != '5|3|15|0|0|||') command.splice(0, 1, 'manage', ...options);
            return run(command, provider.value == 'auto' ? 'auto' : 'setup', true);
        };
        measure.onclick = () => run(['measure', filter.value], 'measure');
        check.onclick = () => run(['check'], 'check');
        disable.onclick = () => {
            if (window.confirm(_('Restore the DNS settings saved before the first setup?')))
                return run(['disable'], 'disable', true);
        };
        log.onclick = async () => {
            try {
                const events = (await request(['history'])).trim().split('\n').filter(Boolean);
                const labels = { auto: _('Automatic'), setup: _('Applied'), tick: _('Switched'),
                    failed: _('Check failed'), restored: _('Restored') };
                history.textContent = events.reverse().map(line => {
                    const [stamp, event, type, name] = line.split('|');
                    return [new Date(+stamp * 1000).toLocaleString(), labels[event] || event, name, type].filter(Boolean).join(' · ');
                }).join('\n') || _('No samples yet');
            } catch (e) { history.textContent = e.message; }
        };
        showInputs();
        renderState();
        if (state.LAST && state.RC != '0') status.textContent = state.LAST;
        overview.replaceChildren(E('h3', {}, _('DNS status')), active, live, plan,
            tools.btnRow(check, log, disable), history);
        const content = [
            overview, conflict,
            E('section', { 'class': 'z2-dns-settings' }, [
                E('h3', {}, _('Encrypted DNS')),
                field(_('DNS provider'), provider, 'provider'), filterRow, protocolRow, detail, manualDoH, manualDoT, profileHelp,
                measure, results, advanced,
                E('p', { 'class': 'cbi-section-descr' }, _('Applying restarts the DNS service. If the check fails, the router restores its previous DNS settings.')),
                tools.btnRow(container ? '' : close, apply), status,
            ]),
        ];
        if (container) container.replaceChildren(...content);
        else ui.showModal(_('Encrypted DNS'), content);
        if (state.BUSY == '1') await monitor(state.ACTION);
        else if (state.ACTIVE) await run(['check'], 'check');
    },
});
