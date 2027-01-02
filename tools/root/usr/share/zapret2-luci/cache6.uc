import * as socket from 'socket';
import * as fs from 'fs';

const STAT = ARGV[0];
const MAXBUF = 262144, IDLE = 90, CONNECT_MS = 5000, MAXCONN = 64;
let delivery = {};
let listeners = [], conns = [], lconns = [], known = {}, LEARN = null, stat = { accepted: 0, connected: 0, failed: 0, up: 0, down: 0, learned: 0 };

function now() { let t = clock(true); return t[0] * 1000 + int(t[1] / 1000000); }

for (let i = 1; i < length(ARGV); i++) {
	let lm = match(ARGV[i], /^L([0-9]+)=(.+)$/);
	if (lm) {
		let l = socket.create(socket.AF_INET, socket.SOCK_STREAM | socket.SOCK_NONBLOCK, 0);
		if (!l) continue;
		l.setopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1);
		if (!l.bind({ address: '0.0.0.0', port: +lm[1] }) || !l.listen(32)) { l.close(); continue; }
		LEARN = lm[2];
		push(listeners, { s: l, learn: true });
		continue;
	}
	let m = match(ARGV[i], /^([0-9]+)(@6)?=([0-9a-fA-F:.]+)$/);
	if (!m) continue;
	let l = socket.create(m[2] ? socket.AF_INET6 : socket.AF_INET, socket.SOCK_STREAM | socket.SOCK_NONBLOCK, 0);
	if (!l) continue;
	l.setopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1);
	if (m[2]) l.setopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1);
	if (!l.bind({ address: m[2] ? '::' : '0.0.0.0', port: +m[1] }) || !l.listen(32)) { l.close(); continue; }
	push(listeners, { s: l, to: m[3], family: index(m[3], ':') >= 0 ? socket.AF_INET6 : socket.AF_INET });
}
if (!length(filter(listeners, x => !x.learn))) { print('no listener\n'); exit(1); }

function save() {
	if (!STAT) return;
	let f = fs.open(STAT + '.new', 'w');
	if (!f) return;
	f.write(sprintf('%d %d %d %d %d %d\n', time(), stat.accepted, stat.connected, stat.failed, stat.up, stat.down));
	f.close();
	fs.rename(STAT + '.new', STAT);
	// Count only bytes successfully written to a LAN client.
	if (trim(fs.readfile('/etc/zapret2-luci/fastfail.ratemode') ?? '') == 'off') delivery = {};
	let t = time(), rows = [];
	for (let ip in delivery) {
		let d = delivery[ip];
		if (t < d.at || t - d.at >= 90) delete delivery[ip];
		else push(rows, sprintf('%s %d %s\n', ip, d.at, '' + d.bytes));
	}
	let path = STAT + '.clients';
	if (!length(rows)) { fs.unlink(path); return; }
	f = fs.open(path + '.new', 'w', 0600);
	if (!f) return;
	f.write(join('', rows));
	f.close();
	fs.rename(path + '.new', path);
}

function sni(b) {
	let n = length(b);
	if (n < 48 || ord(b, 0) != 22 || ord(b, 5) != 1) return null;
	let p = 43;
	p += 1 + ord(b, p);
	if (p + 2 > n) return null;
	p += 2 + ord(b, p) * 256 + ord(b, p + 1);
	if (p + 1 > n) return null;
	p += 1 + ord(b, p);
	if (p + 2 > n) return null;
	let end = p + 2 + ord(b, p) * 256 + ord(b, p + 1);
	if (end > n) end = n;
	p += 2;
	while (p + 4 <= end) {
		let ty = ord(b, p) * 256 + ord(b, p + 1), ln = ord(b, p + 2) * 256 + ord(b, p + 3);
		p += 4;
		if (ty == 0) {
			if (p + 5 > end) return null;
			let nl = ord(b, p + 3) * 256 + ord(b, p + 4);
			if (p + 5 + nl > end) return null;
			return substr(b, p + 5, nl);
		}
		p += ln;
	}
	return null;
}

function learn(c, t) {
	if (c.dead) return;
	c.dead = true;
	let name = sni(c.buf);
	c.c.close();
	if (!name || !LEARN || !match(name, /^rr[0-9]+---sn-[a-z0-9]+-[a-z0-9]+\.googlevideo\.com$/)) return;
	if (known[name] && t - known[name] < 600000) return;
	if (length(known) > 256) known = {};
	known[name] = t;
	let f = fs.open(LEARN, 'a');
	if (!f) return;
	f.write(name + '\n');
	f.close();
	stat.learned++;
}

function drop(c) {
	if (c.dead) return;
	c.dead = true;
	if (c.c) c.c.close();
	if (c.u) c.u.close();
}

function pump(from, to, buf) {
	let d = from.recv(16384, socket.MSG_DONTWAIT);
	if (d === null) return buf;
	if (!length(d)) return false;
	return buf + d;
}

function flush(to, buf) {
	if (!length(buf)) return buf;
	let n = to.send(buf, socket.MSG_DONTWAIT | socket.MSG_NOSIGNAL);
	if (n === null) return buf;
	return substr(buf, n);
}

