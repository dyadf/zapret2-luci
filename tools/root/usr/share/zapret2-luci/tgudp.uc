import * as socket from 'socket';
import * as fs from 'fs';

const STAT = ARGV[0];
const IDLE = 60, CONN_MS = 1500, UP_MS = 4000, MAXFLOW = 64, MAXPEND = 65536;
let WKS = [], UPORT = 80, LPORT = 18790, DEF = null, wnext = 0, flows = {}, order = [];
let stat = { flows: 0, opened: 0, failed: 0, up: 0, down: 0, nodst: 0 };

function now() { let t = clock(true); return t[0] * 1000 + int(t[1] / 1000000); }
function hex(d, k) { let o = ''; for (let i = 0; i < length(d) && i < k; i++) o += sprintf('%02x', ord(d, i)); return o; }

for (let i = 1; i < length(ARGV); i++) {
	let m = match(ARGV[i], /^Wf=(.+)$/);
	if (m) {
		let f = fs.open(m[1], 'r');
		for (let l = f ? f.read('line') : null; l; l = f.read('line')) {
			let w = match(l, /^([A-Za-z0-9.-]+) ([0-9.]+) ([A-Za-z0-9]+)/);
			if (w && length(WKS) < 16) push(WKS, { domain: w[1], ip: w[2], key: w[3], bad: 0 });
		}
		if (f) f.close();
		continue;
	}
	m = match(ARGV[i], /^P=([0-9]+)$/);
	if (m) { UPORT = +m[1]; continue; }
	m = match(ARGV[i], /^L=([0-9]+)$/);
	if (m) { LPORT = +m[1]; continue; }
	m = match(ARGV[i], /^O=([0-9.]+):([0-9]+)$/);
	if (m) DEF = { ip: m[1], port: +m[2] };
}
if (!length(WKS)) { print('no worker\n'); exit(1); }

let us = socket.create(socket.AF_INET, socket.SOCK_DGRAM | socket.SOCK_NONBLOCK, 0);
if (!us || !us.bind({ address: '0.0.0.0', port: LPORT })) { print('bind failed\n'); exit(1); }

function orig(ip, port) {
	let f = fs.open('/proc/net/nf_conntrack', 'r');
	if (!f) return DEF;
	let re = regexp('^ipv4 +2 udp .* src=' + ip + ' dst=([0-9.]+) sport=' + port + ' dport=([0-9]+) '), r = null;
	for (let l = f.read('line'); l; l = f.read('line')) {
		let m = match(l, re);
		if (m && m[2] != '' + LPORT) { r = { ip: m[1], port: +m[2] }; break; }
	}
	f.close();
	return r ?? DEF;
}

function save() {
	if (!STAT) return;
	let f = fs.open(STAT + '.new', 'w');
	if (!f) return;
	f.write(sprintf('%d %d %d %d %d %d %d\n', time(), stat.flows, stat.opened, stat.failed, stat.up, stat.down, stat.nodst));
	for (let k in order) {
		let x = flows[k];
		if (x) f.write(sprintf('flow %s %s:%d %s %s %d %d %d %s %s\n', k, x.dip, x.dport, x.mode, x.st, x.up, x.down, x.hello, x.first, x.note));
	}
	f.close();
	fs.rename(STAT + '.new', STAT);
}

function frame(d) {
	let n = length(d);
	return (n < 126 ? chr(0x82, 0x80 | n) : chr(0x82, 0xfe, n >> 8, n & 0xff)) + chr(0, 0, 0, 0) + d;
}

function wrap(x, d) {
	if (x.mode == 'turn') {
		let pad = (4 - (length(d) & 3)) & 3;
		return d + substr(chr(0, 0, 0), 0, pad);
	}
	let pre = '';
	if (!x.pro) { x.pro = true; pre = chr(0xee, 0xee, 0xee, 0xee); }
	if (length(d) >= 32 && hex(substr(d, 16, 12), 12) == 'ffffffffffffffffffffffff') { d = substr(d, 0, 16) + chr(0, 0, 0, 0); x.hello++; }
	let n = length(d);
	return pre + chr(n & 0xff, (n >> 8) & 0xff, (n >> 16) & 0xff, (n >> 24) & 0xff) + d;
}

