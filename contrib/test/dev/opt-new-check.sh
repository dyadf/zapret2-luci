#!/bin/sh
cd "$(dirname "$0")/../../.." || exit 1
eval "$( awk '/^OPT_AWK=/ { f = 1 } /^opt_format()/ { exit } f { print }' root/usr/libexec/zapret2-luci/comfunc.sh )"
command -v opt_new_check >/dev/null 2>&1 || { echo "FAIL: no opt_new_check in comfunc.sh"; exit 1; }
fail=0
t()
{
	out=$( printf '%s\n' "$3" | opt_new_check ); rc=$?
	if [ $rc != "$1" ] || { [ -n "$4" ] && ! echo "$out" | grep -qF -- "$4"; }; then
		echo "FAIL: $2 (rc $rc, expected $1): $out"; fail=$((fail + 1))
	else
		echo "ok:   $2${out:+ - $out}"
	fi
}
t 0 "one profile" "--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=multisplit"
t 0 "two profiles on two lines" "--filter-tcp=443 --lua-desync=multisplit --new
--filter-udp=443 --payload=quic_initial --lua-desync=fake:blob=fake_default_quic"
t 0 "global options, names, placeholders" "--blob=x:@/a --lua-init=@/b --name=g --filter-tcp=443 <HOSTLIST> --lua-desync=a --new --name=q --filter-udp=443 --lua-desync=b"
t 0 "in-profile filters between the actions (circular)" "--filter-tcp=443 --out-range=-s34228 --in-range=-s5556 --lua-desync=circular --in-range=x --payload=tls_client_hello --lua-desync=drop:strategy=1 --lua-desync=multisplit:strategy=2"
t 0 "empty" ""
t 1 "--new missing between two lines" "--filter-tcp=443 --lua-desync=multisplit
--filter-udp=443 --lua-desync=fake" "profile 1"
t 1 "--new missing, named profile" "--name=a --filter-tcp=443 --lua-desync=multisplit --new --name=b --filter-tcp=80 --lua-desync=x --name=c --filter-udp=443 --lua-desync=y" "profile 2"
t 1 "--new missing before a hostlist" "--filter-tcp=443 --lua-desync=multisplit --hostlist=/tmp/x --lua-desync=fake" "--hostlist=/tmp/x"
t 1 "--new after the last profile" "--filter-tcp=443 --lua-desync=multisplit --new" "last"
t 1 "empty profile" "--filter-tcp=443 --lua-desync=multisplit --new --new --filter-udp=443 --lua-desync=x" "empty"
echo "opt_new_check: $fail failed"
[ $fail = 0 ]
