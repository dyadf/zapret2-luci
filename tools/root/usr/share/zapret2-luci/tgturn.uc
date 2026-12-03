import * as socket from 'socket';
import * as fs from 'fs';

const MDK = [ 0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501, 0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821, 0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8, 0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a, 0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70, 0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665, 0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1, 0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391 ];
function rol(x, n) { return ((x << n) | (x >> (32 - n))) & 0xffffffff; }

function sha1(m) {
	let ml = length(m), h0 = 0x67452301, h1 = 0xefcdab89, h2 = 0x98badcfe, h3 = 0x10325476, h4 = 0xc3d2e1f0;
	let pad = m + chr(0x80);
	while ((length(pad) % 64) != 56) pad += chr(0);
	let bl = ml * 8;
	pad += chr(0, 0, 0, 0, (bl >> 24) & 255, (bl >> 16) & 255, (bl >> 8) & 255, bl & 255);
	for (let o = 0; o < length(pad); o += 64) {
		let w = [];
		for (let i = 0; i < 16; i++) w[i] = (ord(pad, o + i * 4) << 24) | (ord(pad, o + i * 4 + 1) << 16) | (ord(pad, o + i * 4 + 2) << 8) | ord(pad, o + i * 4 + 3);
		for (let i = 16; i < 80; i++) w[i] = rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
		let a = h0, b = h1, c = h2, d = h3, e = h4;
		for (let i = 0; i < 80; i++) {
			let f, k;
			if (i < 20) { f = (b & c) | ((~b) & d); k = 0x5a827999; }
			else if (i < 40) { f = b ^ c ^ d; k = 0x6ed9eba1; }
			else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8f1bbcdc; }
			else { f = b ^ c ^ d; k = 0xca62c1d6; }
			let t = (rol(a, 5) + (f & 0xffffffff) + e + k + w[i]) & 0xffffffff;
			e = d; d = c; c = rol(b, 30); b = a; a = t;
		}
		h0 = (h0 + a) & 0xffffffff; h1 = (h1 + b) & 0xffffffff; h2 = (h2 + c) & 0xffffffff; h3 = (h3 + d) & 0xffffffff; h4 = (h4 + e) & 0xffffffff;
	}
	let out = '';
	for (let h in [ h0, h1, h2, h3, h4 ]) out += chr((h >> 24) & 255, (h >> 16) & 255, (h >> 8) & 255, h & 255);
	return out;
}

function hmac_sha1(key, msg) {
	if (length(key) > 64) key = sha1(key);
	while (length(key) < 64) key += chr(0);
	let ip = '', op = '';
	for (let i = 0; i < 64; i++) { ip += chr(ord(key, i) ^ 0x36); op += chr(ord(key, i) ^ 0x5c); }
	return sha1(op + sha1(ip + msg));
}

function md5(m) {
	const S = [ 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21 ];
	let K = MDK;
	let a0 = 0x67452301, b0 = 0xefcdab89, c0 = 0x98badcfe, d0 = 0x10325476, ml = length(m);
	let pad = m + chr(0x80);
	while ((length(pad) % 64) != 56) pad += chr(0);
	let bl = ml * 8;
	pad += chr(bl & 255, (bl >> 8) & 255, (bl >> 16) & 255, (bl >> 24) & 255, 0, 0, 0, 0);
	for (let o = 0; o < length(pad); o += 64) {
		let M = [];
		for (let i = 0; i < 16; i++) M[i] = ord(pad, o + i * 4) | (ord(pad, o + i * 4 + 1) << 8) | (ord(pad, o + i * 4 + 2) << 16) | (ord(pad, o + i * 4 + 3) << 24);
		let A = a0, B = b0, C = c0, D = d0;
		for (let i = 0; i < 64; i++) {
			let F, g;
			if (i < 16) { F = (B & C) | ((~B) & D); g = i; }
			else if (i < 32) { F = (D & B) | ((~D) & C); g = (5 * i + 1) % 16; }
			else if (i < 48) { F = B ^ C ^ D; g = (3 * i + 5) % 16; }
			else { F = C ^ (B | ((~D) & 0xffffffff)); g = (7 * i) % 16; }
			F = (F + A + K[i] + M[g]) & 0xffffffff;
			A = D; D = C; C = B;
			B = (B + rol(F, S[i])) & 0xffffffff;
		}
		a0 = (a0 + A) & 0xffffffff; b0 = (b0 + B) & 0xffffffff; c0 = (c0 + C) & 0xffffffff; d0 = (d0 + D) & 0xffffffff;
	}
	let out = '';
	for (let h in [ a0, b0, c0, d0 ]) out += chr(h & 255, (h >> 8) & 255, (h >> 16) & 255, (h >> 24) & 255);
	return out;
}


