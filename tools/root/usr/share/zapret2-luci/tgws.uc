import * as socket from 'socket';
import * as fs from 'fs';

const STAT = ARGV[0];
const MAXBUF = 262144, IDLE = 330, INIT_MS = 10000, UP_MS = 2500, CONN_MS = 600, MAXCONN = 384, TRIES = 5, BAD_MS = 60000;
const HEDGE_MS = 750, WORKER_MS = 3000, MAX_RACES = 16;
let racing = 0, races = 0, backupWins = 0;

function now() { let t = clock(true); return t[0] * 1000 + int(t[1] / 1000000); }

let devices = [];
// Keep only bounded, volatile counters. The peer is the LAN source, not a Telegram ID.
function device(ip) {
	if (!ip) return null;
	for (let d in devices) if (d.ip == ip) return d;
	if (length(devices) >= 64) {
		let oldest = -1;
		for (let i = 0; i < length(devices); i++)
			if (!devices[i].active && (oldest < 0 || devices[i].last < devices[oldest].last)) oldest = i;
		if (oldest < 0) return null;
		splice(devices, oldest, 1);
	}
	let d = { ip, routes: {}, errors: {}, active: 0, opened: 0, failed: 0, retries: 0, maxMs: 0, rx: 0, bulk: 0, wins: 0, last: now() };
	push(devices, d);
	return d;
}
let tls = false;
let stallMs = 0, preferred = '', switches = [], selected = '';
let connectionLimit = MAXCONN, bufferLimit = MAXBUF, poolLimit = 2, poolCheck = 0;
const DCS = { '1': true, '2': true, '3': true, '4': true, '5': true, '203': true };
const ORDER = [ 2, 4, 1, 5, 3, 203 ];
const DCIP = { '1': '149.154.175.50', '2': '149.154.167.51', '3': '149.154.175.100', '4': '149.154.167.91', '5': '149.154.171.5', '203': '91.105.192.100' };
let LFILE = null, learned = {}, lread = 0, listeners = [], conns = [], ups = [], UPORT = 80, next = 0, pool = {}, WKS = [], wnext = 0, cls = {}, big = 0, warm = [], POOLN = 2, POOL_AGE = 12000;
let stat = { accepted: 0, opened: 0, failed: 0, refused: 0, up: 0, down: 0, retries: 0, hsn: 0, hsms: 0, hsmax: 0, trials: 0, learned: 0, raw: 0, wmt: 0, warmed: 0, wused: 0, exact: 0 }, bydc = {}, why = { short: 0, tls: 0, http: 0, tag: 0, test: 0, nodc: 0 };


function listen(port, tp) {
	let l = socket.create(socket.AF_INET, socket.SOCK_STREAM | socket.SOCK_NONBLOCK, 0);
	if (!l) return null;
	l.setopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1);
	if (tp) l.setopt(socket.IPPROTO_IP, socket.IP_TRANSPARENT, 1);
	if (!l.bind({ address: '0.0.0.0', port }) || !l.listen(64)) { l.close(); return null; }
	return l;
}

for (let i = 1; i < length(ARGV); i++) {
	if (ARGV[i] == 'TLS') { tls = true; continue; }
	let m = match(ARGV[i], /^([LH])([0-9]+)=([0-9]+)$/);
	if (m) { let l = listen(+m[2]); if (l) push(listeners, { s: l, dc: +m[3], pool: null }); continue; }
	m = match(ARGV[i], /^X([0-9]+)$/);
	if (m) { let l = listen(+m[1], true); if (l) push(listeners, { s: l, dc: 0, pool: null, exact: true }); continue; }
	m = match(ARGV[i], /^Lf=(.+)$/);
	if (m) { LFILE = m[1]; continue; }
	m = match(ARGV[i], /^U([0-9]+)-([0-9]+)(=([0-9]+))?$/);
	if (m) {
		for (let p = +m[1]; p <= +m[2] && p < +m[1] + 256; p++) {
			let l = listen(p);
			if (l) { push(listeners, { s: l, dc: 0, pool: '' + p }); pool['' + p] = { dc: 0, hint: +(m[4] ?? 0) }; }
		}
		continue;
	}
	m = match(ARGV[i], /^D=([A-Za-z0-9.-]+)@([0-9.,]+)$/);
	if (m) { push(ups, { domain: m[1], ips: split(m[2], ','), bad: 0, n: 0 }); continue; }
	m = match(ARGV[i], /^Prefer=([a-z0-9.-]+)$/);
	if (m) { preferred = m[1]; continue; }
	m = match(ARGV[i], /^Wf=(.+)$/);
	if (m) {
		let f = fs.open(m[1], 'r');
		for (let l = f ? f.read('line') : null; l; l = f.read('line')) {
			let w = match(l, /^([A-Za-z0-9.-]+) ([0-9.]+) (!?[A-Za-z0-9]+)( ([A-Za-z0-9.-]+))?/);
			if (w && length(WKS) < 16) push(WKS, { domain: w[1], hh: w[5] || w[1], ips: [ w[2] ], key: w[3], bad: 0, n: 0, wk: true, closes: {}, attempts: 0, tx: 0, rx: 0, failures: 0, latency: 0, first: 0, rate: 0, profiles: { app: {}, media: {}, site: {} } });
		}
		if (f) f.close();
		continue;
	}
	m = match(ARGV[i], /^W=([0-9]+)$/);
	if (m) { POOLN = +m[1]; continue; }
	m = match(ARGV[i], /^S=([1-9][0-9]*)$/);
	if (m) { stallMs = +m[1]; continue; }
	m = match(ARGV[i], /^P=([0-9]+)$/);
	if (m) UPORT = +m[1];
}
if (!length(listeners)) { print('no listener\n'); exit(1); }
if (!length(ups) && !length(WKS)) { print('no upstream\n'); exit(1); }

let SBOX = [];
{
	let p = 1, q = 1;
	while (true) {
		p = (p ^ (p << 1) ^ ((p & 0x80) ? 0x1b : 0)) & 0xff;
		q = (q ^ (q << 1)) & 0xff;
		q = (q ^ (q << 2)) & 0xff;
		q = (q ^ (q << 4)) & 0xff;
		if (q & 0x80) q ^= 0x09;
		let x = q;
		for (let k = 1; k <= 4; k++) x ^= ((q << k) | (q >> (8 - k))) & 0xff;
		SBOX[p] = (x ^ 0x63) & 0xff;
		if (p == 1) break;
	}
	SBOX[0] = 0x63;
}

function subw(w) {
	return (SBOX[(w >> 24) & 0xff] << 24) | (SBOX[(w >> 16) & 0xff] << 16) | (SBOX[(w >> 8) & 0xff] << 8) | SBOX[w & 0xff];
}

