"""Offline Chromium test of the real LuCI view and its shared controls."""
import json
from pathlib import Path
from playwright.sync_api import sync_playwright

root = Path(__file__).resolve().parents[2]
views = Path('htdocs/luci-static/resources/view/zapret2')
src = [(root / p).read_text(encoding='utf8') for p in
       (views / 'tools.js', 'tools' / views / 'encrypted_dns.js')]
with sync_playwright() as pw:
    browser = pw.chromium.launch()
    for width in (360, 1280):
        page = browser.new_page(viewport=dict(width=width,height=800))
        page.set_default_timeout(4000)
        errors = []
        page.on('pageerror', lambda e: errors.append(str(e)))
        page.evaluate(r"""([toolsSrc, viewSrc]) => {
          const E = (tag, attrs={}, children=[]) => {
            if (typeof attrs == 'string') {children=attrs;attrs={};}
            if (Array.isArray(tag)) return E('main',{},tag);
            const node = document.createElement(tag);
            for(const [key,val] of Object.entries(attrs))
              typeof val === 'function' ? node.addEventListener(key,val) : node.setAttribute(key,val);
            node.append(...[children].flat(10));
            return node;
          };
          String.prototype.format = function(...args) { return this.replace(/%[sd]/g,()=>args.shift()); };
          const calls = window.calls = [];
          const deps = {E, _:s=>s,baseclass:{extend:x=>x},rpc:{declare:()=>()=>{}},uci:{},
            env_tools:{load_env(ctx){ctx.AppName='Zapret2'}},L:{resolveDefault:x=>x},
            fs:{exec:async (_,args)=>{
              calls.push(args);
              let stdout = '';
              if(args[0]=='list') stdout='doh|Google|dns.google|8.8.8.8|/dns-query\ndot|Google|dns.google|8.8.8.8|';
              if(args[0]=='results') stdout='2|25|doh|Google\n3|40|dot|Google';
              if(args[0]=='status') stdout='GL=0\nBUSY=0\nRC=0';
              return {code:0,stdout};
            }},ui:{showModal:(_,nodes)=>{
                const modal=E('aside',{},nodes);
                document.body.append(modal);
            },hideModal:()=>document.querySelector('aside')?.remove(),
                addNotification:(_,node)=>document.body.append(node)}};
          const load = code => new Function(...Object.keys(deps),code)(...Object.values(deps));
          deps.tools=load(toolsSrc);
          deps.encryptedDNS = load(viewSrc);
          window.harness={deps,load};
          return deps.encryptedDNS.open();
        }""",src)
        page.get_by_role('button',name='Compare servers').click()
        page.get_by_text('3/3 · 100%').wait_for()
        assert 'DOT' in page.get_by_role('row').nth(1).inner_text()
        assert not page.evaluate("calls.some(a=>['manage','setup'].includes(a[0]))")
        page.get_by_label('DNS provider').select_option('manual')
        page.get_by_label('Protocol',exact=True).select_option('dot')
        page.get_by_label('DoT hostname').fill('dns.example')
        page.get_by_label('Server IPv4 or IPv6 address').fill('2001:db8::1')
        page.get_by_text('Advanced DNS settings',exact=True).click()
        page.get_by_label('Backup server',exact=True).select_option('doh:Google')
        page.get_by_role('button',name='Test and apply').click()
        page.get_by_text('The router is using the selected encrypted DNS server.').wait_for()
        assert page.evaluate("calls.at(-2).join('|')") == 'manage|5|3|15|0|0||doh:Google||manual|dot|Custom|dns.example|2001:db8::1'
        assert not errors, errors
        page.locator('aside').evaluate('el=>el.remove()')
        # A local HAR must never reach RPC, a network endpoint, or the result text.
        page.evaluate("""src => {
            const node=window.harness.load(src).viewDef().playbackPanel();
            document.body.append(node);
            node.open=true;
        }""", (root / 'tools' / views / 'youtube.js').read_text(encoding='utf8'))
        upload = page.get_by_label('Check video playback', exact=True)
        requests = []
        page.on('request', lambda request: requests.append(request.url))
        before = page.evaluate('calls.length')
        for data, expected in [
            (b'bad json', 'valid HAR'),
            (json.dumps({'log': {'entries': [{
                'request': {'url': 'https://rr1.googlevideo.com/videoplayback?token=private'},
                'response': {'status': 200, 'content': {'encoding': 'base64', 'size': 6,
                                                      'text': 'OgQIAxAK'}}}]}}).encode(),
             'rejected the player'),
        ]:
            upload.set_input_files({'name': 'test.har', 'mimeType': 'application/json', 'buffer': data})
            page.get_by_text(expected, exact=False).first.wait_for()
            assert upload.input_value() == ''
        assert not requests and page.evaluate('calls.length') == before
        assert all('private' not in text for text in page.locator('details [role=status]').all_inner_texts())
        page.evaluate("""() => {
            const clock = performance.now.bind(performance);
            let elapsed = 0;
            performance.now = () => clock() + elapsed;
            window.oldTimeout = window.setTimeout;
            window.setTimeout = (fn, ms) => oldTimeout(fn, ms === 5000 ? 1 : ms);
            window.oldExec = harness.deps.fs.exec;
            let tx = 200, profile;
            harness.deps.fs.exec = async (_, args) => {
                if (args[0] === 'ytdevices') return {code:0, stdout:'2001:db8::1|udp|2|375000|1|1|10'};
                if (args[0] === 'ytquality') return {code:0, stdout:'192.0.2.9 tcp 5 375000 3 1 0'};
                if (args[0] === 'ytflows') {
                    elapsed += 5000;
                    tx++;
                    return {code:0, stdout:[
                        'tcp 10.1.1.2 4433 10.2.2.3 ' + tx + ' 99000',
                        'tcp 10.1.1.2 4434 10.2.2.4 ' + tx + ' ' + (tx * 96 * 5120),
                        'udp 10.1.1.2 4435 10.2.2.5 ' + tx + ' ' + (tx * 300 * 5120)
                    ].join(String.fromCharCode(10))};
                }
                if (args[1] !== 'status') profile = args[1];
                if (profile === 'matrix') return {code:0, stdout:'matrix'+String.fromCharCode(10)+'206 1 750000 6 0.2 192.0.2.9 28'};
                if (profile === 'pair') return {code:0, stdout:'pair 96.00 3.00 3750000 28 20 30'};
                return {code:0, stdout:'done ' + profile + ' 45000000 6 1 1 35'};
            };
        }""")
        page.get_by_text('TCP and QUIC by device').click()
        page.get_by_text('2001:db8::1 · UDP/443 · 3.00 Mbps').wait_for()
        page.get_by_text('Check for pauses (5 s)').click()
        page.get_by_text('10.1.1.2 → 10.2.2.3').wait_for()
        assert '10.2.2.4 · TCP' in page.locator('details [role=status]').last.inner_text()
        assert '10.2.2.5 · UDP' in page.locator('details [role=status]').last.inner_text()
        for label, profile in [('1440p · 12 Mbps', '1440'), ('4K · 25 Mbps', '2160')]:
            page.get_by_text(label).click()
            page.get_by_text(profile + ' p · Target reached in 6/12').wait_for()
            page.get_by_text('Last error TLS (curl 35)').wait_for()
        page.get_by_text('Compare 6 and 15 MB on one connection').click()
        page.get_by_text('Received 3.75/15 MB').wait_for()
        page.get_by_text('Large responses were slower').wait_for()
        page.get_by_text('1–25 MB in both orders').click()
        page.get_by_text('0.75/1 MB').wait_for()
        page.get_by_text('Video servers · last hour').click()
        page.get_by_text('low rate 3/5').wait_for()
        page.evaluate('() => {delete performance.now; window.setTimeout = oldTimeout; harness.deps.fs.exec = oldExec;}')
        page.on('dialog', lambda d: d.accept())
        page.evaluate(r"""([diagSrc, liteSrc]) => {
            const {deps, load} = window.harness;
            const tools = deps.tools;
            Object.assign(deps.L,{url:(...args)=>'/'+args.join('/'),resource:()=> 'data:text/css,', bind:(f,o)=>f.bind(o)});
            Object.assign(tools,{POLLER:class {init(){} start(){} stop(){}}, onShow:(el,fn)=>{
              el.closest('details').addEventListener('toggle',fn);
            }, shown:()=>false});
            deps.ui.createHandlerFn=(o,f)=>f.bind(o);
            deps.diag=load(diagSrc);
            const view=load(liteSrc).viewDef();
            const profiles='lite|on\nprofile|google|1|2\nprofile|quic|1|2\nprofile|tls|1|2\nprofile|voice|1|2\nstable|google\nrollback|1\n';
            let state=profiles;
            const dnsExec=deps.fs.exec;
            tools.litePath='lite';
            deps.fs.exec=async(path,args)=>{
                if(args[0]=='devicehistory') return {code:0,stdout:'192.0.2.9|tcp|3|375000|1|0\n192.0.2.9|tg|2|500000|0|1'};
                if(args[0]=='monitor') return {code:0,stdout:'time|1800000000\nqueue|300|main|1|0|5\nvisibility|offload\nzap|ok|0|2\nvideo|tcp|1|375000|1|0|11\ntg|ok|750000\npod|active\nrisk|mark|0x100\nload|normal|15|2|8|512|9\nset|sca|420|512'+(window.gl?'':'\ndns|ok|34|DoH|15')};
                if(path!='lite') return dnsExec(path,args);
                calls.push(args);
                if(args[0]=='choices') return {code:0,stdout:'1|ok|5|5|ok|ok|ok|95|first\n2|partial|1|5|ok|unknown|||second'};
                if(args[0]=='resume') state=profiles;
                if(args[0]=='start') state=profiles+'run|running';
                if(args[0]=='abort') state=profiles;
                if(args[0]=='repair'){
                    await new Promise(resolve=>setTimeout(resolve,150));
                    state=profiles+'repair|'+args[1]+'|done|';
                }
                return {code:0,stdout:args[0]=='log'?'log line':state};
            };
            window.pauseGoogle=()=>view.show(state=profiles.replace('lite|on','lite|off|12345|google'));
            window.warn=id=>view.show(state=profiles+'@warn|fixture|'+id);
            document.body.replaceChildren(view.render({lite:state}));
        }""",[(root / 'tools' / views / f).read_text(encoding='utf8') for f in ('diagnost.js','lite.js')])
        def click(label):
            page.get_by_role('button',name=label,exact=True).click()
        page.locator('.z2-net').get_by_text('TCP 3.00 Mbps').wait_for()
        assert page.locator('.z2-net [data-state=warn]').count() == 3
        assert 'DoH' in page.locator('.z2-net').inner_text()
        page.get_by_text('Device history',exact=True).click()
        for period in ('15 minutes','1 hour','24 hours'):
            click(period)
            page.locator('.z2-stats').get_by_text('192.0.2.9 · Telegram').wait_for()
            assert period in page.locator('.z2-stats').inner_text()
        assert 'new drops 1' in page.locator('.z2-net').inner_text()
        assert 'offloading' in page.locator('.z2-net').inner_text()
        page.get_by_text('Device history',exact=True).click()
        page.evaluate('window.gl=true')
        click('Refresh monitor')
        assert 'DNS' not in page.locator('.z2-net').inner_text()
        for label, command in [('Set up the bypass','start'),('Abort','abort'),
                               ('YouTube · Google TLS','next google'),('YouTube · QUIC','next quic'),('Other sites','next sites'),
                               ('Discord calls','next discord'),('Roll back','rollback'),
                               ('Add and check','add example.org')]:
            if label == 'Add and check':
                page.locator('input').fill('example.org')
            click(label)
            assert page.evaluate("calls.some(a=>a.join(' ')=="+repr(command)+")"), command
        google=page.locator('.z2-saved').first
        google.locator('summary').click()
        google.get_by_text('first',exact=True).wait_for()
        assert 'IPv6 OK' in google.inner_text()
        google.locator('select').select_option('2')
        google.get_by_text('second',exact=True).wait_for()
        for label, command in [('Apply selected','pick google 2'), ('Previous','prev google'), ('Next','next google'),
                               ('Save as stable','save google'), ('Restore stable','stable google'), ('Recheck profile','rescan google')]:
            google.get_by_role('button',name=label,exact=True).click()
            assert page.evaluate("calls.some(a=>a.join(' ')=="+repr(command)+")"), command
        page.evaluate("pauseGoogle()")
        assert page.get_by_role('button', name='YouTube · Google TLS', exact=True).is_disabled()
        assert page.get_by_role('button', name='Other sites', exact=True).is_enabled()
        click('Resume saved results')
        assert page.evaluate("calls.some(a=>a.join(' ')=='resume google')")
        for title in ('What is in use','Log'):
            page.get_by_text(title,exact=True).click()
        page.wait_for_function("document.querySelector('textarea').value=='log line'")
        for action in ('start','restart','offload','pin','kmod','ipv6','podkop','dns-encrypted'):
            page.evaluate('warn',action)
            page.locator('.z2-finding button').click()
            if action=='dns-encrypted':
                click('Test and apply')
            page.locator('.z2-finding .z2-feedback[data-state=done]').wait_for()
            assert not page.locator('.z2-finding button').count()
            assert page.evaluate("calls.some(a=>a[0]=='repair'&&a[1]=='"+action+"')")
        assert not errors, errors
        print(width, 'PASS')
        page.close()
    browser.close()