const STAT = ARGV[0];
const IDLE = 90, RTO = 800, TRIES = 6, MAXA = 48, MAXQ = 64, REFRESH = 300000, PERM = 240000;
let us = null, LPORT = 18790, SRV = null, CF = null, DEF = null, CHECK = null, allocs = {}, order = [];
let stat = { allocs: 0, ready: 0, failed: 0, up: 0, down: 0, nodst: 0 };

function now() { let t = clock(true); return t[0] * 1000 + int(t[1] / 1000000); }
function hex(d, k) { let o = ''; for (let i = 0; i < length(d) && i < k; i++) o += sprintf('%02x', ord(d, i)); return o; }
function u16(v) { return chr((v >> 8) & 255, v & 255); }
function g16(s, o) { return (ord(s, o) << 8) | ord(s, o + 1); }

for (let i = 1; i < length(ARGV); i++) {
	let m = match(ARGV[i], /^T=([A-Za-z0-9.-]+):([0-9]+)$/);
	if (m) {
		let ai = socket.addrinfo(m[1], m[2], { family: socket.AF_INET, socktype: socket.SOCK_DGRAM });
		if (ai && ai[0]) SRV = { address: ai[0].addr.address, port: +m[2] };
		continue;
	}
	m = match(ARGV[i], /^Cf=(.+)$/);
	if (m) { CF = m[1]; continue; }
	m = match(ARGV[i], /^L=([0-9]+)$/);
	if (m) { LPORT = +m[1]; continue; }
	m = match(ARGV[i], /^O=([0-9.]+):([0-9]+)$/);
	if (m) { DEF = { address: m[1], port: +m[2] }; continue; }
	m = match(ARGV[i], /^X=([0-9.:,]+)$/);
	if (m) { CHECK = []; for (let p in split(m[1], ',')) { let q = match(p, /^([0-9.]+):([0-9]+)$/); if (q) push(CHECK, { address: q[1], port: +q[2] }); } }
}
if (!SRV) { print('no TURN server\n'); exit(1); }

function creds() {
	let f = fs.open(CF, 'r'), l = f ? f.read('line') : null;
	if (f) f.close();
	let m = match(trim(l ?? ''), /^([A-Za-z0-9+\/=:._-]+) ([A-Za-z0-9+\/=:._-]+)$/);
	return m ? { user: m[1], pass: m[2] } : null;
}

function xaddr(a) {
	let ip = split(a.address, '.'), p = a.port ^ 0x2112;
	return chr(0, 1, p >> 8, p & 255, +ip[0] ^ 0x21, +ip[1] ^ 0x12, +ip[2] ^ 0xa4, +ip[3] ^ 0x42);
}
function rxaddr(v) {
	if (length(v) < 8 || ord(v, 1) != 1) return null;
	return { address: sprintf('%d.%d.%d.%d', ord(v, 4) ^ 0x21, ord(v, 5) ^ 0x12, ord(v, 6) ^ 0xa4, ord(v, 7) ^ 0x42), port: g16(v, 2) ^ 0x2112 };
}
function attr(t, v) { let pad = (4 - (length(v) & 3)) & 3; return u16(t) + u16(length(v)) + v + substr(chr(0, 0, 0), 0, pad); }
function attrs(m) {
	let r = {}, o = 20, n = 20 + g16(m, 2);
	if (n > length(m)) n = length(m);
	while (o + 4 <= n) {
		let t = g16(m, o), l = g16(m, o + 2);
		if (!(t in r)) r[t] = substr(m, o + 4, l);
		o += 4 + ((l + 3) & ~3);
	}
	return r;
}
let RND = fs.open('/dev/urandom', 'r');
function tid() { return RND.read(12); }