function aes256(key, blk) {
	let w = [], rc = 1;
	for (let i = 0; i < 8; i++) w[i] = (ord(key, i * 4) << 24) | (ord(key, i * 4 + 1) << 16) | (ord(key, i * 4 + 2) << 8) | ord(key, i * 4 + 3);
	for (let i = 8; i < 60; i++) {
		let t = w[i - 1];
		if (i % 8 == 0) {
			t = subw(((t << 8) | (t >> 24)) & 0xffffffff) ^ (rc << 24);
			rc = ((rc << 1) ^ ((rc & 0x80) ? 0x1b : 0)) & 0xff;
		} else if (i % 8 == 4) t = subw(t);
		w[i] = (w[i - 8] ^ t) & 0xffffffff;
	}
	let s = [];
	for (let i = 0; i < 16; i++) s[i] = ord(blk, i) ^ ((w[i >> 2] >> (24 - 8 * (i & 3))) & 0xff);
	for (let r = 1; r <= 14; r++) {
		let t = [];
		for (let c = 0; c < 4; c++) for (let j = 0; j < 4; j++) t[c * 4 + j] = SBOX[s[((c + j) & 3) * 4 + j]];
		if (r < 14) {
			for (let c = 0; c < 4; c++) {
				let a0 = t[c * 4], a1 = t[c * 4 + 1], a2 = t[c * 4 + 2], a3 = t[c * 4 + 3];
				let x0 = ((a0 << 1) ^ ((a0 & 0x80) ? 0x1b : 0)) & 0xff, x1 = ((a1 << 1) ^ ((a1 & 0x80) ? 0x1b : 0)) & 0xff;
				let x2 = ((a2 << 1) ^ ((a2 & 0x80) ? 0x1b : 0)) & 0xff, x3 = ((a3 << 1) ^ ((a3 & 0x80) ? 0x1b : 0)) & 0xff;
				s[c * 4] = x0 ^ x1 ^ a1 ^ a2 ^ a3;
				s[c * 4 + 1] = a0 ^ x1 ^ x2 ^ a2 ^ a3;
				s[c * 4 + 2] = a0 ^ a1 ^ x2 ^ x3 ^ a3;
				s[c * 4 + 3] = x0 ^ a0 ^ a1 ^ a2 ^ x3;
			}
		} else s = t;
		for (let i = 0; i < 16; i++) s[i] ^= (w[r * 4 + (i >> 2)] >> (24 - 8 * (i & 3))) & 0xff;
	}
	return s;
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

function ip_dc(ip) {
	if (LFILE && now() - lread > 60000) {
		lread = now(); learned = {};
		let f = fs.open(LFILE, 'r');
		for (let l = f ? f.read('line') : null; l; l = f.read('line')) { let m = match(l, /^([0-9.]+) ([0-9]+)/); if (m) learned[m[1]] = +m[2]; }
		if (f) f.close();
	}
	if (learned[ip]) return learned[ip];
	for (let k in DCIP) if (DCIP[k] == ip) return +k;
	let a = split(ip, '.');
	if (a[0] == '149' && a[1] == '154') {
		let x = +a[2], y = +a[3];
		if (x >= 160 && x <= 163) return 2;
		if (x >= 164 && x <= 166) return 4;
		if (x == 167) return 2;
		if (x == 171) return 5;
		if (x == 175) return y < 100 ? 1 : 3;
	}
	if (a[0] == '91' && a[1] == '108' && +a[2] >= 56 && +a[2] <= 59) return 5;
	if (a[0] == '91' && a[1] == '105') return 203;
	return 0;
}

function ksblock(b, n) {
	let ctr = [];
	for (let i = 0; i < 16; i++) ctr[i] = ord(b, 40 + i);
	let add = n;
	for (let i = 15; i >= 0 && add; i--) { let v = ctr[i] + add; ctr[i] = v & 0xff; add = v >> 8; }
	return aes256(substr(b, 8, 32), chr(...ctr));
}

function key_zero(b, tag) {
	let ks = ksblock(b, 4), off = 68;
	if (tag == 0xef) off = ((ord(b, 64) ^ ks[0]) == 0x7f) ? 68 : 65;
	for (let i = 0; i < 8; i++) if (ord(b, off + i) ^ ks[off - 64 + i]) return false;
	return true;
}

function init_info(b) {
	let ks = ksblock(b, 3);
	let p = [];
	for (let i = 0; i < 8; i++) p[i] = ord(b, 56 + i) ^ ks[8 + i];
	if (p[0] != p[1] || p[1] != p[2] || p[2] != p[3] || (p[0] != 0xef && p[0] != 0xee && p[0] != 0xdd)) return null;
	let dc = p[4] | (p[5] << 8);
	if (dc >= 32768) dc -= 65536;
	return { dc: dc < 0 ? -dc : dc, tag: p[0] };
}

function average(old, sample) { return old ? int((old * 3 + sample) / 4) : sample; }

// Only retain recent bulk destinations, never message data.
let bulk = [], picked = {};
// One sample per device and configured worker, expiring after five minutes.
function route(d, u, t, kind) {
	if (!d || !u || !u.wk) return null;
	let key = (kind || 'app') + ':' + u.domain;
	let r = d.routes[key];
	if (!r || t - r.at > 300000)
		r = d.routes[key] = { at: t, quality: 75 };
	return r;
}

function outcome(c, ok) {
	let r = route(c.dev, c.up, now(), c.media ? 'media' : c.kind);
	if (r) {
		r.at = now();
		r.quality = average(r.quality, ok ? 100 : 0);
	}
}

function delay_ms(c, t) {
	let r = route(c.dev, c.up, t, c.media ? 'media' : c.kind);
	let ms = (r && r.ms) || c.up.latency;
	if (r && (r.quality < 60 || r.late)) return 300;
	if (!ms) return HEDGE_MS;
	let delay = int(ms * 1.5) + 100;
	return delay < 300 ? 300 : (delay > 1000 ? 1000 : delay);
}

function score(u, kind, dev) {
	let p = u.profiles[kind];
	let rate = p.rate, first = p.first || u.first;
	// Fresh download measurements also inform new MTProto destinations.
	if (kind != 'site' && u.profiles.media.at && now() - u.profiles.media.at < 300000)
		rate = u.profiles.media.rate;
	else if (kind == 'media') rate = 0;
	let r = route(dev, u, now(), kind);
	if (r && r.rate) rate = r.rate;
	let weight = kind == 'media' ? 45 : (kind == 'app' ? 20 : 35);
	let success = (u.n + 1.0) / (u.attempts + 1);
	let base = int(weight * (rate ? rate / (rate + 1250000.0) : 0.5) + 25 * success
		+ (50 - weight) * 500 / (500 + (first || 500)) + 15 * (u.n + 1) / (u.n + u.failures + 1)
		+ 10 * 250 / (250 + (u.latency || 250)));
	if (!r) return base;
	let rank = base + int((r.quality - 75) / 3);
	if (r.ms) rank -= int(12 * r.ms / (400 + r.ms));
	// A quick handshake cannot compensate for a measured slow media path.
	if (kind == 'media' && r.rate && r.rate < 500000) rank -= 10;
	return rank < 0 ? 0 : rank;
}

let lastAppPayload = 0, lastSitePayload = 0;
function received(c, n) {
	if (c.raw && !c.mt) lastSitePayload = time();
	else lastAppPayload = time();
	if (c.dev) {
		c.dev.rx += n;
		c.dev.last = now();
		c.lastDownload = c.dev.last;
		c.gapLogged = false;
		if ((c.dn ?? 0) < 65536 && (c.dn ?? 0) + n >= 65536) c.dev.bulk++;
	}
	let u = c.up;
	if (!u.wk) return;
	let t = now(), p = u.profiles[c.kind || (c.mt ? 'app' : 'site')];
	if (!c.firstAt) {
		outcome(c, true);
		c.firstAt = c.sampleAt = t;
		c.sampleBytes = 0;
		let ms = t - c.t0 + 1;
		p.first = average(p.first, ms);
		u.first = average(u.first, ms);
	}
	u.rx += n;
	u.lastPayload = time();
	// Don't count application idle time as download time. A sample must
	// contain several packets and span at least a quarter second.
	if (c.lastRx && t - c.lastRx > 1500) {
		c.sampleAt = t; c.sampleBytes = 0;
		if (c.waiting && t - c.waiting > 1500) {
			u.gaps = (u.gaps ?? 0) + 1;
			if (c.media || c.kind == 'media') outcome(c, false);
		} else u.idleGaps = (u.idleGaps ?? 0) + 1;
	}
	c.lastRx = t;
	c.sampleBytes += n;
	if (c.mt && c.sampleBytes >= 65536 && (!c.media || t - c.media >= 60000)) {
		c.media = t;
		bulk = filter(bulk, x => x.until > t && (x.host != c.rhost || x.ip != c.ip));
		push(bulk, { host: c.rhost, ip: c.ip, until: t + 120000 });
		if (length(bulk) > 64) shift(bulk);
	}
	if (c.media) p = u.profiles.media;
	let elapsed = t - c.sampleAt;
	if (elapsed >= 250 && c.sampleBytes >= 65536) {
		let rate = int(c.sampleBytes * 1000 / elapsed);
		p.rate = p.at && t - p.at > 300000 ? rate : average(p.rate, rate);
		p.at = t;
		u.rate = average(u.rate, rate);
		if (c.media && c.dev) {
			let old = c.dev.mediaSample;
			if (old && old.worker != u.domain && t - old.at < 300000)
				c.dev.transition = { before: old.rate, after: rate, at: t };
			c.dev.mediaSample = { worker: u.domain, rate, at: t };
		}
		let r = route(c.dev, u, t, 'media');
		if (r && c.media) {
			r.rate = average(r.rate, rate);
			outcome(c, true);
		}
		c.sampleBytes = 0; c.sampleAt = t;
	}
}

function worker_ready(u, t) { return t >= (u.bad ?? 0) && t >= (u.stalledUntil ?? 0); }

// Keep a short RAM-only log across relay restarts. Coalesce bursts into
// one atomic write per stats interval and keep old rows out of the counters.
const EVENTS = STAT + '.events';
let events = [], dirtyEvents = false;
// One aggregate per minute, without LAN addresses. Keep counts beyond ring eviction.
let minutes = {};
function count_event(at) {
	let bucket = '' + int(at / 60);
	minutes[bucket] = (minutes[bucket] ?? 0) + 1;
}
if (STAT) {
	let history = fs.open(EVENTS + '.minutes', 'r');
	let minute = int(time() / 60);
	if (history) {
		for (let line = history.read('line'); line; line = history.read('line')) {
			let row = match(line, /^([0-9]+) ([0-9]+)\n$/);
			if (row && +row[1] <= minute && minute - +row[1] < 1440)
				minutes[row[1]] = +row[2];
		}
		history.close();
	}
	let log = fs.open(EVENTS, 'r');
	if (log) {
		for (let line = log.read('line'); line; line = log.read('line')) {
			if (!match(line, /^tggap\|[0-9]+\|[0-9.]+\|[0-9]+\|[0-9]+\|[0-9]+\|[0-9]+\n$/) &&
			    !match(line, /^tgevent\|[0-9]+\|[0-9.]+\|[0-9]+\|[a-z-]+\|[0-9]+\|[A-Za-z0-9.-]+\|[0-9]+\|[0-9]+\|-?[0-9]+\|[0-9]+\|[01]\n$/)) continue;
			if (!history && index(line, 'tgevent|') == 0) count_event(+split(line, '|')[1]);
			push(events, line);
			if (length(events) > 256) shift(events);
		}
		log.close();
	}
}

// Sample large transfers with a pending request once per pause. Log only.
function log_transfer_gap(c, t) {
	if (!c.mt || !c.dev || !c.waiting || !c.lastDownload || c.gapLogged ||
	    c.dn < 65536 || c.ceof || c.ueof || length(c.ubuf) || length(c.cbuf) ||
	    t - c.waiting < 15000 || t - c.lastDownload < 15000) return;
	c.gapLogged = true;
	push(events, sprintf('tggap|%d|%s|%d|%s|%d|%d\n', time(), c.ip, c.peerPort,
		'' + c.dn, t - c.lastDownload, t - c.waiting));
	if (length(events) > 256) shift(events);
	dirtyEvents = true;
}

function save_events() {
	if (!dirtyEvents) return;
	let f = fs.open(EVENTS + '.new', 'w', 0600);
	if (!f) return;
	let data = join('', events);
	let complete = f.write(data) == length(data);
	f.close();
	if (!complete || !fs.rename(EVENTS + '.new', EVENTS)) return;
	let rows = [], minute = int(time() / 60);
	for (let k in minutes) {
		if (+k <= minute && minute - +k < 1440) push(rows, sprintf('%s %d\n', k, minutes[k]));
		else delete minutes[k];
	}
	f = fs.open(EVENTS + '.minutes.new', 'w', 0600);
	if (!f) return;
	data = join('', rows);
	complete = !length(data) || f.write(data) == length(data);
	f.close();
	if (complete && fs.rename(EVENTS + '.minutes.new', EVENTS + '.minutes')) dirtyEvents = false;
}

function save() {
	if (!STAT) return;
	save_events();
	let f = fs.open(STAT + '.new', 'w');
	if (!f) return;
	let live = length(filter(conns, x => !x.dead && x.st == 'relay'));
	f.write(sprintf('%d %d %d %d %d %s %s %d\n', time(), stat.accepted, stat.opened, stat.failed, stat.refused, '' + stat.up, '' + stat.down, live));
	f.write(sprintf('payload %d %d\n', lastAppPayload, lastSitePayload));
	f.write(sprintf('race %d %d\n', races, backupWins));
	devices = filter(devices, d => d.active || now() - d.last < 1800000);
	for (let d in devices) {
		if (d.transition && now() - d.transition.at < 300000)
			f.write(sprintf('rates %s %d %d\n', d.ip, d.transition.before, d.transition.after));
		f.write(sprintf('device %s %d %d %d %d %d %s %d %d\n', d.ip, d.active, d.opened, d.failed, d.retries, d.maxMs, '' + d.rx, d.bulk, d.wins));
		for (let kind in d.errors) {
			let e = d.errors[kind];
			f.write(sprintf('deverr %s %s %d %d %d %s %s\n',
				d.ip, kind, e.count, e.at, e.code, '' + e.rx, e.route));
		}
	}
	for (let k in bydc) f.write(sprintf('dc %s %d\n', k, bydc[k]));
	f.write(sprintf('why %d %d %d %d %d %d\n', why.short, why.tls, why.http, why.tag, why.test, why.nodc));
	f.write(sprintf('hs %d %d %d %d\n', stat.hsn, stat.hsn ? int(stat.hsms / stat.hsn) : 0, stat.hsmax, stat.retries));
	f.write(sprintf('pl %d %d %d\n', stat.warmed, stat.wused, stat.exact));
	for (let k in cls) f.write(sprintf('cl %s %d\n', k, cls[k]));
	f.write(sprintf('big %d\n', big));
	f.write(sprintf('tr %d %d\n', stat.trials, stat.learned));
	f.write(sprintf('raw %d %d\n', stat.raw, stat.wmt));
	for (let k in pool) if (pool[k].dc) f.write(sprintf('learn %s %d\n', k, pool[k].dc));
	for (let u in ups) f.write(sprintf('up %s %d %d\n', u.domain, u.n, u.bad ? 1 : 0));
	for (let entry in switches) f.write(entry + '\n');
	for (let u in WKS) {
		f.write(sprintf('timing %s %d %d %d\n', u.domain, u.idleGaps || 0, u.profiles.app.first || 0, u.profiles.media.first || 0));
		f.write(sprintf('health %s %d %d %d %d %d %d %d\n', u.domain, score(u, 'media'), u.profiles.media.rate || 0, u.gaps || 0, u.pings || 0, u.pongs || 0, u.slow || 0, u.timeouts || 0));
		f.write(sprintf('quality %s %d %d %d %d %d %s %s %d %d %d %d %d\n', u.domain, u.attempts, u.n, u.latency, u.first, u.rate, '' + u.tx, '' + u.rx, score(u, 'app'), score(u, 'site'), worker_ready(u, now()) ? 1 : 0, u.domain == selected ? 1 : 0, u.lastPayload || 0));
		f.write(sprintf('wk %s %d %d\n', u.domain, u.n, u.bad ? 1 : 0));
		for (let k in u.closes) f.write(sprintf('wkcl %s %s %d\n', u.domain, k, u.closes[k]));
	}
	f.close();
	fs.rename(STAT + '.new', STAT);
}

function cancel_backup(c) {
	if (!c.alt) return;
	c.alt.u.close();
	c.alt = null;
	racing--;
}

// One bounded bucket per reason. Never retain free-form WebSocket close text.
function device_error(c, kind, code) {
	if (!c.dev) return;
	let errors = c.dev.errors;
	errors[kind] = {
		count: (errors[kind] ? errors[kind].count : 0) + 1,
		at: time(), code: code > 0 ? code : 0, rx: c.dn ?? 0,
		route: c.up ? c.up.domain : '-'
	};
	let e = errors[kind], t = now();
	count_event(e.at);
	push(events, sprintf('tgevent|%d|%s|%d|%s|%d|%s|%d|%s|%d|%d|%d\n',
		e.at, c.ip, c.peerPort, kind, e.code, e.route, t - c.ti, '' + e.rx,
		c.lastDownload ? t - c.lastDownload : -1, length(c.ubuf), c.backup ? 1 : 0));
	if (length(events) > 256) shift(events);
	dirtyEvents = true;
}

function drop(c, failure) {
	if (c.dead) return;
	c.dead = true;
	cancel_backup(c);
	if (c.dev) {
		c.dev.active--;
		c.dev.last = now();
		if (!c.opened) {
			c.dev.failed++;
			device_error(c, failure || 'setup', 0);
		}
	}
	if (c.c) c.c.close();
	if (c.u) c.u.close();
}

function ended(c, why) {
	if (c.dead || c.st != 'relay') return drop(c);
	let k = (c.raw ? (c.mt ? 'wk-' : 'site-') : 'pub-') + why;
	cls[k] = (cls[k] ?? 0) + 1;
	if (why == 'error-c' || why == 'error-u' || why == 'stall' ||
	    why == 'no-payload' || why == 'bad-frame' || why == 'server-tcp')
		device_error(c, why, c.sockerr);
	else if (c.cc && why == 'server-' + c.cc) {
		let code = +substr(c.cc, 0, 4);
		if (code != 1000 && code != 1001) device_error(c, 'ws-close', code);
	}
	if (c.up && c.up.wk) {
		let reason = why;
		if (why == 'error-u' && c.sockerr > 0 && c.sockerr < 256) reason += '-' + c.sockerr;
		if (c.cc && why == 'server-' + c.cc) {
			let known = match(c.cc, /^(1000-eof|1011-(connect|read|write)|10(0[0-9]|1[0-5]))($|-)/);
			reason = known ? 'server-' + known[1] : 'server-close';
		}
		if (why == 'stall' || why == 'error-u' || why == 'bad-frame' || index(reason, 'server-1011') == 0) { c.up.failures++; outcome(c, false); }
		c.up.closes[reason] = (c.up.closes[reason] ?? 0) + 1;
	}
	if (why != 'client' && why != 'idle' && (c.dn ?? 0) > big) big = c.dn;
	drop(c);
}

let entropy = fs.open('/dev/urandom', 'r');
function nonce(n) {
	let buf = entropy && entropy.read(n);
	if (!buf || length(buf) != n) die('WebSocket random source unavailable');
	return buf;
}

// RFC 6455 section 5.3. Keep temporary strings small on low-memory routers.
function masked(op, d) {
	let key = nonce(4), n = length(d);
	let out = (n < 126 ? chr(op, 128 | n) : chr(op, 254, n >> 8, n & 255)) + key;
	let a = ord(key, 0), b = ord(key, 1), e = ord(key, 2), f = ord(key, 3);
	let parts = [out], chunk = '', i = 0;
	for (; i + 4 <= n; i += 4) {
		chunk += chr(ord(d,i) ^ a, ord(d,i+1) ^ b, ord(d,i+2) ^ e, ord(d,i+3) ^ f);
		if (length(chunk) >= 512) { push(parts, chunk); chunk = ''; }
	}
	for (; i < n; i++) chunk += chr(ord(d,i) ^ ord(key,i % 4));
	push(parts, chunk);
	return join('', parts);
}

function switch_stalled(c, t) {
	if (!c.up.wk || c.ceof || c.ueof || length(c.ubuf)) return;
	let u = c.up, timeout = stallMs || (u.first ? 8000 + u.first * 8 : 30000);
	let overdue = c.mt && c.waiting && t - c.waiting >= (timeout > 30000 ? 30000 : timeout);
	// A Pong proves the tunnel is alive, not that Telegram sent a reply.
	// Don't discard a healthy chat for sending a one-way acknowledgement.
	if (c.pingAt && c.lastRx && c.lastRx >= c.pingAt) {
		c.ping = null; c.previousPing = null; c.pingAt = 0;
	}
	if (c.pingAt && t - c.pingAt >= (stallMs || 6000)) {
		if (!c.previousPing) {
			if (length(c.cbuf)) return;
			c.previousPing = c.ping;
			c.ping = nonce(8); c.pingAt = 0;
			c.cbuf = masked(0x89, c.ping);
			return;
		}
		u.timeouts = (u.timeouts ?? 0) + 1;
		u.stalledUntil = t + BAD_MS;
		ended(c, 'stall');
		return;
	}
	if (c.ping || length(c.cbuf)) return;
	if (overdue && c.checked && !c.got && t - c.waiting > 60000) {
		// The socket responds to Ping but the first MTProto exchange never arrived.
		ended(c, 'no-payload');
		return;
	}
	if (overdue && !c.checked) {
		u.slow = (u.slow ?? 0) + 1;
		c.checked = true;
	} else if (t - c.seen < 45000 || (c.lastPing && t - c.lastPing < 45000)) return;
	c.ping = nonce(8);
	c.cbuf = masked(0x89, c.ping);
}

function frame(d) {
	let out = '';
	for (let i = 0; i < length(d); i += 32768)
		out += masked(0x82, substr(d, i, 32768));
	return out;
}

function upstream(c, t) {
	let u = null;
	if (c.raw) {
		let kind = c.mt ? 'app' : 'site';
		if (c.mt) for (let item in bulk) {
			if (item.until > t && item.host == c.rhost && item.ip == c.ip) { kind = 'media'; break; }
		}
		let best = -1, pick = picked[kind] ?? wnext;
		let start = pick;
		for (let i = 0; i < length(WKS); i++) {
			let idx = (start + i) % length(WKS), x = WKS[idx];
			if (x == c.exclude || !worker_ready(x, t)) continue;
			let rank = x.domain == preferred ? 200 : score(x, kind, c.dev);
			// Occasionally sample a recovered or unused route on a new connection.
			if (!preferred && stat.opened && stat.opened % 20 == 0 && x != WKS[start] && (!x.last || t - x.last > 60000)) rank = 120;
			if (rank > best + (u ? 3 : 0)) { best = rank; pick = idx; u = x; }
		}
		if (!u) {
			if (c.exclude || !c.mt || !length(ups) || !DCS['' + c.dc]) return false;
			c.raw = false; c.nowk = true;
			return upstream(c, t);
		}
		c.kind = kind;
		c.pick = pick;
		u.attempts++; u.last = t;
	}
	for (let i = 0; !u && i < length(ups); i++) {
		let x = ups[(next + i) % length(ups)];
		if (x.bad && t < x.bad) continue;
		u = x; next = (next + i) % length(ups);
		break;
	}
	if (!u && length(ups)) u = ups[next % length(ups)];
	if (!u) return false;
	c.tries++;
	c.up = u;
	let addr = u.ips[(u.n + c.tries) % length(u.ips)], wi = -1;
	for (let i = 0; i < length(warm); i++) if (warm[i].ip == addr && warm[i].st == 'ready' && t - warm[i].t0 < POOL_AGE) { wi = i; break; }
	if (wi >= 0) {
		c.u = warm[wi].s; splice(warm, wi, 1); stat.wused++;
	} else {
		c.u = socket.create(socket.AF_INET, socket.SOCK_STREAM | socket.SOCK_NONBLOCK, 0);
		if (!c.u) return false;
		c.u.setopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1);
		c.u.connect({ address: addr, port: tls && u.wk ? 18843 : UPORT });
	}
	c.st = wi >= 0 ? 'hs' : 'conn'; c.t0 = t; c.rbuf = ''; c.left = 0; c.op = 0; c.ctl = '';
	let legacy = c.raw && tls && substr(u.key, 0, 1) == '!';
	c.cbuf = sprintf('GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: binary\r\n\r\n', c.raw ? sprintf('/%s?h=%s&p=%d', legacy ? substr(u.key, 1) : 'relay', c.rhost, c.rport) : '/apiws', c.raw ? legacy ? u.hh : u.hh + '\r\nAuthorization: Bearer ' + u.key : sprintf('kws%d.%s', c.dc, u.domain), b64enc(nonce(16)));
	return true;
}

