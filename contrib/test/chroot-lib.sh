umount_all()
{
	local d=$1 i m
	for i in 1 2 3 4 5; do
		m=$(awk -v D="$d/" 'index($2 "/", D) == 1 { print $2 }' /proc/mounts | sort -r)
		[ -z "$m" ] && return 0
		for x in $m; do umount "$x" 2>/dev/null || umount -l "$x" 2>/dev/null; done
	done
	echo "!!! still mounted below $d:"; awk -v D="$d/" 'index($2 "/", D) == 1' /proc/mounts
	return 1
}

mount_root()
{
	local d=$1
	mkdir -p "$d/proc" "$d/sys" "$d/dev" "$d/tmp"
	mount -t proc proc "$d/proc"
	mount -t sysfs sys "$d/sys"
	mount -t tmpfs -o mode=755,size=1m devtmp "$d/dev"
	mknod -m 666 "$d/dev/null" c 1 3
	mknod -m 666 "$d/dev/zero" c 1 5
	mknod -m 666 "$d/dev/full" c 1 7
	mknod -m 666 "$d/dev/random" c 1 8
	mknod -m 666 "$d/dev/urandom" c 1 9
	mknod -m 666 "$d/dev/tty" c 5 0
	mkdir -p "$d/dev/pts" "$d/dev/shm"
	mount -t devpts -o newinstance,ptmxmode=0666 devpts "$d/dev/pts"
	ln -s pts/ptmx "$d/dev/ptmx"
	ln -s /proc/self/fd "$d/dev/fd"
	ln -s /proc/self/fd/0 "$d/dev/stdin"
	ln -s /proc/self/fd/1 "$d/dev/stdout"
	ln -s /proc/self/fd/2 "$d/dev/stderr"
	mount -t tmpfs tmpfs "$d/tmp"
}

