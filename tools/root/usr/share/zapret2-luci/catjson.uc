import { readfile } from 'fs';

const origin = ARGV[1] ?? 'json';
let doc;
try { doc = json(readfile(ARGV[0])); } catch (e) { exit(1); }

let n = 0;

function is_opt(s) { return type(s) == 'string' && !!match(s, /^[ \t]*--[a-z]/); }

function declared(o) {
	for (let k in [ 'proto', 'protocol', 'kind', 'l7', 'type' ]) {
		let v = o[k];
		if (type(v) != 'string') continue;
		v = lc(v);
		if (match(v, /quic|udp|http3/)) return 'quic';
		if (match(v, /voice|stun|discord/)) return 'voice';
		if (match(v, /tls|tcp|https/)) return 'tls';
		if (k == 'proto' || k == 'protocol') return 'other';
	}
	return null;
}

function guess(s) {
	if (match(s, /--payload=[^ ]*(discord|stun)/)) return 'voice';
	if (match(s, /--payload=[^ ]*quic|--filter-udp=|--filter-l7=[^ ]*quic/)) return 'quic';
	return 'tls';
}

function emit(kind, s) {
	s = trim(replace(s, /[\r\n\t]+/g, ' '));
	let at = index(s, '--');
	if (kind == 'other' || at < 0 || !match(s, /--lua-desync=/) || match(s, /[|;&$`(){}\\]/)) return;
	s = substr(s, at);
	n++;
	print('@@', origin, '/', n, '\t', kind ?? guess(s), '\t', s, '\n');
}

function walk(v, kind) {
	if (type(v) == 'array') {
		if (length(v) && length(filter(v, is_opt)) == length(v)) {
			if (length(filter(v, s => index(trim(s), ' ') >= 0)))
				for (let s in v) emit(kind, s);
			else
				emit(kind, join(' ', map(v, s => trim(s))));
			return;
		}
		for (let x in v) walk(x, kind);
	}
	else if (type(v) == 'object') {
		let k = declared(v) ?? kind;
		for (let key in v) {
			let x = v[key];
			if (type(x) == 'string') emit(k, x);
			else walk(x, k);
		}
	}
}

walk(doc, null);