// Race only the WebSocket upgrade. Only the owner holds the MTProto bytes.
function hedge(c, t) {
	if (c.hedged || !c.mt || !c.raw || c.tries != 1 || length(WKS) < 2 ||
	    t - c.t0 < delay_ms(c, t) || racing >= MAX_RACES) return;
	c.hedged = true;
	let a = { dev: c.dev, exclude: c.up, raw: true, mt: true, ip: c.ip, rhost: c.rhost, rport: c.rport, tries: 0 };
	if (!upstream(a, t)) return;
	c.alt = a;
	c.tries++;
	racing++; races++;
}

function promote(c) {
	let a = c.alt;
	c.u.close();
	for (let k in ['u','up','st','t0','rbuf','cbuf','kind','pick']) c[k] = a[k];
	c.alt = null;
	c.backup = true;
	racing--;
}

function connected(c) {
	let u = c.up, kind = c.kind;
	if (c.backup) { backupWins++; if (c.dev) c.dev.wins++; }
	if (u.wk) {
		picked[kind] = wnext = c.pick;
		if (selected != u.domain) {
			selected = u.domain;
			push(switches, sprintf('change %d %s %s', time(), selected, kind));
			if (length(switches) > 12) shift(switches);
		}
	}
}

function retry(c, t, soft, failure) {
	if (!soft) outcome(c, false);
	if (c.dev) c.dev.retries++;
	if (c.alt) {
		if (!soft) c.up.bad = t + BAD_MS;
		stat.retries++;
		promote(c);
		return;
	}
	c.backup = false;
	if (c.u) { c.u.close(); c.u = null; }
	if (c.mt && c.raw && c.tries >= 2 && length(ups)) {
		if (c.odst && !DCS['' + c.dc]) { let inf = length(c.craw) >= 64 ? init_info(c.craw) : null; c.dc = (inf && DCS['' + inf.dc]) ? inf.dc : ip_dc(c.odst.address); }
		if (DCS['' + c.dc]) { c.raw = false; c.nowk = true; c.tries = 0; }
	}
	if (c.up && !soft) {
		c.up.bad = t + BAD_MS;
		if (c.up.wk) wnext = (wnext + 1) % length(WKS); else next = (next + 1) % length(ups);
	}
	stat.retries++;
	if (c.tries >= TRIES || !upstream(c, t)) { stat.failed++; drop(c, failure); }
}

