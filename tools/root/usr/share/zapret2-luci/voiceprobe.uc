import * as socket from 'socket';

const ip = ARGV[0], ports = split(ARGV[1] ?? '', ','), lport = +(ARGV[2] ?? 0), wait = +(ARGV[3] ?? 1500), tries = +(ARGV[4] ?? 1);
if (!match(ip ?? '', /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) || !length(ports)) { print('usage: voiceprobe.uc <ip> <port[,port...]> <local port|0> <wait ms> [tries]\n'); exit(2); }

function be16(n) { return chr((n >> 8) & 255, n & 255); }
function be32(n) { return chr((n >> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255); }
function u16(s, i) { return (ord(s, i) << 8) | ord(s, i + 1); }
function u32(s, i) { return ord(s, i) * 16777216 + ord(s, i + 1) * 65536 + ord(s, i + 2) * 256 + ord(s, i + 3); }
function now_ms() { let t = clock(true); return t[0] * 1000 + int(t[1] / 1000000); }

let s = socket.create(socket.AF_INET, socket.SOCK_DGRAM, 0);
if (!s) { print('fail no socket\n'); exit(1); }
if (lport > 0 && !s.bind({ address: '0.0.0.0', port: lport })) { print('fail bind ' + lport + '\n'); exit(1); }
let good = 0;
for (let t = 0; t < tries; t++) {
	let ssrc = (time() * 7919 + t * 104729 + lport) % 4294967295;
	let pkt = be16(1) + be16(70) + be32(ssrc);
	for (let i = 0; i < 66; i++) pkt += chr(0);
	let t0 = now_ms(), got = null;
	for (let p in ports) s.send(pkt, 0, { address: ip, port: +p });
	let left = wait;
	while (left > 0 && !got) {
		let r = socket.poll(left, [ s, socket.POLLIN ]);
		if (!r || !length(r) || !(r[0][1] & socket.POLLIN)) break;
		let from = {};
		let d = s.recv(2048, 0, from);
		if (d && length(d) >= 8 && u16(d, 0) == 2 && u16(d, 2) == 70 && u32(d, 4) == ssrc) got = from.port;
		left = wait - (now_ms() - t0);
	}
	if (got) { good++; print('ok ' + (now_ms() - t0) + ' ' + got + '\n'); }
	else print('fail\n');
}
s.close();
exit(good > 0 ? 0 : 1);
