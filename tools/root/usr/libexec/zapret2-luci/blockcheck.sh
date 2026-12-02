#!/bin/sh

EXE_DIR=$(cd "$(dirname "$0")" 2>/dev/null || exit 1; pwd)
[ -f "$EXE_DIR/comfunc.sh" ] || { echo "ERROR: file $EXE_DIR/comfunc.sh not found!"; exit 1; }
. $EXE_DIR/comfunc.sh

BC_LOG=/tmp/zapret2.d/blockcheck.log
BC_PID=/tmp/zapret2.d/blockcheck.pid
BC_WD=/tmp/zapret2.d/blockcheck.wd.pid
BC_DIR=/tmp/zapret2.d/blockcheck.d
BC_SCRIPT="${BLOCKCHECK2:-$ZAPRET_BASE/blockcheck2.sh}"

die() { echo "ERROR: $*"; exit 2; }

running()
{
	[ -f $BC_PID ] && kill -0 "$( cat $BC_PID 2>/dev/null )" 2>/dev/null
}

in_range() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]; }

case "$1" in
	start)
		[ $# -ge 9 ] && [ $# -le 11 ] || die "usage: blockcheck.sh start <domains> <scanlevel> <protocols> <ipvs> <repeats> <curl_max_time> <max_minutes> <parallel> [<curl_pad> [<pace>]]"
		pad=${10:-0}; pace=${11:-0}
		in_range "$pad" 0 65536 || die "curl_pad must be 0..65536"
		in_range "$pace" 0 5000 || die "pace must be 0..5000"
		domains=$( echo "$2" | tr ',' ' ' )
		n=0
		for d in $domains; do
			n=$((n+1))
			echo "$d" | grep -qE '^[A-Za-z0-9][A-Za-z0-9.-]{0,252}(/[A-Za-z0-9._~%/?=&-]*)?$' || die "bad domain: $d"
		done
		[ $n -ge 1 ] && [ $n -le 10 ] || die "give 1..10 domains"
		case "$3" in
			quick|standard|force) lvl=$3 ;;
			veryquick) grep -q veryquick "$BC_SCRIPT" 2>/dev/null || die "the scan level veryquick needs zapret2 1.0.6 or newer"; lvl=$3 ;;
			*) die "scanlevel must be veryquick, quick, standard or force" ;;
		esac
		http=0; t12=0; t13=0; h3=0
		for p in $( echo "$4" | tr ',' ' ' ); do
			case "$p" in
				http)  http=1 ;;
				tls12) t12=1 ;;
				tls13) t13=1 ;;
				quic)  h3=1 ;;
				*) die "unknown protocol: $p" ;;
			esac
		done
		[ $((http + t12 + t13 + h3)) -ge 1 ] || die "select at least one protocol"
		case "$5" in 4|6|46) ipvs=$5 ;; *) die "ipvs must be 4, 6 or 46" ;; esac
		in_range "$6" 1 10 || die "repeats must be 1..10"
		in_range "$7" 1 10 || die "curl_max_time must be 1..10"
		in_range "$8" 5 240 || die "max_minutes must be 5..240"
		in_range "$9" 1 4 || die "parallel must be 1..4"
		[ -x "$BC_SCRIPT" ] || die "$BC_SCRIPT missing"
		nft_queue_ok || die "$NFQUEUE_KMOD_HINT"
		running && die "blockcheck is already running"
		at_running &&
			die "automatic strategy selection is running"
		[ -f /tmp/zapret2.d/script-exec.pid ] && kill -0 "$( cat /tmp/zapret2.d/script-exec.pid 2>/dev/null )" 2>/dev/null &&
			die "another task (update or diagnostics) is running"

		rm -f $BC_LOG.rc
		tmo=$(( $8 * 60 ))
		[ -n "$BLOCKCHECK_LIMIT_S" ] && tmo=$BLOCKCHECK_LIMIT_S
		start-stop-daemon -S -b -m -p $BC_PID -x /bin/sh -- -c \
			"BC_JOB=1 exec '$EXE_DIR/blockcheck.sh' _job '$domains' $lvl $ipvs $6 $7 $http $t12 $t13 $h3 $9 $tmo $pad $pace" ||
			die "cannot start blockcheck"
		start-stop-daemon -S -b -m -p $BC_WD -x /bin/sh -- -c \
			"sleep $tmo; echo '### time limit reached' >> $BC_LOG; exec '$EXE_DIR/blockcheck.sh' abort" ||
			echo "WARNING: no time limit watchdog"
		zap_log "blockcheck started: $domains $lvl"
		echo "blockcheck started"
		;;

	_job)
		[ "$BC_JOB" = 1 ] || die "internal command"
		domains=$2; lvl=$3; ipvs=$4; rep=$5; cmt=$6; http=$7; t12=$8; t13=$9; h3=${10}; par=${11}; tmo=${12}; pad=${13:-0}; pace=${14:-0}
		par_rep=0; [ "$rep" -gt 1 ] && par_rep=1
		: > $BC_LOG
		{
			echo "### $(date) blockcheck: $domains | level=$lvl ipv=$ipvs repeats=$rep curl_max_time=$cmt parallel=$par"
			echo "### protocols: http=$http tls12=$t12 tls13=$t13 quic=$h3, limit $((tmo/60)) min$( [ "$pad" -gt 0 ] && echo ", request padding $pad bytes" )$( [ "$pace" -gt 0 ] && echo ", pace $pace ms" )"
			echo "### isolated from the running zapret2 (it keeps working for the network)"
			if [ $((t12 + t13)) -gt 0 ] && [ "${BLOCKCHECK_PRE:-1}" != 0 ] && [ -x "$EXE_DIR/diag.sh" ]; then
				yt=; echo "$domains" | tr ' ' '\n' | sed 's#/.*##' | grep -qE "$YT_RE" && yt=youtube
				echo "### check before the run: every domain without zapret2$( [ -n "$yt" ] && echo ", and the video servers YouTube names" )"
				"$EXE_DIR/diag.sh" precheck "$( echo $domains | tr ' ' ',' )" $yt > $BC_LOG.pre 2>&1
				grep -E '^#pre' $BC_LOG.pre
				if [ -n "$yt" ]; then
					"$EXE_DIR/diag.sh" skipcache measure switch blockcheck > $BC_LOG.sc 2>&1
					grep -v '^#' $BC_LOG.sc
					l=$( grep '^#sc' $BC_LOG.sc | head -n 1 ); echo "$l"
					case "$l" in
						'#sc|'*) echo "$l" | awk -F'|' '{ print "### YouTube cache: the cache of the provider answered " $2 " of " $3 " video requests within 5 s, the servers of Google " $4 " of " $5 " (shown only: the modes of the devices of the cache switch decide)" }' ;;
						'#sc-skip|stopped') echo "### YouTube cache: not measured (zapret2 is not running)" ;;
						'#sc-skip|'*) echo "### YouTube cache: not measured (YouTube names no cache of the provider for this address)" ;;
					esac
				fi
				if grep -q '^#prectl|ok|' $BC_LOG.pre; then
					keep=$( awk -F'|' -v D="$domains" '
						$1 == "#pre" { c[$2] = $9 }
						$1 == "#pre-yt" && $10 != "addr" && $10 != "open" { y[++ny] = $2 }
						END {
							n = split(D, a, " ")
							for (i = 1; i <= n; i++) { h = a[i]; sub(/\/.*/, "", h); k = "-"; if (h in c) k = c[h]
								if (k != "addr" && k != "proxy") { out[++m] = a[i]; s[h] = 1 } }
							for (i = 1; i <= ny && m < 10; i++) if (!(y[i] in s)) { out[++m] = y[i]; s[y[i]] = 1 }
							for (i = 1; i <= m; i++) printf "%s%s", (i > 1 ? " " : ""), out[i]
						}' $BC_LOG.pre )
					l=$( awk -F'|' '$1 == "#pre" && ($9 == "addr" || $9 == "proxy") { printf "%s%s (%s)", (n++ ? ", " : ""), $2, $9 }' $BC_LOG.pre )
					[ -n "$l" ] && echo "### not tested (filtered by address / a proxy of the router): $l"
					l=$( for d in $keep; do case " $domains " in *" $d "*) ;; *) printf '%s ' "$d" ;; esac; done )
					[ -n "$l" ] && echo "### YouTube video servers added: $l"
					if [ -z "$keep" ]; then
						echo "### nothing left to test: every domain is filtered by address or unreachable - no strategy opens it for sure"
						[ -f $BC_WD ] && { pkill -P "$(cat $BC_WD)" sleep 2>/dev/null; kill "$(cat $BC_WD)" 2>/dev/null; }
						rm -f $BC_WD
						echo "### $(date) done"
						echo 3 > $BC_LOG.rc
						exit 0
					fi
					domains=$keep
					echo "### tested: $domains"
				else
					echo "### the check without zapret2 does not work on this router: every domain is tested"
				fi
			fi
			bc_shield_up || echo "WARNING: cannot shield blockcheck2 from the running zapret2"
			export CURL_OPT="--local-port $BC_SHIELD_PORTS"
			bcurl=
			if [ -x "$CURL_H3_BIN" ]; then
				[ $h3 = 1 ] && ! curl -V 2>/dev/null | grep -q '^Features:.*HTTP3' && bcurl=$CURL_H3_BIN
				[ $t13 = 1 ] && curl -V 2>/dev/null | head -n 1 | grep -q 'mbedTLS/2\.' && bcurl=$CURL_H3_BIN
			fi
			if [ -n "$bcurl" ]; then
				export CURL=$bcurl
				echo "### curl of blockcheck2: $bcurl (downloaded, with HTTP/3)"
			elif [ $h3 = 1 ] && [ -z "$( curl_h3 )" ]; then
				echo "### NOTE: curl on this router has no HTTP/3: the QUIC test is skipped (\"Download curl with HTTP/3\" on this page)"
			fi
			vars="SCANLEVEL=$lvl IPVS=$ipvs REPEATS=$rep PARALLEL=$par_rep CURL_MAX_TIME=$cmt ENABLE_HTTP=$http ENABLE_HTTPS_TLS12=$t12 ENABLE_HTTPS_TLS13=$t13 ENABLE_HTTP3=$h3"
			[ "$pad" -gt 0 ] && vars="$vars CURL_PAD=$pad"
			[ "$pace" -gt 0 ] && vars="$vars PACE=$pace"
			set -- $domains
			if [ "$par" -gt 1 ] && [ $# -gt 1 ]; then
				rm -rf $BC_DIR; mkdir -p $BC_DIR
				l4=tcp
				[ $h3 = 1 ] && l4=udp
				[ $h3 = 1 ] && [ $((http + t12 + t13)) -gt 0 ] && l4=tcpudp
				names=
				for d in $domains; do
					n=$( echo "$d" | tr '/?=&%~' '______' )
					names="$names $n"
					echo "$n|$l4|$d|$vars"
				done > $BC_DIR/spec
				echo "### $# domains, up to $par blockcheck2 instances at once"
				bc_run_parallel "$par" $BC_DIR/spec $BC_DIR $BC_LOG
				echo
				bc_merge_summary $BC_DIR $names
				rc=0
				for n in $names; do
					r=$( cat $BC_DIR/$n.rc 2>/dev/null )
					[ "${r:-1}" != 0 ] && rc=${r:-1}
				done
			else
				env $vars DOMAINS="$domains" BATCH=1 "$BC_SCRIPT" </dev/null
				rc=$?
			fi
			[ -f $BC_WD ] && { pkill -P "$(cat $BC_WD)" sleep 2>/dev/null; kill "$(cat $BC_WD)" 2>/dev/null; }
			rm -f $BC_WD
			echo "### blockcheck2 exit code $rc"
			bc_shield_down
			echo "### $(date) done"
		} >> $BC_LOG 2>&1
		echo $rc > $BC_LOG.rc
		;;

	status)
		if running; then
			echo "state: running"
		elif [ -s $BC_LOG.rc ]; then
			echo "state: finished rc=$( cat $BC_LOG.rc )"
		elif [ -f $BC_LOG ] && grep -q '^### aborted' $BC_LOG; then
			echo "state: aborted"
		elif [ -f $BC_LOG ]; then
			echo "state: interrupted"
		else
			echo "state: never run"
		fi
		;;

	abort)
		aborted=0
		if [ -f $BC_WD ]; then
			wdp=$( cat $BC_WD 2>/dev/null )
			if [ -n "$wdp" ] && [ "$wdp" != "$$" ]; then
				pkill -P "$wdp" sleep 2>/dev/null
				kill "$wdp" 2>/dev/null
			fi
			rm -f $BC_WD
		fi
		if running; then
			aborted=1
			pid=$( cat $BC_PID )
			tree_kill "$pid"
			echo "### aborted $(date)" >> $BC_LOG
			echo "blockcheck aborted"
		else
			echo "no blockcheck running"
		fi
		rm -f $BC_PID
		for t in $( nft list tables 2>/dev/null | awk '$2=="inet" && $3 ~ /^blockcheck/ {print $3}' ); do
			nft delete table inet "$t" 2>/dev/null && echo "removed nft table $t"
		done
		[ $aborted = 1 ] && kill_bc_nfqws
		bc_shield_down
		zap_log "blockcheck abort requested"
		;;

	*)
		die "usage: blockcheck.sh start ... | status | abort"
		;;
esac
exit 0