function unframe(c) {
	while (true) {
		if (c.left > 0) {
			let n = length(c.rbuf);
			if (!n) return true;
			if (n > c.left) n = c.left;
			if (c.op == 2 || c.op == 0) { c.ubuf += substr(c.rbuf, 0, n); received(c, n); stat.down += n; c.dn = (c.dn ?? 0) + n; c.got = true; c.seen = now(); c.waiting = 0; c.checked = false; }
			else if (c.op != 1 && length(c.ctl) < 256) c.ctl += substr(c.rbuf, 0, n);
			c.rbuf = substr(c.rbuf, n);
			c.left -= n;
			if (c.left) return true;
		}
		if (c.hdr) {
			c.hdr = false;
			if (c.op == 8) { if (c.trial && !c.got && index(c.ctl, '-404') >= 0) c.next = true; else { c.ueof = true; c.cc = length(c.ctl) >= 2 ? sprintf('%d%s', (ord(c.ctl, 0) << 8) | ord(c.ctl, 1), length(c.ctl) > 2 ? '-' + replace(substr(c.ctl, 2, 24), /[^A-Za-z0-9]+/g, '_') : '') : 'none'; } return true; }
			if (c.op == 9) c.cbuf += masked(0x8a, c.ctl);
			if (c.op == 10 && c.ping && (c.ctl == c.ping || (c.previousPing && c.ctl == c.previousPing))) {
				c.up.pongs = (c.up.pongs ?? 0) + 1;
				c.previousPing = null;
				c.ping = null; c.pingAt = 0;
			}
			c.ctl = '';
		}
		let n = length(c.rbuf);
		if (n < 2) return true;
		let b1 = ord(c.rbuf, 1), ln = b1 & 0x7f, hl = 2;
		if (b1 & 0x80) return false;
		if (ln == 126) {
			if (n < 4) return true;
			ln = (ord(c.rbuf, 2) << 8) | ord(c.rbuf, 3); hl = 4;
		} else if (ln == 127) {
			if (n < 10) return true;
			if (ord(c.rbuf, 2) || ord(c.rbuf, 3) || ord(c.rbuf, 4) || ord(c.rbuf, 5)) return false;
			ln = (ord(c.rbuf, 6) << 24) | (ord(c.rbuf, 7) << 16) | (ord(c.rbuf, 8) << 8) | ord(c.rbuf, 9); hl = 10;
		}
		c.op = ord(c.rbuf, 0) & 0x0f;
		if (c.op > 2 && (c.op < 8 || c.op > 10 || ln > 125 || !(ord(c.rbuf, 0) & 128))) return false;
		if (c.op == 1 && ln > 4096) return false;
		c.left = ln; c.hdr = true;
		c.rbuf = substr(c.rbuf, hl);
	}
}

