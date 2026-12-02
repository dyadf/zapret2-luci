#!/bin/sh

[ -d /tmp/zapret2.d ] || mkdir -m 755 /tmp/zapret2.d 2>/dev/null
PID_FILE=/tmp/zapret2.d/script-exec.pid

if [ -f $PID_FILE ]; then
	if kill -0 "$( cat $PID_FILE 2>/dev/null )" 2>/dev/null; then
		echo "ERROR: another task is already running (see $PID_FILE)" | awk 'NR==1'
		exit 70
	fi
	rm -f $PID_FILE
fi

LOG_FILE=$1
RC_FILE=$1.rc
SH_FILE=$2
shift 2

if [ ! -e "$SH_FILE" ]; then
	echo "ERROR: script $SH_FILE not found!" | awk 'NR==1'
	exit 71
fi
case "$( readlink -f "$SH_FILE" )" in
	"$( cd "$(dirname "$0")" && pwd -P )"/*.sh) ;;
	*) echo "ERROR: only the scripts of $(dirname "$0") can be run this way" | awk 'NR==1'; exit 73 ;;
esac
case "$LOG_FILE" in
	/tmp/zapret2*) case "$LOG_FILE" in *..*|*/./*) echo "ERROR: bad log file name" | awk 'NR==1'; exit 74 ;; esac ;;
	*) echo "ERROR: the log must be /tmp/zapret2*" | awk 'NR==1'; exit 74 ;;
esac
if [ ! -x "$SH_FILE" ]; then
	echo "ERROR: script $SH_FILE is not executable!" | awk 'NR==1'
	exit 72
fi

start-stop-daemon -S -b -m -p $PID_FILE -x /bin/sh -- -c '
	LOG_FILE=$1
	RC_FILE=$2
	SH_FILE=$3
	shift 3
	printf "" > $LOG_FILE
	printf "" > $RC_FILE
	$SH_FILE "$@" >> $LOG_FILE 2>&1
	RET_CODE=$?
	echo $RET_CODE > $RC_FILE
' sh $LOG_FILE $RC_FILE $SH_FILE "$@"

RET_CODE=$?
if [ $RET_CODE != 0 ]; then
	echo "ERROR: script $SH_FILE not executed! ret_code = $RET_CODE" | awk 'NR==1'
	exit $RET_CODE
fi
echo "Script $SH_FILE running..." | awk 'NR==1'
exit 0