let last = 0;
save();
while (true) {
	let set = [], who = [], t = now();
	for (let l in listeners) { push(set, [ l.s, socket.POLLIN ]); push(who, { l }); }
	for (let c in lconns) { if (!c.dead) { push(set, [ c.c, socket.POLLIN ]); push(who, { lc: c }); } }
	for (let c in conns) {
		if (c.dead) continue;
		if (!c.ready) { push(set, [ c.u, socket.POLLOUT ]); push(who, { c, side: 'conn' }); continue; }
		let ce = 0, ue = 0;
		if (!c.ceof && length(c.cbuf) < MAXBUF) ce |= socket.POLLIN;
		if (length(c.ubuf)) ce |= socket.POLLOUT;
		if (!c.ueof && length(c.ubuf) < MAXBUF) ue |= socket.POLLIN;
		if (length(c.cbuf)) ue |= socket.POLLOUT;
		push(set, [ c.c, ce ]); push(who, { c, side: 'c' });
		push(set, [ c.u, ue ]); push(who, { c, side: 'u' });
	}
	let r = socket.poll(1000, ...set) ?? [];
	t = now();
	for (let i = 0; i < length(r); i++) {
		let ev = r[i][1], w = who[i];
		if (!ev || !w) continue;
		if (w.l) {
			let a = w.l.s.accept();
			if (!a) continue;
			if (w.l.learn) {
				if (length(lconns) < 32) push(lconns, { c: a, buf: '', t0: t, dead: false }); else a.close();
				continue;
			}
			stat.accepted++;
			let live = length(filter(conns, x => !x.dead));
			let u = live < MAXCONN ? socket.create(w.l.family, socket.SOCK_STREAM | socket.SOCK_NONBLOCK, 0) : null;
			if (!u) { a.close(); stat.failed++; continue; }
			u.connect({ address: w.l.to, port: 443 });
			let peer = a.peername() || {};
			push(conns, { c: a, ip: peer.address, u, cbuf: '', ubuf: '', ready: false, t0: t, seen: t, ceof: false, ueof: false, dead: false });
			continue;
		}
		if (w.lc) {
			let c = w.lc;
			if (c.dead) continue;
			if (ev & socket.POLLIN) {
				let d = c.c.recv(8192, socket.MSG_DONTWAIT);
				if (d === null) continue;
				c.buf += d;
				let n = length(c.buf);
				if (!length(d) || n > 16384 || (n >= 5 && (ord(c.buf, 0) != 22 || n >= 5 + ord(c.buf, 3) * 256 + ord(c.buf, 4)))) learn(c, t);
			} else if (ev & (socket.POLLERR | socket.POLLHUP | socket.POLLNVAL)) learn(c, t);
			continue;
		}
		let c = w.c;
		if (c.dead) continue;
		if (w.side == 'conn') {
			let e = c.u.getopt(socket.SOL_SOCKET, socket.SO_ERROR);
			if ((ev & (socket.POLLERR | socket.POLLHUP)) || e) { stat.failed++; drop(c); continue; }
			if (ev & socket.POLLOUT) { c.ready = true; c.seen = t; stat.connected++; }
			continue;
		}
		if (ev & (socket.POLLERR | socket.POLLNVAL)) { drop(c); continue; }
		if (w.side == 'c') {
			if (ev & socket.POLLIN) {
				let n = length(c.cbuf), b = pump(c.c, c.u, c.cbuf);
				if (b === false) c.ceof = true; else { stat.up += length(b) - n; c.cbuf = b; }
				c.seen = t;
			} else if (ev & socket.POLLHUP) c.ceof = true;
			if (ev & socket.POLLOUT) {
				let n = length(c.ubuf);
				c.ubuf = flush(c.c, c.ubuf);
				n -= length(c.ubuf);
				if (n > 0 && c.ip && (delivery[c.ip] || length(delivery) < 64)) {
					let d = delivery[c.ip] ?? { bytes: 0 };
					d.bytes += n;
					d.at = time();
					delivery[c.ip] = d;
				}
			}
		} else {
			if (ev & socket.POLLIN) {
				let n = length(c.ubuf), b = pump(c.u, c.c, c.ubuf);
				if (b === false) c.ueof = true; else { stat.down += length(b) - n; c.ubuf = b; }
				c.seen = t;
			} else if (ev & socket.POLLHUP) c.ueof = true;
			if (ev & socket.POLLOUT) c.cbuf = flush(c.u, c.cbuf);
		}
	}
	for (let c in conns) {
		if (c.dead) continue;
		if (!c.ready) { if (t - c.t0 > CONNECT_MS) { stat.failed++; drop(c); } continue; }
		if (c.ceof && !length(c.cbuf) && !c.cshut) { c.u.shutdown(socket.SHUT_WR); c.cshut = true; }
		if (c.ueof && !length(c.ubuf) && !c.ushut) { c.c.shutdown(socket.SHUT_WR); c.ushut = true; }
		if ((c.cshut && c.ushut) || t - c.seen > IDLE * 1000) drop(c);
	}
	for (let c in lconns) if (!c.dead && t - c.t0 > 2000) learn(c, t);
	lconns = filter(lconns, x => !x.dead);
	conns = filter(conns, x => !x.dead);
	if (t - last >= 5000) { last = t; save(); }
}