function start(c, t) {
	c.st = 'wait'; c.ti = t;
	if (c.mt || !c.raw) {
		c.dev = device(c.ip);
		if (c.dev) c.dev.active++;
	}
	if (length(WKS) && !c.raw && !c.nowk && DCIP['' + c.dc]) { c.raw = true; c.mt = true; c.rhost = DCIP['' + c.dc]; c.rport = 443; }
	if (!upstream(c, t)) { stat.failed++; drop(c, 'unavailable'); }
}

function nodc(c) { why.nodc++; stat.refused++; drop(c); }

function decide(c, t, late) {
	let idc = DCS['' + c.inf.dc] ? c.inf.dc : 0;
	if (c.pport === null) {
		c.dc = idc || c.ldc;
		if (!c.dc) return nodc(c);
		return start(c, t);
	}
	let P = pool[c.pport];
	if (P.dc) { c.dc = P.dc; return start(c, t); }
	if (length(c.craw) < 76 && !late) return;
	if (length(c.craw) < 76 || key_zero(c.craw, c.inf.tag)) {
		c.dc = idc || P.hint;
		if (!c.dc) return nodc(c);
		return start(c, t);
	}
	c.cands = idc ? [ idc ] : [];
	if (P.hint && P.hint != idc) push(c.cands, P.hint);
	for (let d in ORDER) if (d != idc && d != P.hint) push(c.cands, d);
	c.ci = 0; c.dc = c.cands[0];
	if (length(ups)) { c.trial = true; c.nowk = true; c.keep = c.craw; }
	return start(c, t);
}

