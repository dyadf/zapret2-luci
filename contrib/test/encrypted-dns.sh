#!/bin/sh
# Exercise the same CLI and background job as LuCI. Keep all router state in
# a temporary directory and replace network probes and services with fixtures.
set -eu
cd "$(dirname "$0")/../.." || exit 1
src=$PWD/tools/root/usr/libexec/zapret2-luci/encrypted-dns.sh
catalog=$PWD/tools/root/usr/share/zapret2-luci/dns-resolvers.tsv
testdir=$(mktemp -d) || exit 1
trap 'rm -rf "$testdir"' EXIT
cd "$testdir"
DNS_FIXTURE=$PWD
export DNS_FIXTURE
mkdir -p bin etc/config etc/init.d etc/rc.d etc/zapret2-luci usr/share/zapret2-luci tmp/zapret2.d
cp "$catalog" usr/share/zapret2-luci/
sed -e "s@/etc/@$DNS_FIXTURE/etc/@g;s@/tmp/zapret2.d@$DNS_FIXTURE/tmp/zapret2.d@g;s@/usr/share/@$DNS_FIXTURE/usr/share/@g" \
    "$src" > encrypted-dns.sh
sed -e "s@/etc/@$DNS_FIXTURE/etc/@g;s@/tmp/zapret2.d@$DNS_FIXTURE/tmp/zapret2.d@g" \
    "$(dirname "$src")/dns-monitor.sh" > dns-monitor.sh
chmod +x encrypted-dns.sh
for service in dnsmasq stubby https-dns-proxy; do
    printf '#!/bin/sh\nexit 0\n' > "etc/init.d/$service"
    chmod +x "etc/init.d/$service"
done
printf '#!/bin/sh\nexit 1\n' > bin/pidof
printf '#!/bin/sh\nexec /bin/sleep 0.1\n' > bin/sleep
printf '#!/bin/sh\nexit 0\n' > bin/apk
cat > bin/uci <<'EOF'
#!/bin/sh
cd "$DNS_FIXTURE" || exit 1
[ "$1" != -q ] || shift
case "$1" in
    changes) [ ! -f pending ] || echo 'dhcp.test=1' ;;
    revert) touch reverted ;;
    get) case "$2" in
        'dhcp.@dnsmasq[0]') exit 0 ;;
        *.server|*.noresolv) grep -F "$2=" etc/config/dhcp | tail -1 | cut -d= -f2- ;;
        *) exit 1 ;;
    esac ;;
    add) echo section1 ;;
    set|add_list)
        printf '%s\n' "$2" >> "etc/config/${2%%.*}"
        printf '%s\n' "$2" >> applied ;;
esac
EOF
cat > bin/curl <<'EOF'
#!/bin/sh
cd "$DNS_FIXTURE" || exit 1
printf '%s\n' "$*" >> probes
case " $* " in
    *' --data-binary '*)
        while [ "$1" != -o ]; do shift; done
        # ID 1, one question, one A answer for example.com.
        printf '\000\001\201\200\000\001\000\001\000\000\000\000\007example\003com\000\000\001\000\001\300\014\000\001\000\001\000\000\000\170\000\004\300\000\002\001' > "$2"
        printf '200|application/dns-message' ;;
    *) printf '0.040' ;;
esac
EOF
cat > bin/nslookup <<'EOF'
#!/bin/sh
cd "$DNS_FIXTURE" || exit 1
printf '%s\n' "$*" >> lookups
while [ "${1#-}" != "$1" ]; do [ "$1" != "-port=5453" ] || [ ! -f reject ] || exit 1; shift; done
printf 'Name: %s\nAddress: 192.0.2.7\n' "$1"
EOF
# Git Bash has od but no hexdump. Use a continuous hex display there.
if ! command -v hexdump >/dev/null 2>&1; then
    cat > bin/hexdump <<'EOF'
