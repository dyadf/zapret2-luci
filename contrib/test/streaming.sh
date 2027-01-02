#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
R=$1
tmp=$(mktemp -d "$R/tmp/stream.XXXXXX")
trap 'rm -f "$tmp"/{nfqws2,window.lua,tg.uc,random}; rmdir "$tmp"' EXIT
chmod 755 "$tmp"
base=/tmp/$(basename "$tmp")
src=tools/root/usr/share/zapret2-luci
tar xOf bundle/root/usr/share/zapret2-luci/bundle/*tar.gz zapret2-v1.0.9/binaries/linux-x86_64/nfqws2 > "$tmp/nfqws2"
chmod 755 "$tmp/nfqws2"
cat "$src/fastfail.lua" > "$tmp/window.lua"
cat >> "$tmp/window.lua" <<'LUA'
local reported
writefile = function(path, data) if path == "/tmp/zapret2-fastfail.rate" then reported=data end end
local function stream(rate, gap)
	reported=nil
	local r={client="192.0.2.4",server="198.51.100.5",start=0,last=0,bytes=0,samples=0,ack=4294900000}
	for t=1,32 do
		if not gap or t%8>2 then ff_rate(r,(r.ack+rate)%4294967296,t) end
		if t<32 then assert(not reported) end
	end
	return reported
end
assert(not stream(375000,true))
assert(not stream(2000000,false))
assert(not stream(10000,false))
assert(not stream(249999,false))
assert(stream(250000,false))
assert(stream(430750,false))
assert(stream(625000,false))
assert(not stream(625001,false))
assert(stream(375000,false)=="32 192.0.2.4 198.51.100.5 375000\n")
print("PASS plateau: 3 Mbps, wrap, gaps, idle traffic and fast transfers")

-- Exercise the observer without the stock window functions or any live packets.
TH_SYN, TH_ACK = 2, 16
bitand = function(v, mask) return math.floor(v / mask) % 2 * mask end
ntop = function(ip) return ip end
dis_ipsrc = function(d) return d.src end
dis_ipdst = function(d) return d.dst end
local function observed(mode, method, server)
	local state = { ff_method=method }
	local d = { src="192.0.2.4", dst=server, tcp={ th_flags=TH_SYN } }
	local args = { rate=mode, ratenets=mode == "on" and "198.51.100.0/24" or nil }
	ff_watch(nil, { outgoing=true, dis=d, arg=args, track={ lua_state=state } })
	return state.ff_rate
end
assert(observed("on",nil,"198.51.100.5"))
assert(not observed("on",nil,"203.0.113.1"))
assert(not observed("off","wssize_fixer","198.51.100.5"))
assert(observed(nil,"wssize_fixer","198.51.100.5"))
assert(not observed(nil,"wssize","198.51.100.5"))

timer_set = function(k, cb, ms, once, arg)
	assert(ms == 22000 and cb == "ff_wsbytes" and arg.late)
end
local function sample(fixer, early, late, closed)
	local w = {test=true, fixer=fixer, id=1, ack=early*1024+1, sbase=1, closed=closed}
	FFW.ws.a=w
	ff_wsab("a",true)
	ff_wsbytes("",{key="a", id=1})
	if not closed then
		w.ack=w.ack+late*1024
		ff_wsbytes("",{key="a", id=1, late=true})
	end
end
sample(true,64,0,true)
assert(fixed.short==1 and #fixed.early==0)
sample(true,64,128,false)
assert(#fixed.early==1 and fixed.early[1]==65536)
sample(true,512,0,false)
assert(fixed.quiet==1 and #fixed.late==1 and fixed.gaps==0)
for i=1,8 do sample(true,256,128,false) end
for i=1,10 do sample(false,128,1024,false) end
assert(#fixed.late == 9 and #plain.late == 10 and FFW.wsv=="off")
-- Closure before the first payload must not arm or fire the timeout.
timer_set=function(name, cb, delay, keep, data) error("unexpected timer "..name) end
rawsend_dissect=function() error("unexpected reset") end
TH_RST,TH_FIN=4,1
for _,flags in ipairs({4,20,17}) do
    local dis={src="198.51.100.1",dst="192.0.2.1",tcp={th_flags=flags,th_ack=42,th_dport=4000,th_sport=443},payload=""}
    local k=ff_key(dis)
    FFW.conn[k]={base=1,dev=dis.dst,pair=ff_pair(dis),stat="mock"}
    ff_watch(nil,{dis=dis,arg={},outgoing=false})
    ff_timer("mock",{key=k})
    assert(FFW.reset==0)
end
-- A previously open socket must never take credit for a later retry.
timer_set=function() end
deepcopy=function(d) return { tcp={} } end
u32add=function(a,b) return (a+b)%4294967296 end
local function packet(port, flags, payload)
    local dis={src="198.51.100.1",dst="192.0.2.1",tcp={th_flags=flags,th_ack=42,th_seq=1,th_dport=port,th_sport=443},payload=payload}
    ff_watch(nil,{dis=dis,arg={},outgoing=false})
    return FFW.conn[ff_key(dis)],ff_pair(dis)
end
local _,pair=packet(5010,18,"")
FFW.last[pair]={os.time(),os.time()}
packet(5010,16,"x")
assert(FFW.recovered==0)
local first=packet(5011,18,"")
local second=packet(5012,18,"")
assert(first.retry and second.retry and not FFW.last[pair])
first.retry=os.time()-5
second.retry=os.time()-12
packet(5011,16,"x")
packet(5012,16,"x")
assert(FFW.recovered==1)
print("PASS retry attribution and delayed answer")
print("PASS window: slow live transfer counted; short FIN excluded; sustained reversal wins")
LUA
chroot "$R" "$base/nfqws2" --intercept=0 --lua-init=@"$base/window.lua" 2>&1 | grep 'PASS window'
head -c 8192 /dev/urandom > "$tmp/random"
cat > "$tmp/tg.uc" <<'UC'
import * as fs from 'fs';
let media={mt:true,dev:{},ip:'127.0.0.1',peerPort:42,dn:70000,lastDownload:1,waiting:10,ubuf:'',cbuf:''};
let tick=100, stallMs=0, BAD_MS=60000, stat={down:0};
function now() { return tick; }
function ended(c, why) { c.reason=why; }
UC
sed -n '/^function average(/,/^function save()/{ /^function save()/!p; }
 /^let entropy =/,/^function upstream(/{ /^function upstream(/!p; }
 /^function unframe(/,/^function start(/{ /^function start(/!p; }' "$src/tgws.uc" | sed "s@/dev/urandom@$base/random@" >> "$tmp/tg.uc"
cat >> "$tmp/tg.uc" <<'UC'
log_transfer_gap(media,15000);
assert(!length(events));
log_transfer_gap(media,16000);
log_transfer_gap(media,17000);
assert(length(events)==1 && index(events[0],'tggap|')==0 && !media.reason);
let u={wk:true,n:1,attempts:1,failures:0,rx:0,profiles:{app:{},media:{},site:{}}};
let c={mt:true,up:u,seen:1,t0:0,waiting:10,ubuf:'',cbuf:'',rbuf:'',left:0,ctl:''};
let msg=chr(0,255,1,7,82,5,20);
let x=frame(msg), y=frame(msg);
assert(substr(x,2,4)!=substr(y,2,4));
for (let i=0;i<length(msg);i++) assert((ord(x,i+6)^ord(x,2+i%4))==ord(msg,i));
received(c,100);
tick+=30000;
received(c,65536);
assert(!u.rate && u.gaps==1);
tick+=250;
received(c,262144);
assert(u.rate==1310720 && u.profiles.media.rate==u.rate);
let other = {routes:{}};
u.domain='one.test';
route(other,u,tick,'media').quality=30;
assert(route(other,u,tick,'app').quality==75);
let idle={up:u,mt:true,t0:0,waiting:0,lastRx:1,sampleAt:1,firstAt:1,sampleBytes:0};
received(idle,100);
assert(u.gaps==1 && u.idleGaps==1);
tick+=12000;
switch_stalled(c,tick);
assert(c.ping && ord(c.cbuf,0)==137 && !c.reason);
c.cbuf=''; c.pingAt=tick; c.lastPing=tick;
c.rbuf=chr(138,8)+c.ping;
assert(unframe(c) && u.pongs==1 && !c.pingAt);
c.got=true;
tick+=20000; switch_stalled(c,tick);
assert(!c.reason && !u.stalledUntil);
tick+=30000; switch_stalled(c,tick);
assert(c.ping);
c.cbuf=""; c.pingAt=tick; tick+=6500;
switch_stalled(c,tick);
assert(!c.reason && c.previousPing && c.ping!=c.previousPing);
c.cbuf=''; c.pingAt=tick; tick+=6500;
switch_stalled(c,tick);
assert(c.reason=='stall' && u.stalledUntil>tick);
print('PASS relay: frame masks, gaps, media speed, quiet chat, keepalive, lost Pong\n');
UC
chroot "$R" ucode "$base/tg.uc"

# Keep transport errors distinct from HTTP responses, including on BusyBox ash.
{
	sed -n '/^yt_protocols()/,/^}/p' tools/root/usr/libexec/zapret2-luci/diag.sh
	cat <<'SH'
set -e
H() { echo "$*"; }
curl_h3() { echo "$h3"; }
curl() {
	case "$1" in
		-V) echo 'Features: HTTP2' ;;
		-4) [ "$3" = --http2 ] || return 2
			echo "$code 0.1 0.2"
			return "$rc" ;;
	esac
}
h3curl() { [ "$3" = --http3-only ] || return 2; echo '429 0.2 0.3'; }
h3=h3curl code=204 rc=0
[ "$(yt_protocols)" = "ok yt-protocol - tls 0.1 0.2
warn yt-protocol-failed - quic 429" ]
h3='' code=000 rc=28
[ "$(yt_protocols)" = "warn yt-protocol-error - tls 28
info yt-no-h3 -" ]
echo 'PASS protocols: HTTP 204, HTTP 429, TCP timeout, missing HTTP/3'
SH
} | chroot "$R" /bin/ash

# Test the production HTTP verdict and observed Relay traffic without outside requests.
{
	sed -n '/^probe1()/,/^}/p' tools/root/usr/libexec/zapret2-luci/diag.sh
	cat <<'SH'
curl() { echo "400 1 0.1 0"; }
result=$(probe1 demo.test 192.0.2.1 5)
case "$result" in REJECTED\|HTTP\ 400*) ;; *) exit 1 ;; esac
echo 'PASS HTTP 400 is inconclusive'
SH
} | chroot "$R" /bin/sh -e