function msg(a, type, body, auth) {
	let id = tid();
	if (auth && a.key) {
		body += attr(0x0006, a.user) + attr(0x0014, a.realm) + attr(0x0015, a.nonce);
		let pre = u16(type) + u16(length(body) + 24) + chr(0x21, 0x12, 0xa4, 0x42) + id + body;
		body += attr(0x0008, hmac_sha1(a.key, pre));
	}
	return { id, data: u16(type) + u16(length(body)) + chr(0x21, 0x12, 0xa4, 0x42) + id + body };
}

function request(a, t, kind, peer, body) {
	let m = msg(a, kind == 'alloc' ? 0x0003 : kind == 'perm' ? 0x0008 : 0x0004, body, a.key != null);
	a.pend[m.id] = { kind, peer, body, data: m.data, t, n: 1 };
	a.s.send(m.data);
}

function body_of(kind, peer, life) {
	if (kind == 'alloc') return attr(0x0019, chr(17, 0, 0, 0));
	if (kind == 'perm') return attr(0x0012, xaddr({ address: peer, port: 0 }));
	return attr(0x000d, chr(0, 0, (life >> 8) & 255, life & 255));
}

function fail(a, why) {
	if (a.st != 'dead') { a.st = 'dead'; a.note = why; a.dead = now(); stat.failed++; }
}

function newalloc(k, from, t) {
	let c = creds();
	let s = socket.create(socket.AF_INET, socket.SOCK_DGRAM | socket.SOCK_NONBLOCK, 0);
	let a = { k, dev: from, s, st: 'alloc', user: c ? c.user : '', pass: c ? c.pass : '', realm: null, nonce: null, key: null, relay: '-', pend: {}, perms: {}, q: {}, rs: {}, up: 0, down: 0, note: '-', seen: t, ref: t, dead: 0, res: {} };
	allocs[k] = a; push(order, k); stat.allocs++;
	if (!c) { fail(a, 'no-credentials'); return a; }
	if (!s || !s.connect(SRV)) { fail(a, 'socket'); return a; }
	request(a, t, 'alloc', null, body_of('alloc'));
	return a;
}

function send_data(a, peer, d) {
	let m = msg(a, 0x0016, attr(0x0012, xaddr(peer)) + attr(0x0013, d), false);
	a.s.send(m.data);
	a.up++; stat.up++;
}

function want_perm(a, ip, t) {
	let p = a.perms[ip];
	if (p && (p.st == 'ok' || p.st == 'pend')) return;
	a.perms[ip] = { st: 'pend', t };
	if (a.st == 'ready') request(a, t, 'perm', ip, body_of('perm', ip));
}

function replysock(a, peer) {
	let k = peer.address + ':' + peer.port;
	if (k in a.rs) return a.rs[k];
	let r = socket.create(socket.AF_INET, socket.SOCK_DGRAM | socket.SOCK_NONBLOCK, 0);
	if (r) {
		r.setopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1);
		r.setopt(socket.IPPROTO_IP, socket.IP_TRANSPARENT, 1);
		if (!r.bind(peer)) { r.close(); r = null; }
	}
	a.rs[k] = r;
	return r;
}

