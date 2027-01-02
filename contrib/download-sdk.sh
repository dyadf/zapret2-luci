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
for attempt in 1 2 3; do
	set --
	if [ "$attempt" -gt 1 ]; then
		sleep "$attempt"
		set -- --http1.1
	fi
	echo ">>> downloading $archive (attempt $attempt/3 $*)"
	if curl -fsSL --connect-timeout 20 --max-time 600 --speed-limit 1024 --speed-time 45 "$@" -o "$part" "$url"; then
		if valid "$part"; then
			mv -f "$part" "$archive"
			exit 0
		fi
		echo "SDK checksum mismatch" >&2
	fi
done
echo "Failed to fetch a verified SDK archive" >&2
exit 1