function connect(x, t) {
	let w = null;
	for (let i = 0; i < length(WKS); i++) {
		let c = WKS[(wnext + i) % length(WKS)];
		if (c.bad && t < c.bad) continue;
		w = c; wnext = (wnext + i) % length(WKS);
		break;
	}
	if (!w) { wnext = (wnext + 1) % length(WKS); w = WKS[wnext]; }
	x.w = w; x.tries++;
	x.s = socket.create(socket.AF_INET, socket.SOCK_STREAM | socket.SOCK_NONBLOCK, 0);
	if (!x.s) return false;
	x.s.setopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1);
	x.s.connect({ address: w.ip, port: UPORT });
	x.st = 'conn'; x.t0 = t; x.rbuf = ''; x.left = 0; x.op = 0; x.hdr = false; x.tbuf = ''; x.pro = false;
	x.obuf = sprintf('GET /%s?h=%s&p=%d HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n', w.key, x.dip, x.dport, w.domain);
	return true;
}

function kill(x, why) {
	if (x.s) { x.s.close(); x.s = null; }
	x.st = 'dead'; x.note = why; x.dead = now();
}

function again(x, t, why) {
	if (x.s) { x.s.close(); x.s = null; }
	if (x.w) x.w.bad = t + 60000;
	if (x.tries >= 3 || !connect(x, t)) { stat.failed++; kill(x, why); }
}

function deliver(x) {
	while (true) {
		let n = length(x.tbuf), k, pad;
		if (n < 4) return;
		if (x.mode == 'turn') {
			k = ((ord(x.tbuf, 0) < 0x40) ? 20 : 4) + (ord(x.tbuf, 2) << 8) + ord(x.tbuf, 3);
			pad = (k + 3) & ~3;
			if (n < k) return;
			if (n < pad) pad = n;
			us.send(substr(x.tbuf, 0, k), 0, x.peer);
			if (x.first == '-') x.first = hex(x.tbuf, 12);
			x.tbuf = substr(x.tbuf, pad);
		} else {
			k = ord(x.tbuf, 0) | (ord(x.tbuf, 1) << 8) | (ord(x.tbuf, 2) << 16) | (ord(x.tbuf, 3) << 24);
			if (k > 65536) { kill(x, 'badframe'); return; }
			if (n < 4 + k) return;
			us.send(substr(x.tbuf, 4, k), 0, x.peer);
			if (x.first == '-') x.first = hex(substr(x.tbuf, 4, k), 12);
			x.tbuf = substr(x.tbuf, 4 + k);
		}
		x.down++; stat.down++;
	}
}

function unframe(x) {
	while (true) {
		if (x.left > 0) {
			let n = length(x.rbuf);
			if (!n) return true;
			if (n > x.left) n = x.left;
			if (x.op == 2 || x.op == 0) x.tbuf += substr(x.rbuf, 0, n);
			else if (x.op == 1 && !x.open) { x.open = true; stat.opened++; x.note = 'tcp-open'; }
			x.rbuf = substr(x.rbuf, n);
			x.left -= n;
			if (x.left) return true;
		}
		if (x.hdr) {
			x.hdr = false;
			if (x.op == 8) return false;
		}
		let n = length(x.rbuf);
		if (n < 2) return true;
		let b1 = ord(x.rbuf, 1), ln = b1 & 0x7f, hl = 2;
		if (ln == 126) {
			if (n < 4) return true;
			ln = (ord(x.rbuf, 2) << 8) | ord(x.rbuf, 3); hl = 4;
		} else if (ln == 127) {
			if (n < 10) return true;
			ln = (ord(x.rbuf, 6) << 24) | (ord(x.rbuf, 7) << 16) | (ord(x.rbuf, 8) << 8) | ord(x.rbuf, 9); hl = 10;
		}
		x.op = ord(x.rbuf, 0) & 0x0f;
		x.left = ln; x.hdr = true;
		x.rbuf = substr(x.rbuf, hl);
	}
}