#!/bin/sh
for file in "$@"; do :; done
od -An -v -tx1 "$file" | tr -d ' \n'
EOF
fi
# Linux uses its real service launcher. Git Bash needs a stand-in for
# start-stop-daemon -S -b -m -p FILE -x EXEC -- ARGS.
if ! command -v start-stop-daemon >/dev/null 2>&1; then
    cat > bin/start-stop-daemon <<'EOF'
#!/bin/sh
while [ "$1" != -- ]; do
    case "$1" in -p) shift; pidfile=$1 ;; -x) shift; executable=$1 ;; esac
    shift
done
shift
"$executable" "$@" </dev/null >/dev/null 2>&1 &
echo "$!" > "$pidfile"
EOF
fi
if ! command -v flock >/dev/null 2>&1; then
    printf '#!/bin/sh\nexit 0\n' > bin/flock
fi
chmod +x bin/*
PATH=$PWD/bin:$PATH
export PATH
fail() { echo "FAIL: $*"; cat tmp/zapret2.d/encrypted-dns.log 2>/dev/null || :; exit 1; }
refuse() { if ./encrypted-dns.sh "$@" >/dev/null 2>&1; then fail "accepted invalid arguments: $*"; fi; }
job()
{
    expected=$1; shift
    rm -f tmp/zapret2.d/encrypted-dns.log.rc
    : > probes
    : > applied
    case "$1" in measure|manage|check|disable) ;; *) set -- setup "$@" ;; esac
    ./encrypted-dns.sh "$@" >/dev/null || fail "could not start $*"
    for attempt in $(seq 1 150); do
        if [ -s tmp/zapret2.d/encrypted-dns.log.rc ] && ./encrypted-dns.sh status | grep -Fxq 'BUSY=0'; then break; fi
        /bin/sleep 0.1
    done
    rc=$(cat tmp/zapret2.d/encrypted-dns.log.rc 2>/dev/null) || fail "no result for $*"
    case "$expected:$rc" in ok:0) ;; fail:0|ok:*) fail "unexpected result $rc for $*" ;; esac
}

./encrypted-dns.sh list > listed || fail 'could not read the catalog'
for name in 'Control D' NextDNS Quad9 CleanBrowsing Cloudflare AdGuard Google OpenDNS; do
    for protocol in doh dot; do
        grep -Fq "$protocol|$name|" listed || fail "missing $protocol preset for $name"
    done
done
refuse manage 0 1 1 0 0 '' '' '' auto
refuse manage 1 21 1 0 0 '' '' '' auto
refuse manage 1 1 1 0 0 'bad@192.0.2.999' '' '' auto
refuse manage 1 1 1 0 0 '' 'dot:Missing' '' auto
refuse setup manual dot Custom dns.example 2001:db8:::1
refuse setup preset dot 'Unknown DNS'
refuse setup manual doh Custom http://dns.example/query 1.1.1.1
refuse setup manual doh Custom https://dns.example/dns-query 1.1.1.01
refuse setup manual dot Custom dns.example 999.1.1.1
refuse setup manual dot Custom dns.example
refuse setup manual dot Custom dns.example:65537 192.0.2.1
[ ! -f applied ] || fail 'an invalid request modified settings'

mkdir tmp/zapret2.d/encrypted-dns-backup
: > pending
job fail preset doh 'Control D'
[ ! -f reverted ] && grep -q 'pending changes in dhcp' tmp/zapret2.d/encrypted-dns.log || fail 'recovery discarded pending UCI changes'
rm pending
rmdir tmp/zapret2.d/encrypted-dns-backup

job ok preset doh 'Control D'
[ "$(wc -l < probes)" -eq 1 ] && grep -Fq 'https://freedns.controld.com/p0' probes || fail 'the preset tried a different resolver'
grep -Fq 'bootstrap_dns=76.76.2.0,1.1.1.1' applied || fail 'Control D bootstrap DNS fallback was not configured'
active=etc/zapret2-luci/encrypted-dns.active
grep -Fxq 'doh|Control D|freedns.controld.com' "$active" || fail 'wrong preset active'

job ok manual doh Custom https://dns.nextdns.io/abc123 1.1.1.1
[ "$(wc -l < probes)" -eq 1 ] && grep -Fq -- '--resolve dns.nextdns.io:443:192.0.2.7' probes || fail 'manual DoH used the wrong host address'
grep -Fq 'dns.nextdns.io 1.1.1.1' lookups && grep -Fq 'bootstrap_dns=1.1.1.1,1.0.0.1' applied || fail 'wrong bootstrap DNS or missing fallback'
grep -Fq 'resolver_url=https://dns.nextdns.io/abc123' applied || fail 'the DoH profile path did not reach configuration'

job ok manual doh Custom https://dns.example:8443/dns-query
if grep -Fq -- '--resolve' probes || grep -Fq 'bootstrap_dns=' applied; then fail 'empty bootstrap should use the default'; fi
grep -Fq 'resolver_url=https://dns.example:8443/dns-query' applied || fail 'custom HTTPS port was lost'

job ok doh
[ "$(wc -l < probes)" -eq 25 ] || fail 'expected three probes per DoH server and one activation probe'
grep -q '^doh|' "$active" || fail 'DoH filter ignored'
[ "$(./encrypted-dns.sh results | wc -l)" -eq 8 ] || fail 'incomplete measurements'
job ok manual dot NextDNS dns.nextdns.io 45.90.28.0
[ ! -s probes ] || fail 'DoT used an HTTP/TLS probe instead of configured DNS verification'
grep -Fq 'tls_auth_name=dns.nextdns.io' applied && grep -Fq 'address=45.90.28.0' applied || fail 'the DoT TLS name/address did not reach Stubby'
grep -Fq -- '-port=5453' lookups && grep -Fq '127.0.0.1' lookups || fail 'DoT setup did not query Stubby and dnsmasq locally'
grep -Fxq 'dot|NextDNS|dns.nextdns.io' "$active" || fail 'working DoT configuration was not activated'
cp "$active" saved-active
printf 'previous dnsmasq settings\n' > etc/config/dhcp
cp etc/config/stubby saved-stubby
: > reject
job fail manual dot Custom home.dns.example 192.0.2.7
[ ! -s probes ] || fail 'failed manual DoT used a non-DNS TLS probe'
grep -Fq 'tls_auth_name=home.dns.example' applied && grep -Fq 'address=192.0.2.7' applied || fail 'the DoT name/address did not reach configuration'
[ "$(cat etc/config/dhcp)" = 'previous dnsmasq settings' ] && cmp saved-stubby etc/config/stubby && cmp saved-active "$active" || fail 'DNS rollback did not restore the previous settings'
rm reject
job ok manage 1 2 15 0 0 'office.test@192.0.2.77' 'doh:Google' 'doh:Quad9' manual dot Custom dns.example 2001:db8::1
grep -Fq 'address=2001:db8::1' applied && grep -Fq 'server=/office.test/192.0.2.77' applied || fail 'IPv6 or exception lost'
job ok check
./encrypted-dns.sh status | grep -q '^LIVE=.*|ok|' || fail 'live route check'
health=tmp/zapret2.d/encrypted-dns.health
: > reject
echo '0 0 0' > "$health"
./encrypted-dns.sh tick
grep -q '^dot|Custom|' "$active" || fail 'switched too soon'
sed -i 's/^[0-9]*/0/' "$health"
./encrypted-dns.sh tick >/dev/null
grep -q '^doh|Google|' "$active" || fail 'failed to activate first backup'
./encrypted-dns.sh history | grep -q '|tick|doh|Google|' || fail 'missing history'
sed -i 's/^[0-9]*/0/' "$health"
./encrypted-dns.sh tick
grep -q '^doh|Google|' "$active" || fail 'recovery delay ignored'
[ "$(grep -c zapret2-luci-encrypted-dns etc/crontabs/root)" = 1 ] || fail 'duplicate scheduler'
echo 'ok: DNS selection, ranking, IPv6, live checks, fallback, delay and rollback'