function after(c, t) {
	if (c.dead) return;
	if (c.trial && c.got) { pool[c.pport].dc = c.dc; c.trial = false; c.keep = ''; stat.learned++; }
	if (!c.next) return;
	c.next = false; stat.trials++;
	c.u.close(); c.u = null; c.up = null;
	c.ci++;
	if (c.ci >= length(c.cands)) { drop(c); return; }
	c.dc = c.cands[c.ci]; c.craw = c.keep; c.tries = 0; c.ubuf = ''; c.hdr = false; c.ueof = false;
	if (!upstream(c, t)) { stat.failed++; drop(c); }
}

function warm_targets() {
	let r = {};
	if (length(WKS) && worker_ready(WKS[wnext], now())) r[WKS[wnext].ips[0]] = true;
	if (length(ups)) { let u = ups[next % length(ups)]; r[u.ips[(u.n + 1) % length(u.ips)]] = true; }
	return r;
}

function warm_keep(t) {
	warm = filter(warm, w => { if (t - w.t0 < POOL_AGE && !w.dead) return true; w.s.close(); return false; });
	if (t >= poolCheck) {
		poolCheck = t + 5000;
		let mem = match(fs.readfile('/proc/meminfo') || '', /MemAvailable:\s+([0-9]+)/);
		let active = length(conns);
		poolLimit = !active ? 1 : POOLN;
		connectionLimit = mem && +mem[1] < 32768 ? 64 : MAXCONN;
		bufferLimit = mem && +mem[1] < 32768 ? 65536 : MAXBUF;
		if (!POOLN || (mem && +mem[1] < 16384)) poolLimit = 0;
		else if (mem && +mem[1] > 65536 && active >= 4) poolLimit = active >= 16 ? 8 : 4;
	}
	let want = warm_targets();
	let budget = poolLimit * 2;
	while (length(warm) > budget) pop(warm).s.close();
	for (let ip in want) {
		let n = length(filter(warm, w => w.ip == ip));
		while (n < poolLimit && length(warm) < budget) {
			let s = socket.create(socket.AF_INET, socket.SOCK_STREAM | socket.SOCK_NONBLOCK, 0);
			if (!s) break;
			s.setopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1);
			s.connect({ address: ip, port: tls && index(ip, '127.77.0.') == 0 ? 18843 : UPORT });
			push(warm, { s, ip, st: 'conn', t0: t, dead: false });
			stat.warmed++; n++;
		}
	}
}