let last = 0;
save();
while (true) {
	let set = [ [ us, socket.POLLIN ] ], who = [ null ], t = now();
	for (let k in order) {
		let x = flows[k];
		if (!x || !x.s) continue;
		let ev = 0;
		if (x.st == 'conn') ev = socket.POLLOUT;
		else ev = socket.POLLIN | (length(x.obuf) ? socket.POLLOUT : 0);
		push(set, [ x.s, ev ]); push(who, x);
	}
	let r = socket.poll(200, ...set) ?? [];
	t = now();
	if (r[0] && (r[0][1] & socket.POLLIN)) {
		for (let i = 0; i < 64; i++) {
			let from = {};
			let d = us.recv(2048, socket.MSG_DONTWAIT, from);
			if (!d || !from.address) break;
			let k = from.address + ':' + from.port, x = flows[k];
			if (x && x.st == 'dead' && t - x.dead > 5000) x = null;
			if (!x) {
				let o = orig(from.address, from.port);
				if (!o) { stat.nodst++; continue; }
				if (length(order) >= MAXFLOW) { let old = shift(order); if (flows[old] && flows[old].s) flows[old].s.close(); delete flows[old]; }
				let stun = length(d) >= 20 && hex(substr(d, 4, 4), 4) == '2112a442';
				x = { peer: { address: from.address, port: from.port }, dip: o.ip, dport: o.port, mode: stun ? 'turn' : 'refl', s: null, st: 'new', pend: '', obuf: '', up: 0, down: 0, hello: 0, first: '-', note: '-', tries: 0, open: false, seen: t, dead: 0 };
				if (!(k in flows)) push(order, k);
				flows[k] = x;
				stat.flows++;
				if (!connect(x, t)) { stat.failed++; kill(x, 'socket'); }
			}
			if (x.st == 'dead') continue;
			x.seen = t; x.up++; stat.up++;
			let p = wrap(x, d);
			if (x.st == 'open') x.obuf += frame(p);
			else if (length(x.pend) < MAXPEND) x.pend += frame(p);
		}
	}
	for (let i = 1; i < length(r); i++) {
		let ev = r[i][1], x = who[i];
		if (!ev || !x || !x.s) continue;
		if (ev & (socket.POLLERR | socket.POLLNVAL)) { if (x.st == 'open') kill(x, 'error'); else again(x, t, 'connect'); continue; }
		if (x.st == 'conn') {
			if ((ev & socket.POLLHUP) || x.s.getopt(socket.SOL_SOCKET, socket.SO_ERROR)) { again(x, t, 'connect'); continue; }
			if (ev & socket.POLLOUT) x.st = 'hs';
			continue;
		}
		if ((ev & socket.POLLOUT) && length(x.obuf)) {
			let n = x.s.send(x.obuf, socket.MSG_DONTWAIT | socket.MSG_NOSIGNAL);
			if (n !== null) x.obuf = substr(x.obuf, n);
		}
		if (ev & socket.POLLIN) {
			let d = x.s.recv(16384, socket.MSG_DONTWAIT);
			if (d === null) continue;
			if (!length(d)) { if (x.st == 'open') kill(x, 'closed'); else again(x, t, 'closed'); continue; }
			x.rbuf += d;
			if (x.st == 'hs') {
				let e = index(x.rbuf, '\r\n\r\n');
				if (e < 0) continue;
				if (!match(substr(x.rbuf, 0, 16), /^HTTP\/1\.[01] 101/)) { again(x, t, 'refused'); continue; }
				x.rbuf = substr(x.rbuf, e + 4);
				x.st = 'open'; x.w.bad = 0;
				x.obuf = x.pend; x.pend = '';
			}
			if (!unframe(x)) { kill(x, x.open ? 'server-closed' : 'no-tcp'); continue; }
			deliver(x);
		} else if (ev & socket.POLLHUP) { if (x.st == 'open') kill(x, 'closed'); else again(x, t, 'closed'); }
	}
	for (let k in order) {
		let x = flows[k];
		if (!x || x.st == 'dead') continue;
		if (x.st == 'conn' && t - x.t0 > CONN_MS) again(x, t, 'timeout');
		else if (x.st == 'hs' && t - x.t0 > UP_MS) again(x, t, 'timeout');
		else if (t - x.seen > IDLE * 1000) kill(x, 'idle');
	}
	if (t - last >= 3000) { last = t; save(); }
}
