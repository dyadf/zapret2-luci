'use strict';
'require view';
'require fs';
'require uci';
'require ui';
'require view.zapret2.tools as tools';

return view.extend({
    POLL: new tools.POLLER( { } ),

    retrieveLog: async function(names = null)
    {
        return tools.promiseAllDict({
            log_data     : fs.exec(tools.uiHelperPath, [ 'logs' ]),
        }).then( (data) => {
            var log_data = data.log_data;   // stdout: multiline text
            if (log_data?.code === undefined || log_data.code != 0) {
                ui.addNotification(null, E('p', _('Unable to get log files')
                    + '(code = ' + log_data.code + ') : retrieveLog()'));
                return null;
            }
            var uci_cfg = uci.get(tools.appName, 'config');
            var off = (uci_cfg !== null && typeof(uci_cfg) === 'object' && uci_cfg.DAEMON_LOG_ENABLE != '1');
            var empty = off ? _('The debug log is off. Switch it on on the Service page (Maintenance → Turn debug log on), reproduce the problem, then come back here.')
                            : _('No log yet: nfqws2 writes it after its next start.');
            if (typeof(log_data.stdout) !== 'string') {
                return empty;
            }
            var log_list = log_data.stdout.trim().split('\n');
            if (log_list.length <= 0 || log_list[0] === '') {
                return empty;
            }
            for (let i = 0; i < log_list.length; i++) {
                let logfn = log_list[i].trim();
                if (logfn.startsWith('/tmp/') && logfn.endsWith('+main.log')) {
                    log_list.splice(i, 1);
                    log_list.unshift(logfn);
                    break;
                }
            }
            var tasks = [ ];
            var logdata = [ ];
            for (let i = 0; i < log_list.length; i++) {
                let logfn = log_list[i].trim();
                if (logfn.startsWith('/tmp/')) {
                    logdata.push( { filename: logfn, data: null, rows: 0 } );
                    tasks.push( (names && !names.includes(logfn)) ? null : fs.exec(tools.uiHelperPath, [ 'tail', logfn, String(tools.LOG_TAIL) ]) );
                }
            }
            return Promise.all(tasks).then(function(log_array) {
                for (let i = 0; i < log_array.length; i++) {
                    let res = log_array[i];
                    if (!res || res.code != 0 || !res.stdout) continue;
                    let nl = res.stdout.indexOf('\n');
                    let total = parseInt(res.stdout.slice(0, nl), 10) || 0;
                    let txt = (nl >= 0) ? res.stdout.slice(nl + 1) : '';
                    if (!txt) continue;
                    if (total > tools.LOG_TAIL) {
                        txt = _('... %d earlier lines are not shown here, "Download log" saves the whole file ...').format(total - tools.LOG_TAIL) + '\n' + txt;
                    }
                    logdata[i].data = txt;
                    logdata[i].rows = tools.getLineCount(txt) + 1;
                }
                return logdata;
            }).catch(function(e) {
                ui.addNotification(null, E('p', _('Unable to execute or read contents')
                    + ': %s [ %s | %s ]'.format(e.message, 'retrieveLogData', 'uci.' + tools.appName)));
                return null;
            });
        }).catch( (e) => {
            ui.addNotification(null, E('p', _('Unable to execute or read contents')
                + ': %s [ %s | %s ]'.format(e.message, 'retrieveLog', 'uci.' + tools.appName)));
            return null;
        }).finally( () => {
            this.POLL.running = false;
        });
    },

    pollLog: async function()
    {
        let elems = [ ];
        for (let txt_id = 0; txt_id < 10; txt_id++) {
            let elem = document.getElementById('dmnlog_' + txt_id);
            if (!elem)
                break;
            elems.push(elem);
        }
        elems = elems.filter(e => tools.shown(e));
        let logdata = await this.retrieveLog(elems.map(e => e.getAttribute('name')));
        let logdate_len = (Array.isArray(logdata)) ? logdata.length : -1;
        for (let elem of elems) {
            let elem_name = elem.getAttribute("name");
            let found = false;
            if (logdate_len > 0) {
                for (let log_num = 0; log_num < logdate_len; log_num++) {
                    if (logdata[log_num].filename == elem_name) {
                        if (logdata[log_num].data) {
                            let atEnd = elem.scrollTop + elem.clientHeight >= elem.scrollHeight - 4;
                            if (elem.value != logdata[log_num].data) {
                                elem.value = logdata[log_num].data;
                                if (atEnd) elem.scrollTop = elem.scrollHeight;
                            }
                            elem.rows  = Math.min(logdata[log_num].rows, tools.LOG_TAIL + 2);
                            found = true;
                        }
                        break;
                    }
                }
            }
            if (!found) {
                elem.value = '';
                elem.rows  = 0;
            }
        }
    },

    load: function()
    {
        return tools.baseLoad(this, (data) => {
            tools.load_feat_env();
            this.svc_info = data.svc_info;
            return this.retrieveLog([ ]);
        });
    },

    render: function(logdata)
    {
        if (typeof(logdata) === 'string') {
            return E('div', {}, [
                E('h2', {}, tools.AppName + ' - ' + _('Log Viewer')),
                E('p', { 'class': 'cbi-section-descr' }, [ logdata, ' ',
                    E('a', { 'href': L.url('admin/services/zapret2/service') }, _('Service')) ]),
            ]);
        }
        if (!logdata || !Array.isArray(logdata)) {
            ui.addNotification(null, E('p', _('Unable to get log files') + ' : render()'));
            return;
        }
        var h2 = E('div', {'class' : 'cbi-title-section'}, [
            E('h2', {'class': 'cbi-title-field'}, [ ]),
        ]);

        var tabs = E('div', {}, E('div'));

        for (let log_num = 0; log_num < logdata.length; log_num++) {
            var logfn = logdata[log_num].filename;
            let filename = logfn.replace(/.*\//, '');
            let fname = filename.split('.')[0];
            fname = fname.replace(new RegExp('^(' + tools.appName + '\\+)'), '');

            let tabNameText = fname.replace(/\+/g, ' ');
            let tabname = 'tablog_' + log_num;

            var scrollDownButton = null;
            var scrollUpButton = null;

            scrollDownButton = E('button', {
                    'id': 'scrollDownButton_' + log_num,
                    'class': 'cbi-button cbi-button-neutral'
                }, _('Scroll to tail', 'scroll to bottom (the tail) of the log file')
            );
            scrollDownButton.addEventListener('click', function() {
                let ta = document.getElementById('dmnlog_' + log_num);
                if (ta) ta.scrollTop = ta.scrollHeight;
                scrollUpButton.focus();
            });

            scrollUpButton = E('button', {
                    'id' : 'scrollUpButton_' + log_num,
                    'class': 'cbi-button cbi-button-neutral'
                }, _('Scroll to head', 'scroll to top (the head) of the log file')
            );
            scrollUpButton.addEventListener('click', function() {
                let ta = document.getElementById('dmnlog_' + log_num);
                if (ta) ta.scrollTop = 0;
                scrollDownButton.focus();
            });

            let log_id = 'dmnlog_' + log_num;
            let log_name = logdata[log_num].filename;
            let log_text = logdata[log_num].data || '';
            let area = E('textarea', {
                'id': log_id,
                'name': log_name,
                'style': 'font-size:12px; width: 100%; max-height: 50vh;',
                'readonly': 'readonly',
                'wrap': 'off',
                'rows': Math.min(logdata[log_num].rows, tools.LOG_TAIL + 2),
            }, [ log_text ]);
            tools.onShow(area, () => this.POLL.kick());

            let tab = E('div', { 'data-tab': tabname, 'data-tab-title': tabNameText }, [
                E('div', { 'id': 'content_dmnlog_' + log_num }, [
                    E('div', {'style': 'margin-bottom: 20px; '}, [ tools.btnRow(scrollDownButton,
                        tools.downloadBtn(log_name, filename)), E('div', { 'class': 'cbi-value-description' },
                        _('The last %d lines; "Download log" saves the whole file.').format(tools.LOG_TAIL)) ]),
                    area,
                    E('div', {'style': 'margin-top: 20px'}, [ scrollUpButton ]),
                ]),
            ]);

            tabs.firstElementChild.appendChild(tab);
        }
        ui.tabs.initTabGroup(tabs.firstElementChild.childNodes);

        let page = E('div', { }, [ h2, tabs ]);
        this.POLL.mode = 1;
        this.POLL.init( this.pollLog.bind(this), 3000, page );  // ms; uhttpd serves ~3 requests at once
        this.POLL.start();

        return page;
    },

    handleSaveApply: null,
    handleSave: null,
    handleReset: null
});