function flush(to, buf) {
	if (!length(buf)) return buf;
	let n = to.send(buf, socket.MSG_DONTWAIT | socket.MSG_NOSIGNAL);
	if (n === null) return buf;
	return substr(buf, n);
}

// -1 failed, 0 pending, 1 upgraded. Do not consume any client data here.
function handshake(a, ev) {
	if (ev & (socket.POLLERR | socket.POLLNVAL | socket.POLLHUP)) return -1;
	if (a.st == 'conn') {
		if (a.u.getopt(socket.SOL_SOCKET, socket.SO_ERROR)) return -1;
		if (!(ev & socket.POLLOUT)) return 0;
		a.st = 'hs';
	}
	if (ev & socket.POLLOUT) a.cbuf = flush(a.u, a.cbuf);
	if (!(ev & socket.POLLIN)) return 0;
	let d = a.u.recv(4096, socket.MSG_DONTWAIT);
	if (d === null) return 0;
	if (!length(d)) return -1;
	a.rbuf += d;
	let e = index(a.rbuf, '\r\n\r\n');
	if (e < 0) return length(a.rbuf) > 8192 ? -1 : 0;
	if (!match(substr(a.rbuf, 0, 16), /^HTTP\/1\.[01] 101[ \r]/)) return -1;
	a.rbuf = substr(a.rbuf, e + 4);
	return 1;
}