function on_turn(a, d, t) {
	if (length(d) < 20 || hex(substr(d, 4, 4), 4) != '2112a442') return;
	let type = g16(d, 0), id = substr(d, 8, 12), at = attrs(d);
	if (type == 0x0017) {
		let peer = rxaddr(at[0x0012] ?? ''), data = at[0x0013];
		if (!peer || data == null) return;
		a.down++; stat.down++;
		if (CHECK) { a.res[peer.address + ':' + peer.port] = sprintf('answer %d bytes type %s', length(data), hex(data, 2)); return; }
		let r = replysock(a, peer) ?? us;
		r.send(data, 0, a.dev);
		return;
	}
	let p = a.pend[id];
	if (!p) return;
	delete a.pend[id];
	let cls = type & 0x0110;
	if (cls == 0x0100) {
		if (p.kind == 'alloc') {
			let r = rxaddr(at[0x0016] ?? '');
			a.relay = r ? r.address + ':' + r.port : '?';
			a.st = 'ready'; a.ref = t; a.note = 'ready'; stat.ready++;
			for (let ip in a.perms) if (a.perms[ip].st == 'pend') request(a, t, 'perm', ip, body_of('perm', ip));
		} else if (p.kind == 'perm') {
			a.perms[p.peer] = { st: 'ok', t };
			for (let x in (a.q[p.peer] ?? [])) send_data(a, x.peer, x.d);
			delete a.q[p.peer];
		} else a.ref = t;
		return;
	}
	if (cls == 0x0110) {
		let e = at[0x0009] ?? '', code = length(e) >= 4 ? (ord(e, 2) & 7) * 100 + ord(e, 3) : 0;
		if ((code == 401 || code == 438) && at[0x0014] != null && at[0x0015] != null && (code == 438 || a.key == null)) {
			a.realm = at[0x0014]; a.nonce = at[0x0015];
			if (a.key == null) a.key = md5(a.user + ':' + a.realm + ':' + a.pass);
			request(a, t, p.kind, p.peer, p.body);
			return;
		}
		let why = sprintf('%s-%d%s', p.kind, code, length(e) > 4 ? '-' + replace(substr(e, 4, 40), /[^A-Za-z0-9]+/g, '_') : '');
		if (p.kind == 'perm') { a.perms[p.peer] = { st: 'denied', t }; a.note = why; delete a.q[p.peer]; }
		else fail(a, why);
	}
}

function save() {
	if (!STAT) return;
	let f = fs.open(STAT + '.new', 'w');
	if (!f) return;
	f.write(sprintf('%d %d %d %d %d %d %d\n', time(), stat.allocs, stat.ready, stat.failed, stat.up, stat.down, stat.nodst));
	for (let k in order) {
		let a = allocs[k];
		if (!a) continue;
		let pl = [];
		for (let ip in a.perms) push(pl, ip + '=' + a.perms[ip].st);
		f.write(sprintf('flow %s %s %s %d %d %s %s\n', k, a.st, a.relay, a.up, a.down, length(pl) ? join(',', pl) : '-', a.note));
	}
	f.close();
	fs.rename(STAT + '.new', STAT);
}

function drop(k) {
	let a = allocs[k];
	if (!a) return;
	if (a.s) {
		if (a.st == 'ready') { let m = msg(a, 0x0004, body_of('refresh', null, 0), true); a.s.send(m.data); }
		a.s.close();
	}
	for (let r in a.rs) if (a.rs[r]) a.rs[r].close();
	delete allocs[k];
	order = filter(order, x => x != k);
}

function timers(t) {
	for (let k in order) {
		let a = allocs[k];
		if (!a) continue;
		if (a.st == 'dead') { if (t - a.dead > 10000) drop(k); continue; }
		for (let id in a.pend) {
			let p = a.pend[id];
			if (t - p.t < RTO * p.n) continue;
			if (p.n >= TRIES) { delete a.pend[id]; if (p.kind == 'alloc') fail(a, 'no-answer-from-turn'); else if (p.kind == 'perm') a.perms[p.peer] = { st: 'timeout', t }; continue; }
			p.n++; a.s.send(p.data);
		}
		if (a.st != 'ready') continue;
		if (t - a.ref > REFRESH) { a.ref = t; request(a, t, 'refresh', null, body_of('refresh', null, 600)); }
		for (let ip in a.perms) {
			let p = a.perms[ip];
			if (p.st == 'ok' && t - p.t > PERM) { p.st = 'pend'; p.t = t; request(a, t, 'perm', ip, body_of('perm', ip)); }
		}
		if (!CHECK && t - a.seen > IDLE * 1000) drop(k);
	}
}

