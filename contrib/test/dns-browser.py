"""Offline Chromium test of the real LuCI view and its shared controls."""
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
            }},ui:{showModal:(_,nodes)=>document.body.replaceChildren(...nodes),hideModal:()=>{},
                addNotification:(_,node)=>document.body.append(node)}};
          const load = code => new Function(...Object.keys(deps),code)(...Object.values(deps));
          deps.tools=load(toolsSrc);
          return load(viewSrc).open();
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
        print(width, 'PASS')
        page.close()
    browser.close()