let last = 0;
save();
while (true) {
	let set = [], who = [], t = now(), fast = false;
	for (let l in listeners) { push(set, [ l.s, socket.POLLIN ]); push(who, { l }); }
	for (let w in warm) { push(set, [ w.s, w.st == 'conn' ? socket.POLLOUT : socket.POLLIN ]); push(who, { w }); }
	for (let c in conns) {
		if (c.dead) continue;
		if (c.st == 'relay' && stallMs && (c.waiting || c.ping)) fast = true;
		if (c.st == 'init') { if (c.inf) fast = true; push(set, [ c.c, socket.POLLIN ]); push(who, { c, side: 'c' }); continue; }
		if (c.alt) {
			let a = c.alt;
			push(set, [a.u, a.st == 'conn' ? socket.POLLOUT : socket.POLLIN | (length(a.cbuf) ? socket.POLLOUT : 0)]);
			push(who, { c, side: 'alt', sock: a.u });
		}
		if (c.st == 'conn' || c.st == 'hs') {
			fast = true;
			push(set, [c.u, c.st == 'conn' ? socket.POLLOUT : socket.POLLIN | (length(c.cbuf) ? socket.POLLOUT : 0)]);
			push(who, { c, side: 'u', sock: c.u });
			continue;
		}
		let ce = 0, ue = 0;
		if (!c.ceof && length(c.cbuf) < bufferLimit) ce |= socket.POLLIN;
		if (length(c.ubuf)) ce |= socket.POLLOUT;
		if (!c.ueof && length(c.ubuf) < bufferLimit) ue |= socket.POLLIN;
		if (length(c.cbuf)) ue |= socket.POLLOUT;
		push(set, [ c.c, ce ]); push(who, { c, side: 'c' });
		push(set, [ c.u, ue ]); push(who, { c, side: 'u' });
	}
	let r = socket.poll(fast ? 150 : 1000, ...set) ?? [];
	t = now();
	for (let i = 0; i < length(r); i++) {
		let ev = r[i][1], w = who[i];
		if (!ev || !w) continue;
		if (w.w) {
			let x = w.w;
			if (x.dead || index(warm, x) < 0) continue;
			if (x.st == 'conn' && (ev & socket.POLLOUT) && !(ev & (socket.POLLERR | socket.POLLHUP)) && !x.s.getopt(socket.SOL_SOCKET, socket.SO_ERROR)) x.st = 'ready';
			else x.dead = true;
			continue;
		}
		if (w.l) {
			let a = w.l.s.accept();
			if (!a) continue;
			stat.accepted++;
			if (length(filter(conns, x => !x.dead)) >= connectionLimit) { a.close(); stat.failed++; continue; }
			a.setopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1);
			let peer = a.peername() || {};
			push(conns, { c: a, ip: peer.address, peerPort: peer.port, odst: w.l.exact ? a.sockname() : null, u: null, st: 'init', craw: '', cbuf: '', ubuf: '', rbuf: '', t0: t, seen: t, tries: 0, ldc: w.l.dc, pport: w.l.pool, inf: null, raw: false, mt: false, nowk: false, rhost: '', rport: 0, trial: false, got: false, next: false, keep: '', dc: 0, ceof: false, ueof: false, dead: false, hdr: false });
			continue;
		}
		let c = w.c;
		if (c.dead) continue;
		if (w.sock) {
			let alt = w.side == 'alt', a = alt ? c.alt : c;
			if (!a || a.u != w.sock || c.st == 'relay') continue;
			let result = handshake(a, ev);
			if (!result) continue;
			if (result < 0) {
				if (alt) { outcome(a, false); a.up.bad = t + BAD_MS; cancel_backup(c); }
				else retry(c, t, false, 'handshake');
				continue;
			}
			if (alt) {
				// The slow primary is cancelled before any payload is written.
				c.up.attempts--;
				let slow = route(c.dev, c.up, t, c.media ? 'media' : c.kind);
				if (slow) { slow.late = true; slow.at = t; }
				promote(c);
			}
			else if (c.alt) { c.alt.up.attempts--; cancel_backup(c); }
			connected(c);
			let routeSample = route(c.dev, c.up, t, c.media ? 'media' : c.kind);
			if (routeSample) {
				routeSample.late = false;
				routeSample.ms = average(routeSample.ms, t - c.t0 + 1);
				routeSample.at = t;
			}
			if (c.dev && !c.opened) {
				c.dev.opened++;
				if (t - c.ti > c.dev.maxMs) c.dev.maxMs = t - c.ti;
			}
			c.opened = true;
			c.up.bad = 0; c.up.n++;
			c.st = 'relay'; c.seen = t;
			stat.opened++;
			if (c.raw && !c.mt) stat.raw++;
			else { bydc['' + c.dc] = (bydc['' + c.dc] ?? 0) + 1; if (c.raw) stat.wmt++; }
			{ let ms = t - c.ti; stat.hsn++; stat.hsms += ms; if (ms > stat.hsmax) stat.hsmax = ms; }
			if (c.up.wk) { c.up.latency = average(c.up.latency, t - c.t0 + 1); c.up.tx += length(c.craw); }
			stat.up += length(c.craw);
			c.pending = length(c.craw) > 0; c.waiting = 0; c.checked = false; c.previousPing = null; c.ping = null; c.pingAt = 0;
			c.cbuf = frame(c.craw); c.craw = '';
			if (!unframe(c)) ended(c, 'bad-frame'); else after(c, t);
			continue;
		}
		if (ev & (socket.POLLERR | socket.POLLNVAL)) {
			// SO_ERROR is cleared by reading it. Capture it on the affected socket before close.
			let end = w.side == 'c' ? c.c : c.u;
			c.sockerr = end.getopt(socket.SOL_SOCKET, socket.SO_ERROR);
			ended(c, 'error-' + w.side);
			continue;
		}
		if (c.st == 'init') {
			let d = (ev & socket.POLLIN) ? c.c.recv(16384, socket.MSG_DONTWAIT) : '';
			if (d === null) continue;
			if (!length(d)) { drop(c); continue; }
			c.craw += d;
			if (length(WKS) && ord(c.craw, 0) == 22 &&
			    (length(c.craw) < 2 || ord(c.craw, 1) == 3)) {
				let n = length(c.craw);
				if (n < 6 || (ord(c.craw, 5) == 1 && n < 5 + ord(c.craw, 3) * 256 + ord(c.craw, 4) && n < 16384)) continue;
				let name = lc(sni(c.craw) ?? '');
				if (match(name, /^[a-z0-9]([a-z0-9-]*\.)+[a-z]+$/)) {
					c.raw = true; c.rhost = name; c.rport = 443;
					start(c, t);
					continue;
				}
				if (!c.odst) { why.tls++; stat.refused++; drop(c); continue; }
			}
			if (c.odst && length(WKS)) {
				c.raw = true; c.mt = true; c.rhost = c.odst.address; c.rport = c.odst.port; c.dc = 0; stat.exact++;
				start(c, t);
				continue;
			}
			if (length(c.craw) < 64) continue;
			if (c.inf) { decide(c, t, false); continue; }
			let inf = init_info(c.craw);
			if (!inf) {
				let b0 = ord(c.craw, 0), h4 = substr(c.craw, 0, 4);
				if (b0 == 22) why.tls++; else if (h4 == 'GET ' || h4 == 'POST' || h4 == 'HEAD' || h4 == 'OPTI') why.http++; else why.tag++;
				stat.refused++; drop(c); continue;
			}
			if (inf.dc >= 10001 && inf.dc <= 10005) { why.test++; stat.refused++; drop(c); continue; }
			c.inf = inf; c.t64 = t;
			decide(c, t, false);
			continue;
		}
		if (w.side == 'c') {
			if (ev & socket.POLLIN) {
				let d = c.c.recv(16384, socket.MSG_DONTWAIT);
				if (d !== null) {
					if (!length(d)) c.ceof = true;
					else {
						if (c.up.wk) c.up.tx += length(d);
						stat.up += length(d); c.cbuf += frame(d);
						c.pending = true;
						if (c.trial) { if (length(c.keep) + length(d) <= 65536) c.keep += d; else { c.trial = false; c.keep = ''; } }
					}
				}
				c.seen = t;
			} else if (ev & socket.POLLHUP) c.ceof = true;
			if (ev & socket.POLLOUT) c.ubuf = flush(c.c, c.ubuf);
		} else {
			if (ev & socket.POLLIN) {
				let d = c.u.recv(16384, socket.MSG_DONTWAIT);
				if (d !== null) {
					if (!length(d)) c.ueof = true;
				else { c.rbuf += d; if (!unframe(c)) { ended(c, 'bad-frame'); continue; } }
				}
				after(c, t);
				if (c.dead || c.st != 'relay') continue;
			} else if (ev & socket.POLLHUP) c.ueof = true;
			if (ev & socket.POLLOUT) {
				c.cbuf = flush(c.u, c.cbuf);
				if (!length(c.cbuf)) {
					if (c.pending && !c.waiting) c.waiting = t;
					c.pending = false;
					if (c.ping && !c.pingAt) {
						c.pingAt = c.lastPing = t;
						c.up.pings = (c.up.pings ?? 0) + 1;
					}
				}
			}
		}
	}
	for (let c in conns) {
		if (c.dead) continue;
		if (c.st == 'init') {
			if (c.inf && t - c.t64 > 400) decide(c, t, true);
			else if (t - c.t0 > INIT_MS) { why.short++; stat.refused++; drop(c); }
			continue;
		}
		if (c.st == 'conn') { if (t - c.t0 > CONN_MS) retry(c, t, true, 'connect-timeout'); continue; }
		if (c.st != 'relay') {
			if (c.alt && c.alt.st == 'conn' && t - c.alt.t0 > CONN_MS) cancel_backup(c);
			if (t - c.t0 >= (tls && c.up.wk ? WORKER_MS : UP_MS)) retry(c, t, false, 'upgrade-timeout');
			else hedge(c, t);
			continue;
		}
		if (c.ceof && !length(c.cbuf)) ended(c, 'client');
		else if (c.ueof && !length(c.ubuf)) ended(c, 'server-' + (c.cc ?? 'tcp'));
		else if (t - c.seen > IDLE * 1000) ended(c, 'idle');
		else { log_transfer_gap(c, t); switch_stalled(c, t); }
	}
	conns = filter(conns, x => !x.dead);
	warm_keep(t);
	if (t - last >= 5000) { last = t; save(); }
}
