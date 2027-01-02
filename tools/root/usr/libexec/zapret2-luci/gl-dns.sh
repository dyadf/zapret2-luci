# Explicit GL.iNet DNS diagnostics only. Never read the user's dnsproxy.yaml.
gl_providers()
{
	local file provider index name proto url ip
	for file in /etc/dnsproxy/provider/*; do
		[ -f "$file" ] && [ ! -L "$file" ] || continue
		provider=$(jsonfilter -i "$file" -e '@.provider' 2>/dev/null) || continue
		# Prefer neutral presets. Parental filters can mask working strategies.
		index=$(jsonfilter -i "$file" -e '@.server_list[*].name' 2>/dev/null | awk '
			/^(Standard|Default|Recommended|Security Filter|p0)$/ && !base {base=NR}
			/^(Unfiltered|Uncensored)$/ {best=NR}
			END {if(best || base)print (best?best:base)-1}')
		[ -n "$index" ] || continue
		name=$(jsonfilter -i "$file" -e "@.server_list[$index].name")
		ip=$(jsonfilter -i "$file" -e "@.server_list[$index].address[0]")
		for proto in doh dot; do
			url=$(jsonfilter -i "$file" -e "@.server_list[$index].url_$proto" 2>/dev/null) || continue
			printf '%s|%s|%s|%s|%s\n' "$proto" "$provider" "$name" "$url" "$ip"
		done
	done
}

# Older firmware ships Stubby and DNSCrypt's public DNS stamps.
gl_legacy()
{
	local file
	file=/rom/etc/config/stubby
	[ -r "$file" ] || file=/etc/config/stubby
	if [ -r "$file" ]; then
		awk '/^config / {ip=host="";resolver=($2=="resolver")}
			resolver && $1=="option" {gsub(/[\047"]/,"",$3)
				if($2=="address")ip=$3
				if($2=="tls_auth_name")host=$3
				if(ip~/^[0-9.]+$/ && host && !seen[host]++)print "dot|Stubby|Default|tls://" host "|" ip
			}' "$file"
	fi
	file=/etc/dnscrypt-proxy2/public-resolvers.md
	[ -r "$file" ] || return 0
	# Decode only public DoH entries (type 2), skipping the optional hash list.
	# BusyBox on GL 4.8 has no base64 applet.
	awk '
		function field(   n,s) {
			n=b[p++]; if(n<1 || p+n>size+1)return ""
			while(n--){if(b[p]<33 || b[p]>126)return "";s=s sprintf("%c",b[p++])}
			return s
		}
		function decode(s,   i,j,n,x,k,ip,host,path) {
			if(length(s)>2048)return
			delete b; size=0
			for(i=1;i<=length(s);i++){
				j=index("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_",substr(s,i,1))-1
				if(j<0)return
				x=x*64+j; k+=6
				if(k>=8){k-=8; b[++size]=int(x/(2^k)); x=x%(2^k)}
			}
			if(b[1]!=2)return
			p=10; ip=field()
			do {if(p>size)return; n=b[p++];p+=n%128} while(n>=128)
			host=field();path=field()
			sub(/:443$/,"",host)
			if(ip && host && path)print "doh|" id "|Default|https://" host path "|" ip
		}
		/^## /{id=$2}
		id~/^(cloudflare|google|adguard-dns-doh|quad9-doh-ip4-port443-filter-pri)$/ && /^sdns:\/\/Ag/ {decode(substr($1,8))}
	' "$file"
}

gl_catalog()
{
	if [ -d /etc/dnsproxy/provider ]; then gl_providers; else gl_legacy; fi |
	awk -F"|" '
		NF!=5 || $2!~/^[a-zA-Z0-9_-]+$/ || $3!~/^[a-zA-Z0-9 _-]+$/ {next}
		$1=="doh" && $4!~/^https:\/\/[a-zA-Z0-9.-]+[.][a-zA-Z]+\/[a-zA-Z0-9_\/.-]+$/ {next}
		$1=="dot" && $4!~/^tls:\/\/[a-zA-Z0-9.-]+[.][a-zA-Z]+$/ {next}
		{
			if(split($5,a,".")!=4)next
			for(i=1;i<=4;i++)if(a[i]!~/^[0-9]+$/ || a[i]+0>255 || a[i]~/^0[0-9]/)next
			if((a[1]==198 && (a[2]==18 || a[2]==19)) || (a[1]==100 && a[2]>=64 && a[2]<=127) ||
			   a[1]==0 || a[1]==10 || a[1]==127 || a[1]>=224 || (a[1]==169 && a[2]==254) ||
			   (a[1]==192 && a[2]==168) || (a[1]==172 && a[2]>=16 && a[2]<=31))next
			if(!seen[$4]++ && n++<16)print
		}'
}

gl_packet()
{
	local label IFS=.
	printf '\000\001\001\000\000\001\000\000\000\000\000\000'
	for label in $1; do
		printf "\\$(printf '%03o' "${#label}")%s" "$label"
	done
	printf '\000\000\001\000\001'
}

gl_sample()
{
	local proto provider name url ip host path start ok=0 sum=0 i=0
	IFS='|' read -r proto provider name url ip <<EOF
$1
EOF
	host=${url#*://}; path=/${host#*/}; host=${host%%/*}
	for DNS_PACKET in "$WORK"/question.*; do
		i=$((i+1))
		DNS_LENGTH=$(wc -c < "$DNS_PACKET")
		DNS_QUESTION=$(hexdump -v -e '1/1 "%02x"' "$DNS_PACKET" | cut -c25-)
		start=$(clock_ms)
		case "$proto" in
			doh) probe_doh "$host" "$ip" "$path" || continue ;;
			dot) probe_dot "$host" "$ip" || continue ;;
		esac
		sum=$((sum+$(clock_ms)-start))
		ok=$((ok+1))
	done
	[ "$ok" -ge 2 ] || return 0
	# BusyBox sort does not consistently honour a per-key reverse flag.
	printf '%s|%s|%s|%s|%s\n' "$(((i-ok)*100000+sum/ok))" "$ok" "$((sum/ok))" "$i" "$1"
}

gl_recommend()
{
	local row n=0 i=0 d DNS_QUERY_TIMEOUT=3
	gl_catalog > "$WORK/catalog"
	[ -s "$WORK/catalog" ] || { echo 'GL-DNS|unavailable'; return; }
	# Use the same sample for all providers. Omit proxy names and local suffixes.
	for d in example.com $(awk -F'|' '
		!/^#/ && $2!="fakeip" && length($1)<=253 {
			d=tolower($1)
			if(d=="example.com" || d~/[.](lan|local|internal|home|arpa)$/ || seen[d]++)next
			if($2~/^(spoof|stub|nodns)$/) bad[++b]=d
			else other[++n]=d
		}
		END {
			for(i=1;i<=b && i<=2;i++)print bad[i]
			for(i=1;i<=n && i+b<=2;i++)print other[i]
		}' "$1"); do
		i=$((i+1))
		echo "  DNS sample $i: $d"
		gl_packet "$d" > "$WORK/question.$i"
	done
	if [ "$i" = 1 ]; then echo "  DNS sample 2: youtube.com"; gl_packet youtube.com > "$WORK/question.2"; fi
	while IFS= read -r row; do
		n=$((n+1))
		gl_sample "$row" > "$WORK/score.$n" &
		[ $((n%4)) != 0 ] || wait
	done < "$WORK/catalog"
	wait
	sort -n "$WORK"/score.* | cut -d'|' -f2- | awk -F"|" '
		NR==1 {print "GL-DNS|" $0; print "Recommended GL.iNet preset before strategy selection (most valid answers, then lowest mean time):"}
		{printf "  %s %s / %s  %s  %s  %s/%s  %s ms\n",($4=="dot"?"DoT":"DoH"),$5,$6,$7,$8,$1,$3,$2}
		END {if(!NR) print "GL-DNS|failed"}'
}
