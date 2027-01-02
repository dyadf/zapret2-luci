"""Offline Chromium test of the real LuCI view and its shared controls."""
from pathlib import Path
from playwright.sync_api import sync_playwright

root = Path(__file__).resolve().parents[2]
views = Path('htdocs/luci-static/resources/view/zapret2')
src = [(root / p).read_text(encoding='utf8') for p in
       (views / 'tools.js', 'tools' / views / 'telegram.js')]
with sync_playwright() as pw:
    browser = pw.chromium.launch()
    for width in (360, 1280):
        page = browser.new_page(viewport=dict(width=width,height=800))
        page.set_default_timeout(4000)
        errors = []
        page.on('pageerror', lambda e: errors.append(str(e)))
        page.evaluate(r"""([toolsSrc, viewSrc]) => {
          const E = (tag, attrs={}, children=[]) => {
            if (Array.isArray(tag)) return E('main',{},tag);
            const node = document.createElement(tag);
            for(const [key,val] of Object.entries(attrs))
              typeof val === 'function' ? node.addEventListener(key,val) : node.setAttribute(key,val);
            node.append(...[children].flat(10));
            return node;
          };
          String.prototype.format = function(...args) { return this.replace(/%[sd]/g,()=>args.shift()); };
          const calls = window.calls = [];
          const status = ['state|on','sock|ok','relay|running','runtime|229|240','nft|ok','worker|alpha.test|ok',
            'worker|beta.test|down','quality|alpha.test|10|9|80|155|1000000|123|456|70|60|1|1',
            'health|alpha.test|86|204800|2|8|7|1|1','wkcl|alpha.test|client|6','device|192.0.2.42|2|9|1|3|800|65536|1|1','race|3|1',
            'deverr|192.0.2.42|error-c|5|1700000000|104|8192|private.test',
            'device|192.0.2.43|0|1|0|0|81|123|0|0','stat|10|9|1|0|123|456|2'].join('\n');
          const deps = {E, _:s=>s,baseclass:{extend:x=>x},rpc:{declare:()=>()=>{}},uci:{},
            env_tools:{load_env(ctx){ctx.AppName='Zapret2'}},
            L:{resolveDefault: x=>x}, fs:{exec:async (_,args)=>{
              calls.push(args);
              if(args[0]=='errors') return {code:0,stdout:[
                'tgclock|1700003601',
                'tgcounts|11|455',
                'tgevent|1700003600|192.0.2.43|55125|error-c|104|hidden.test|4099|8192|22|0|0',
                'tggap|1700003555|192.0.2.42|55123|102400|15000|15000',
                'tgevent|1700000000|192.0.2.42|55123|error-c|104|hidden.test|4099|8192|21|128|1',
                'tgevent|1700000001|192.0.2.43|55222|stall|0|test2.test|15000|0|-1|0|0'
              ].join('\n')};
              if(args[0]=='compare') return {code:0,stdout:'alpha.test|101|0.01|0.02|0.03|0.04|32776|0.05\nbeta.test|200|0|0|0|0|2|0\nold.test|LEGACY|0|0|0|0|0|0\nbad.test|404|0|0|0|0|0|0'};
              if(args[0]=='worker') return {code:1,stdout:'ERROR: does not answer to the key of this router: alpha.test (deploy the code of the page as it is)'};
              return {code:0,stdout:args[0]=='history'?'100|123|456|80|1000000':status};
            }},ui:{createHandlerFn: (obj,fn)=>fn.bind(obj),addNotification:(_,node)=>document.body.append(node)}};
          const load = code => new Function(...Object.keys(deps),code)(...Object.values(deps));
          deps.tools=load(toolsSrc);
          const view=load(viewSrc).viewDef();
          window.refreshStatus = () => view.show(status);
          document.body.append(view.render({tg:status}));
        }""",src)
        assert page.evaluate("calls.length") == 0
        assert 'Running build r229' in page.locator('body').text_content()
        assert '240 s' in page.locator('body').text_content()
        assert 'Media score 86/100' in page.locator('body').text_content()
        assert 'Ping replies 7/8' in page.locator('body').text_content()
        page.get_by_text('App connections by device',exact=True).click()
        assert page.get_by_text('192.0.2.42',exact=True).is_visible()
        assert 'Longest setup 800 ms' in page.locator('body').text_content()
        fault = page.get_by_text('Device socket error × 5', exact=True)
        assert not fault.is_visible()
        assert page.locator('details[data-peer]').count() == 1
        page.get_by_text('Connection errors (5)', exact=True).click()
        assert fault.is_visible()
        page.evaluate('refreshStatus()')
        assert fault.is_visible()
        assert page.get_by_text('errno 104',exact=False).is_visible()
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        assert not page.evaluate("calls.some(a=>a[0]=='errors')")
        page.get_by_text('Telegram error log',exact=True).click()
        page.get_by_text('Last data arrived 21 ms before the error',exact=True).wait_for()
        assert 'Possible cancellation after receiving data' in page.locator('body').text_content()
        assert 'last hour: 11. Last 24 hours: 455.' in page.locator('body').text_content()
        assert 'tggap' not in page.locator('body').text_content()
        assert 'data still queued' in page.locator('body').text_content()
        assert page.get_by_text('No data received',exact=True).is_visible()
        page.get_by_label('Filter by device').select_option('192.0.2.42')
        assert 'last hour: 0. Last 24 hours: 1.' in page.locator('body').text_content()
        assert not page.get_by_text('No data received',exact=True).count()
        page.get_by_text('Refresh',exact=True).first.click()
        page.wait_for_function("calls.filter(a=>a[0]=='errors').length==2")
        assert page.get_by_label('Filter by device').input_value() == '192.0.2.42'
        assert page.get_by_text('hidden.test',exact=False).is_visible()
        page.get_by_text('Check and save',exact=True).click()
        page.get_by_text('The Worker did not accept this router key.',exact=False).wait_for()
        page.get_by_text('HTTP 404 can mean the code or key is outdated.',exact=False).wait_for()
        page.get_by_text('History and export',exact=True).click()
        page.wait_for_selector('canvas')
        assert page.locator('canvas').count()==2
        with page.expect_download() as transfer:
            page.get_by_text('Anonymous report',exact=True).click()
        report = transfer.value.path().read_text()
        assert 'hidden.test' not in report and '55123' not in report
        assert 'private.test' not in report and '1700000000' not in report
        assert '192.0.2.42' not in report and 'alpha.test' not in report and 'beta.test' not in report and '1000000' in report
        assert page.get_by_text('Servers',exact=True).is_visible()
        page.get_by_text('Compare servers',exact=True).click()
        page.get_by_text('WSS · 32 KiB',exact=False).wait_for()
        page.get_by_text('Transfer not confirmed',exact=False).wait_for()
        page.get_by_text('Legacy Worker · deploy current code to check transfer',exact=False).wait_for()
        page.get_by_text('Check that this address serves the deployed code',exact=False).wait_for()
        assert page.get_by_text('Set up a server',exact=True).is_visible()
        for provider,domain in [('Oracle Cloud Always Free','docs.oracle.com'), ('Google Cloud e2-micro','cloud.google.com')]:
            page.get_by_label('Server type').select_option(provider)
            assert domain in page.get_by_text('Open '+provider).get_attribute('href')
            assert page.get_by_text('Copy server key',exact=True).is_visible()
            assert not page.get_by_text('Copy the code of the Worker',exact=True).is_visible()
        host = page.get_by_label('Hostname from your provider')
        host.fill('https://demo.example.org/path')
        assert host.input_value() == 'demo.example.org'
        for _ in range(2):
            page.get_by_text('Add to list',exact=True).click()
        assert page.locator('input').evaluate_all("els=>els.filter(e=>e.value=='demo.example.org').length")==2
        host.fill('')
        page.get_by_label('Server type').select_option('Cloudflare Worker')
        assert page.get_by_text('Copy the code of the Worker',exact=True).is_visible()
        page.get_by_label('Server type').select_option('Docker')
        page.get_by_text('Copy server key',exact=True).click()
        page.get_by_text('Enter the server name first.',exact=True).wait_for()
        page.get_by_label('Preferred server').select_option('alpha.test')
        assert page.evaluate("calls.some(a=>a.join()=='prefer,alpha.test')")
        page.get_by_text('Connection details',exact=True).click()
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        assert not errors, errors
        page.close()
        print(width,'PASS')
    browser.close()
