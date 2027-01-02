#!/bin/sh
# Called from the SDK work directory before extraction.
set -eu
url=$1
archive=$2
expected=$3
if [ "${#expected}" != 64 ] || printf '%s' "$expected" | grep -q '[^0-9a-f]'; then
	echo "Set SDK_SHA256 to the lowercase SHA-256 digest for the selected SDK_URL" >&2
	exit 1
fi

valid() {
	[ -f "$1" ] && [ "$(sha256sum < "$1" | cut -d ' ' -f1)" = "$expected" ]
}

if valid "$archive"; then
	exit 0
fi
part=$(mktemp "./$archive.part.XXXXXX")
trap 'rm -f "$part"' EXIT
trap 'exit 1' HUP INT TERM
fallback=$url
case "$url" in
	https://downloads.openwrt.org/releases/*)
		fallback=https://mirror.math.princeton.edu/pub/openwrt/${url#https://downloads.openwrt.org/} ;;
esac
for attempt in 1 2 3; do
	case "$attempt" in
		1) source_url=$url; set -- --max-time 180 ;;
		2) source_url=$fallback; set -- --http1.1 --max-time 900 ;;
		3) source_url=$url; set -- --http1.1 --max-time 1200 ;;
	esac
	if [ "$attempt" -gt 1 ]; then sleep "$attempt"; fi
	echo ">>> downloading $archive (attempt $attempt/3, offset $(wc -c < "$part"))"
	if curl -fsSL --connect-timeout 20 --speed-limit 32768 --speed-time 45 "$@" -C - -o "$part" "$source_url"; then
		if valid "$part"; then
			mv -f "$part" "$archive"
			exit 0
		fi
		echo "SDK checksum mismatch" >&2
		: > "$part"
	else
		# A server that rejected the requested range needs a fresh transfer.
		case $? in 33|36) : > "$part" ;; esac
	fi
done
echo "Failed to fetch a verified SDK archive" >&2
exit 1