if (CHECK) {
	let a = newalloc('check', null, now()), end = now() + 9000, sent = false;
	for (let p in CHECK) want_perm(a, p.address, now());
	while (now() < end && a.st != 'dead') {
		let r = socket.poll(200, [ a.s, socket.POLLIN ]);
		let t = now();
		if (r && r[0] && (r[0][1] & socket.POLLIN)) for (let d = a.s.recv(4096); d; d = a.s.recv(4096, socket.MSG_DONTWAIT)) on_turn(a, d, t);
		if (!sent && a.st == 'ready') {
			let ok = 0;
			for (let p in CHECK) if (a.perms[p.address] && a.perms[p.address].st != 'pend') ok++;
			if (ok == length(CHECK)) {
				sent = true;
				for (let p in CHECK) if (a.perms[p.address].st == 'ok') send_data(a, p, chr(0, 1, 0, 0, 0x21, 0x12, 0xa4, 0x42) + tid());
				end = now() + 4000;
			}
		}
		timers(t);
	}
	printf('turn server %s:%d: %s, relay address %s\n', SRV.address, SRV.port, a.st == 'dead' ? 'FAILED ' + a.note : a.st, a.relay);
	for (let p in CHECK) {
		let pm = a.perms[p.address];
		printf('  %s:%d permission %s, %s\n', p.address, p.port, pm ? pm.st : '-', a.res[p.address + ':' + p.port] ?? 'no answer');
	}
	if (a.s && a.st == 'ready') { let m = msg(a, 0x0004, body_of('refresh', null, 0), true); a.s.send(m.data); }
	exit(0);
}

us = socket.create(socket.AF_INET, socket.SOCK_DGRAM | socket.SOCK_NONBLOCK, 0);
if (!us) { print('no socket\n'); exit(1); }
us.setopt(socket.IPPROTO_IP, socket.IP_TRANSPARENT, 1);
us.setopt(socket.IPPROTO_IP, socket.IP_RECVORIGDSTADDR, 1);
if (!us.bind({ address: '0.0.0.0', port: LPORT })) { print('bind failed\n'); exit(1); }

let last = 0;
save();
while (true) {
	let set = [ [ us, socket.POLLIN ] ], who = [ null ];
	for (let k in order) { let a = allocs[k]; if (a && a.s && a.st != 'dead') { push(set, [ a.s, socket.POLLIN ]); push(who, a); } }
	let r = socket.poll(200, ...set) ?? [], t = now();
	if (r[0] && (r[0][1] & socket.POLLIN)) {
		for (let i = 0; i < 64; i++) {
			let m = us.recvmsg(2048, 128, socket.MSG_DONTWAIT);
			if (!m || !m.address || m.data == null) break;
			let o = null;
			for (let x in (m.ancillary ?? [])) if (x && x.data && x.data.address && x.data.port != LPORT) o = x.data;
			if (!o) o = DEF;
			if (!o) { stat.nodst++; continue; }
			let k = m.address.address + ':' + m.address.port, a = allocs[k];
			if (a && a.st == 'dead' && t - a.dead > 5000) { drop(k); a = null; }
			if (!a) {
				if (length(order) >= MAXA) drop(order[0]);
				a = newalloc(k, { address: m.address.address, port: m.address.port }, t);
			}
			if (a.st == 'dead') continue;
			a.seen = t;
			let peer = { address: o.address, port: o.port }, pm = a.perms[o.address];
			if (pm && pm.st == 'ok') { send_data(a, peer, m.data); continue; }
			if (!a.q[o.address]) a.q[o.address] = [];
			if (length(a.q[o.address]) < MAXQ) push(a.q[o.address], { peer, d: m.data });
			want_perm(a, o.address, t);
		}
	}
	for (let i = 1; i < length(r); i++) {
		let a = who[i];
		if (!a || !a.s || !(r[i][1] & socket.POLLIN)) continue;
		for (let j = 0; j < 64; j++) {
			let d = a.s.recv(4096, socket.MSG_DONTWAIT);
			if (!d) break;
			on_turn(a, d, t);
		}
	}
	timers(t);
	if (t - last >= 3000) { last = t; save(); }
}
