# luci-app-zapret2: technical reference

The overview is [README.md](../README.md) ([Русский](../README.ru.md)); this file is the detailed reference.

LuCI web interface for [zapret2](https://github.com/bol-van/zapret2) on OpenWrt,
modelled on [remittor/zapret-openwrt](https://github.com/remittor/zapret-openwrt)
(`luci-app-zapret`), with package updating built in.

## Pages

| Page | Path | Contents |
|---|---|---|
| Service | `admin/services/zapret2/service` | status table (nfqws2 binary, latest upstream release, version saved for rollback, nfqws2 processes with memory and uptime, auto host list size), autorun and daemon control, debug log switch, reset to defaults, **saved configs** (Previous config = one apply back per click, plus up to 5 configs kept by name: save, restore, delete), update dialog |
| Settings | `admin/services/zapret2/settings` | main settings, NFQWS2 options with the strategy editor, AutoHostList, host lists, `custom.d` incl. the upstream examples, auto update |
| Log Viewer | `admin/services/zapret2/dmnlog` | per-daemon debug logs (`/tmp/zapret2+*.log`) |
| Diagnostics (module) | `admin/services/zapret2/tools` tab | sites check (why a site fails: IP block / DPI / DNS / 16 KB freeze / proxied), DNS comparison, TCP 16-20 check |
| Blockcheck (module) | `admin/services/zapret2/tools` tab | upstream `blockcheck2.sh` in the background: domains, protocols, scan level, attempts, time limit, live log, summary, **universal strategies** (with two or more domains: every strategy grouped over the domains it opened, most universal first, *Apply* into a profile), abort |
| Autotune (module) | `admin/services/zapret2/tools` tab | automatic strategy selection with blockcheck2 for the general TLS, Google and QUIC profiles: ranked candidates, applied with one button |
| Strategy catalogs (module) | `admin/services/zapret2/tools` tab | the upstream strategy sources (z2k, nfqws2-keenetic, blockcheckw, nfqws2-router (formerly nfqws2-flowseal), zapret2-discord-youtube-strats, youtubediscord): update, checks, offered/rejected lists, and selection by these ready-made strategies |

**Lite mode** (`admin/services/zapret2/lite`, `lite.sh`) keeps the last measurements in
`/etc/zapret2-luci/lite.res` and the selected indices in `lite.pos`. Each index refers to
the deduplicated list of positive results for one profile, including partial results.
`choices` supplies the list on demand. `next` and `prev` wrap and skip unreliable entries.
`pick` takes a profile and an index. `save` records a user-confirmed strategy in `lite.stable`.
`stable` restores it by content even when the list order changes. Rejected strategies
are tracked by content in `lite.rejected` until the profile is measured again.

The configuration snapshot in `lite.on` includes the five profiles and the YouTube switches.
`lite.off` records external changes. Only affected profiles are paused. `resume` takes a fresh
snapshot without applying anything. `rescan` measures one profile. A normal rollback applies
to the whole configuration and synchronizes the selectors. Lite checks the rendered actions
against the requested changes and the generated configuration. An unrestricted TLS profile
ahead of Google can prevent application of a Google change.

The optional video comparison uses two 7.5 MB ranges per finalist and excludes timeouts,
unstable rates and endpoint changes from the score. A separate request checks the leader
at up to 500,000 bytes/s for 30 MB with an eight-second low-speed timeout. A completed
request checks continuity at that rate. It does not measure peak speed or simulate a player.
The IPv6 comparison uses the same host as the IPv4 comparison and only runs with a default route.
A missing reply may mean the host has no AAAA record.

A full Lite run selects five finalists each for TLS, Google and QUIC, and three each for Discord voice and voice TLS.
The UDP test depends on ucode-mod-socket. The voice TLS test runs independently. Lite uses local catalogs unless
CATALOG_ENABLE is set. Full setup enables the automatic YouTube checks and starts Telegram with the configured
Worker or domain, falling back to the public list on a fresh setup.

The run forms of Autotune, Strategy catalogs, Blockcheck and Diagnostics keep
their inputs on the router (`/etc/zapret2-luci/ui-prefs.json`, saved on every
change, read only by these pages).

## External host lists

*Settings → Host lists → External host lists*: any number of list URLs, an
optional schedule (cron task `zapret2-luci-hostlists`, kept by
`sync_config.sh`) and an *Update now* button. `hostlist-ext.sh update`
downloads every URL and merges them into one nfqws2 hostlist,
`/opt/zapret2/ipset/zapret-hosts-ext.txt` (use it with
`--hostlist=/opt/zapret2/ipset/zapret-hosts-ext.txt` in a profile):

* understood: plain domains, hosts files (`0.0.0.0 domain ...`), adblock /
  AdGuard rules (`||domain^$opts`), `*.domain` / `.domain`, URLs (the host is
  taken), comma lists, zapret's `^domain`; gzip sources by content;
* dropped and counted: comments, `@@` allow rules, IPv4/IPv6/CIDR, non-ASCII
  (IDN) names, single labels, malformed names; `localhost`;
* lowercased, deduplicated, subdomains folded under a listed parent (nfqws2
  matches subdomains itself);
* a source that fails (HTTP error, timeout, an HTML page instead of a list, no
  valid entry) keeps its previous result from `ipset/.ext-sources/`, so an
  outage or a captive portal never empties the list; a URL removed from the
  settings is forgotten;
* the file is rewritten only when its content changes (flash wear), and
  nfqws2 rereads a changed list by itself — no restart.

## Automatic strategy selection

`autotune.sh` (page *Autotune*) tunes the actions of up to four profiles of
`NFQWS2_OPT` and leaves everything else alone — filters, hostlists, blobs and
the other profiles:

| Profile | Found as |
|---|---|
| general TLS | the first TLS/443 profile without an include list (`--hostlist`, `--hostlist-domains`, `--ipset*`, `<HOSTLIST>`) |
| Google | a profile with `--hostlist=...google...` or `--name=google*` |
| QUIC | the first QUIC/udp 443 profile without an include list |
| Discord voice | a profile with `--filter-l7=` discord/stun or `--payload=` discord_ip_discovery/stun; none = one is put in front of the others on Apply (`--filter-udp=19294-19344,50000-50100 --filter-l7=discord,stun`) |
| Discord voice, TLS | a profile on the ports 2053, 2083, 2087, 2096, 8443 without 443 (the preset's `discord_tls`); none = `--filter-tcp=2053,2083,2087,2096,8443 --hostlist-domains=discord.media` in front |

**Discord voice** has no domain list: the run asks `latency.discord.media` for the voice
servers nearest to the router (three regions) and sends each the first packet of a voice call
(IP Discovery, the packet the DPI looks for) from the candidate's test ports; a server that
answers = open. The probe is `voiceprobe.uc` and needs the ucode socket module: the package
carries OpenWrt's own `ucode-mod-socket` for 24.10 (ipk) and 25.12 (apk), every architecture,
and installs the one of the router right after its own install, without the internet
(`ucsock.sh`; the sha256 is checked first). OpenWrt 23.05 has no such package: the profile is
not offered there. The strategy catalogs bring voice strategies too (the plugin catalog, the
`voice*.txt` INI catalogs and the voice profiles of presets). The guard after Apply checks the
voice servers through the running zapret2.

**Discord voice, TLS**: the control connection of a call is the voice gateway, a WebSocket
over TLS to an endpoint Discord names per call (`c-<place>-<id>.discord.media:<port>`, the port one of
the Cloudflare ones 2053, 2083, 2087, 2096, 8443; the names live only for the call).
The voice servers take TLS on those ports (under the name ya.ru it opens), any
`*.discord.media` name hangs there = the DPI by name, which a strategy can beat. The check does what
the client does up to its first answer: the voice servers that accept a TCP connection on 2053 (the
GCP ones carry UDP only), one of the five ports each, TLS under a name of that form, the WebSocket
upgrade `GET /?v=8`; open = `101` and the gateway's Hello frame (`{"op":8,...}`), which every voice
server sends without an account. The TLS strategies of the catalogs are its candidates. No other
project checks these ports (their tests open discord.com and the main gateway on 443).

1. candidates: the *Strategy catalogs* page takes them from the plugin
   catalog `/usr/share/zapret2-luci/strategies.txt` and from the source
   catalogs (see below), or from only one of them (no blockcheck2 at all,
   zapret2 keeps working; scan level quick = the first entry of every
   technique of every catalog, standard = three, force = all). *blockcheck2*
   runs upstream `blockcheck2.sh` on the first domain of every selected profile
   (TLS 1.3, or HTTP/3 for QUIC), one profile after the other, **next to the
   running zapret2** (see "blockcheck2 in isolation" below);
   *Both* combines them. The strategy in use and a `--lua-desync=pass`
   **baseline** are always added;
2. zapret2 runs again; every candidate replaces the profile's actions
   (`--payload`, `--lua-desync`, `--in-range`, `--out-range`) in a copy of the
   real config and is validated by `check-opt.sh`. Then every candidate runs
   as its own test nfqws2 instance, one at a time: candidate n gets
   NFQUEUE 41000+n and the local ports 42000+n*100..+99, a temporary nft table
   queues only those source ports to it, and curl probes are bound to the same
   range — so a result can only belong to its candidate. The queued packets get
   DESYNC_MARK (the running zapret2 skips them); the test instances use their
   own fwmark bit 0x08000000, because nfqws2 ignores packets carrying its own
   fwmark. The live config is not touched and zapret2 is not restarted;
   Candidates never run next to each other (the zapret2 manual warns that
   parallel attempts can hit a site's rate limit, and some DPI punishes a
   client for a while after a detection): the `pass` baseline runs first, then
   one candidate at a time; a candidate probes all its domains at once
   (different sites), the attempts of
   a domain one after the other. A probe counts only when the page arrived
   completely or with at least 64 KB — an answer that freezes after the
   headers (DPI cutting the flow at ~16 KB) is logged as *stalled* and is a
   failure;
   Every candidate is validated right before it is measured, and the catalog
   entries come by turns from every technique; with scan level *all* the
   first pass takes as many as the time limit allows and stops in time for
   the re-checks (a fifth of the limit, 2-15 minutes), so a long list is cut,
   not the results;
3. the first pass only picks: the best of every profile (**Final checks**
   next to each profile on the page, 1-30, 5 by default; `autotune.sh start`
   argument 15: a number for all or `tls:5,google:3,quic:5,p4:5`) and the
   strategy in use are measured again, with at least 3 attempts per
   domain (marked ✓ on the page). For the general TLS profile they also get
   the **TCP 16-20** check: a 64 KB upload through the strategy to hosting
   providers of the hyperion-cs/dpi-checkers list (one host per provider,
   only hosts that answer); a freeze there is the TSPU 16-20 KB limit. The
   ranking puts the re-checked ones that passed it first, and the page shows
   the best one as *Recommended* with *Apply to NFQWS2_OPT*;
   **CDN files**: the general TLS profile also downloads a few files from
   CDN networks (Cloudflare, Fastly/jsDelivr, Akamai, Wikimedia, Yandex by
   default; editable on the page) through every candidate. A download counts
   as a success only when the file arrives completely and at least half as
   fast as without bypass (threshold from the baseline); a CDN that does not
   work without bypass either is not counted. A strategy that slows CDNs down
   or breaks them loses;
   **side by side** (every profile): a provider's filter lets
   a connection through or not from one minute to the next, so finalists
   checked one after the other compare minutes, not strategies. After the
   final checks the finalists (the best 5 re-checked ones that opened every
   site, the best one with fake packets, the strategy in use and "no bypass"
   as the control) run as the profiles of ONE test nfqws2; every round each
   makes one handshake in the same second - to the servers filtered by address
   when the profile has such (YouTube servers that give no answer without
   bypass under any name: the hard ones of the run plus rr1..rr8 of their
   googlevideo cluster in the same /24), else to its blocked sites, turning
   from round to round. Per strategy: got through, within 1 s, rounds won/lost
   against the strategy in use with the chance that it is luck (sign test),
   and for filtered servers the expected delay of a player (failed share x
   5.4 s + mean handshake time). On filtered servers the page replaces the
   strategy in use only by one that beat it clearly (chance below 5 %); on
   ordinary sites a clear loser is never recommended. 150 handshakes at most,
   4 s between rounds, an early end once the result is clear: the filter
   punishes an address that fails often, and that is the household's address
   (`AUTOTUNE_HARDMIX=0` off). The provider's own YouTube cache servers
   (`rrN---sn-<code>-<code>.googlevideo.com`) are never "filtered by address":
   their slow answer for a video not in the cache is the server, not the DPI;
   **the check before the run** (Autotune, Strategy catalogs, Blockcheck in
   both methods): every domain of the TLS profiles is first asked without
   zapret2, isolated (`diag.sh precheck`: the router's own connections carry
   the DESYNC_MARK, the running zapret2 and the network are untouched) - 3
   handshakes under a name nobody blocks at the domain's address first, then
   2 under its own name: open, blocked by name (what a strategy can open),
   filtered by address (silent under any name: taken out of the run, never
   probed - no strategy opens it for sure and every failure makes the filter
   punish the address), refused (the server refuses any name: stays), behind a
   proxy of the router (198.18.0.0/15: taken out). A profile with YouTube names
   also gets the video servers YouTube names for this address that are blocked
   by name and the provider's cache; the ones filtered by address are named,
   not probed (the box `*.googlevideo.com` under the Google profile, on by
   default; the profile's own list holds no googlevideo names - they differ
   for every provider and are found anew at each run; start argument 16
   `nogv` = off). After it the side by side check stays on the blocked sites. A
   control (a site nobody blocks, the same way) that fails = nothing is taken
   out (`AUTOTUNE_PRE=0` / `BLOCKCHECK_PRE=0`: off);
   **families first** (fast method): a profile with more than 400
   candidates is scanned by 6 samples of every family (the desync functions in
   their order, the kinds of fooling, the blobs), then the rest of the families
   a sample of which answered; the families whose samples all failed are
   scanned only when nothing opened every site. Fewer hours and fewer failed
   connections for the filter to count (`AUTOTUNE_FAMILY=0`: one pass);
   **drift**: the strategy in use is measured once more at the very end;
   when it opens clearly less than at its check, the page says in red that the
   filter changed during the run and the ranking mixes two states;
   **guard**: `autotune.sh apply` (every Apply button) measures the
   blocked domains of the profile right before the change and again 2, 15 and
   60 minutes after it (`autotune.sh guard`); clearly fewer open = the result
   pages say "worse" and offer the rollback;
4. the candidates are ranked: most domains opened, then the fastest. Domains
   that open on the baseline (no bypass at all) are not counted, otherwise any
   strategy would look good on them; when every domain opens without bypass
   the page says the numbers are meaningless.
   **DNS first**: before measuring, every domain is resolved by the router
   and by encrypted resolvers (DoH: Cloudflare, Google, AdGuard, NextDNS, by
   name and by address; DoT handshake on port 853; plain DNS to 8.8.8.8 -
   `diag.sh dnsv`). A provider that replaces DNS answers would send every
   probe to a wrong address, so such a domain is measured at the addresses the
   encrypted resolvers give (`curl --resolve`; `AUTOTUNE_DNS_FIX=0` turns it
   off): its numbers then say what opens once the router resolves through
   DoH/DoT. The page still names these domains in red - the devices do not
   reach them until the router DNS is fixed - says what answers from this
   router and where to set encrypted DNS (GL.iNet panel or
   `https-dns-proxy`), and which of them open without any strategy at
   the right address (only DNS keeps them closed). When no strategy opened
   anything, the page and the log say whether DNS is the cause, is not (then
   most likely an address block, also when nothing opened at the right
   addresses) or could not be checked. *Apply* writes the chosen strategy into UCI
   (`autotune.sh render`) and goes through safe-apply with the confirmation
   dialog. blockcheck and safe-apply refuse to run while a selection runs.
   There is no time limit on the pages (`max_minutes` 0; a 2-day watchdog
   stays as a backstop). The ranking is rewritten after every measuring, so
   the page shows it while the run goes on. *Abort* ranks what was measured
   until then (`#partial|<queued>|<measured>`); a measuring cut in the middle
   keeps the previous complete result of that candidate; an abort while
   blockcheck2 still scans keeps what it reported working (`#found|<profile>|<strategy>`,
   not measured). Each page keeps its own last run (`/tmp/zapret2.d/at.<page>.{log,res}`,
   `autotune.sh status <page>`): a catalog run does not replace the Autotune results. "in use" on
   the page compares with what NFQWS2_OPT holds now (`autotune.sh actions`),
   not with the strategy that was in use when the run started.

### blockcheck2's strategies, every one on all sites at once

blockcheck2 goes domain after domain (all strategies on the first domain,
then the second, ...). Autotune does not run it against the sites at all: it
takes the list of strategies blockcheck2 would test - made by blockcheck2
itself in SIMULATE mode (nothing is sent, its firewall rules only point at
localhost; `bc_list` in comfunc.sh, the list of the zapret2 release ships as
`/usr/share/zapret2-luci/bc-list.<md5 of blockcheck2>.gz`, any other release
makes its own once per boot; phase-zero techniques are left out) - and
measures every strategy on ALL domains of the profile at the same time, in an
isolated test nfqws2 (with the fast method 48 of them per nfqws2). The scan
level takes the strategies by turns over blockcheck2's techniques: quick =
the first of each (about 60 for TLS), standard = five of each (about 300),
all = every one (about 9300). Each profile (general TLS, Google, QUIC) is
measured on its own domains. The ranking puts first the strategy that opened
the most sites on every attempt (all of them, ideally), then the re-checked
ones, then the fastest.

Every candidate is first screened with one attempt on the first domain that
is blocked without bypass; only a strategy that opens it is measured on all
domains (most do not - fewer connections for the DPI to see). The strategy in
use is always measured on all of them. A strategy that opens every domain is
logged at once (`** all N domains opened`) and the ranking is updated after
every measuring, while the search goes on to the end or to Abort.
*Recommended* is offered only when it is really better than the strategy in
use (more sites, or as many and at least 20 % faster); when no strategy opens
every domain, the page shows the pair of strategies that covers the most of
them (two profiles with hostlists would be needed - not done automatically).

### blockcheck2 in isolation

Neither the Autotune page nor the Blockcheck page stops zapret2 any more.
blockcheck2's curl is bound to the local ports 62000-62999 (`CURL_OPT`), and a
table `zapret2_bcshield` gives exactly those connections - the router's own,
both directions, the fakes of blockcheck2's nfqws2 included - the
DESYNC_MARK of the running zapret2 in the output hook and in prerouting
(priority -150, before its hooks). zapret2's rules skip packets with that
mark; blockcheck2 itself uses another mark (0x10000000) and its own table,
so it still intercepts its connections and nothing is processed twice. Abort
removes the shield and only blockcheck2's own nfqws2 (started with `--uid`),
never the service.

### Fast method (blockcheckw)

*Method: fast* uses the method of rcd27/blockcheckw with these candidates and
the same isolation. Instead of one test nfqws2 per candidate, up to 48
candidates of a profile become the profiles of **one** test nfqws2, each with
`--filter-mark=<i>/0xFFFF` behind the profile's own filters. The nft table maps
the probe port range of candidate i to the packet mark DESYNC_MARK+i (one map,
not a rule per candidate) and queues all of them to one NFQUEUE; nfqws2 picks
the profile by the mark of the first packet and keeps it in its conntrack, so
the replies need no mark. The group is validated by nfqws2 in one go (a
rejected group is narrowed down candidate by candidate). Scan = one HEAD
request per blocked domain, six candidates at a time (blockcheckw `scan`);
then, best scan results first, candidates are checked alone with at least
3 full page loads per domain until as many as set in **Final checks** of the
profile (5 by default) work every time (blockcheckw `check --take`; the strategy in use is always checked; a
domain that none of 3 checked strategies opens every time is not required
from the rest), with
the TCP 16-20 check for the general TLS profile. Needs nfqws2 with
`--filter-mark` (zapret2 1.0.5+), otherwise the thorough method is used.

The catalog follows rules the test suite enforces: only stock
zapret-lib/zapret-antidpi functions and the built-in blobs (every entry is
started by the real nfqws2 in the tests); no phase-zero techniques (syndata,
oob, wssize, synack) because the profiles they would land in are only chosen
after the hostname is known; TTL fakes through autottl only. These are the
mistakes of catalogs that ship strategies relying on custom Lua functions or
blob files a stock install does not have, or that score domains which are not
blocked in the first place.

## NFQWS2_OPT layout and ports

A strategy applied from Autotune / Strategy catalogs is written in one layout:
the global declarations (`--blob=`, `--lua-init=`) on the first line, then
one profile per line ending in `--new`, an empty line after each.

The parameters of the *NFQWS2 options* tab are automatic: each has a switch
Automatic | By hand; an automatic one is set on every apply and shown read-only,
one set by hand is kept (its name goes into the option
`NFQWS2_MANUAL`, "none" = nothing by hand; an older `NFQWS2_PORTS_SYNC=0` still
means the four port parameters are by hand). At an upgrade every value that
differs from the automatic one is kept as set by hand. Automatic values:
`DESYNC_MARK` / `DESYNC_MARK_POSTNAT` = 0x40000000 / 0x20000000, another free
bit of 0x80000000, 0x10000000 when a firewall table of other software sets
that mark or a routing rule names it; `FILTER_MARK` = none; the packet counts =
20 / 3 (TCP out / in) and 5 / 3 (UDP), raised to the packet a profile names
(`--out-range` / `--in-range` with `n` or `d`, up to 200) and to 10 incoming
TCP packets with the automatic host list or an `--in-range`.

The automatic `NFQWS2_PORTS_TCP` / `NFQWS2_PORTS_UDP` are the union of the
`--filter-tcp=` / `--filter-udp=` ports of the profiles; a protocol whose
profile has no port filter keeps its ports. The ports where nfqws2 gets
every packet of a connection (`NFQWS2_PORTS_TCP_KEEPALIVE` /
`NFQWS2_PORTS_UDP_KEEPALIVE`) follow too - only the ports of a profile that acts
past the first packets: HTTP requests (port 80 without a payload filter, an
`http` payload or l7) or an `--out-range` past `NFQWS2_*_PKT_OUT`; none = 0
(every packet costs CPU). With the switch off both are set by hand (port lists).

## Strategy catalogs

Page *Strategy catalogs* (after *Autotune*): community strategy sources,
taken from where they live, checked, and
measured on your domains the same way as on the Autotune page (no blockcheck2,
zapret2 keeps running). Sources (`catalog.sh sources`, UCI list `CATALOG_SRC`,
stored by `catalog.sh set`):

| id | Repository | What is read |
|---|---|---|
| `z2k` | necronicle/z2k (`z2k-enhanced`) | `strats_new2.txt` (RKN, YouTube, googlevideo autocircular profiles) and `quic_strats.ini`; blob names from the `--blob=` lines of `files/S99zapret2.new` |
| `keenetic` | nfqws/nfqws2-keenetic | `etc/nfqws2/nfqws2.conf` (`NFQWS_ARGS*`), blobs from `etc/nfqws2/blobs` |
| `blockcheckw` | rcd27/blockcheckw | `strategies/tls13.txt`, one strategy per line |
| `flowseal` | klaymm/nfqws2-router (formerly klaymm/nfqws2-flowseal) | `strategies/*.conf` (every profile of `NFQWS_ARGS_CUSTOM`), blob names from `nfqws2.conf`, files from `flowseal/blobs` |
| `kinlay` | kinlay0/zapret2-discord-youtube-strats | the `*.bat` winws2 presets of the root (lines joined, quotes and `%variables%` dropped), blob names from `lua/blobs.lua`, files from `bin/` |
| `zemidala` | zemidala/nfqws2-strategies | `data/` read by the general reader (strategies by provider, `data/AS<n>.json`). Off by default and not in the snapshot (the repository states no license): the router downloads it when the source is ticked |
| any GitHub link | *Other sources* | the general reader: without a `catalogs/` folder the tree is searched for files that can hold strategies (`txt ini conf cfg bat cmd sh json list md new`, a `*blob*.lua`; not host lists, tests, build folders; the 100 most likely, 1 MB each) and each is read by its content. JSON through ucode (`catjson.uc`): a list of option strings is one strategy when no element has a space and one strategy per element otherwise, a string value holding a command is a strategy, `proto`/`protocol`/`kind` next to it names the kind. Text: lines joined over `^`, a trailing backslash and an open double quote (empty and comment lines inside skipped), the part from the first `--`, quotes and `%VAR%` / `$VAR` dropped, cut at the first word that is not an option; a value with shell characters is not taken. Profiles are split at `--new`, rotating ones per `strategy=N`. Blob names come from `--blob=` lines and a Lua table `name = "file.bin"`, the files from the repository. Everything then goes through the same checks as the other sources |
| `user` | `/etc/zapret2-luci/catalog-user/*.txt` on the router | one strategy per line; `udp*` / `*quic*` = QUIC, the rest TLS. Present when the folder has files, never stored in UCI. |
| `youtubediscord` | youtubediscord/zapret — removed from GitHub; its archived catalogs ship with the package (`/usr/share/zapret2-luci/sources/youtubediscord.tar.gz`, made by `contrib/pack-youtubediscord.py`) | the winws2 single techniques, the advanced/basic strategies and the built-in presets |

Flowseal/zapret-discord-youtube is not a source: it uses winws (zapret 1)
options, which nfqws2 does not understand; its strategies converted to nfqws2
are part of the youtubediscord presets. Other sources: a GitHub repository
with INI catalogs under `catalogs/` (`tcp*.txt`, `udp*.txt`), or the URL of one file
(INI named `tcp*`/`udp*`, or one strategy per line).

A source is downloaded only when it changed: a GitHub source is asked for its
last commit first (`<repo>.git/info/refs`, under 1 KB, no API limit); the same commit as at the
last download, the same plugin and zapret2 build (the lint key) and every `ext_*` blob of its
strategies still on the router = `OK ... unchanged since the last download` and its checked
strategies are kept (`catalog-src/<id>.sig`). A single file is compared by its ETag /
Last-Modified, the archived copy by its md5. `catalog.sh update force` downloads everything.
When GitHub cannot be reached (curl: no name, no connection, timeout, TLS failure) the first
GitHub source says so and the others are not tried; their strategies of the last download stay.

Full profiles are taken apart: filters, hostlists and global options are
dropped, the protocol comes from `--filter-l7/-tcp/-udp`, and a `circular`
profile becomes one strategy per `strategy=N` (circular only calls those
instances; the rotation itself cannot be measured as one strategy).

Every strategy is checked; the reason of every rejection is kept in
`/etc/zapret2-luci/catalog-ext.rejected`:

* blockcheck2 writes 15 of its strategies with Lua code
  (`--lua-desync=luaexec:code=desync.X=tls_mod(B,'M',desync.reasm_data)`,
  `--lua-init=N=tls_mod(N,'M')`); these two forms are rewritten first as the
  plugin's own instance `z2l_tls_mod:blob=B:mods=M:to=X[:reasm]` (Lua in
  `/usr/share/zapret2-luci/z2l.lua`, used from its copy in
  `/etc/zapret2-luci/lua`), the `--lua-init` one under a name of its own
  instead of changing blob N for every profile. Autotune and *Apply* do the
  same, so these strategies are measured and applied, not skipped;
* only strategy options (`--payload --lua-desync --in-range --out-range`) —
  any other `--lua-init` (arbitrary code, blockcheckw has it) and profile
  options are rejected; at least one instance whose payload filter matches
  the protocol;
* every function is a desync function of the installed stock Lua (or
  `z2l_tls_mod`) and fits the protocol — rejected: functions of the other
  projects (`z2k_*`, `tls_multisplit_sni`, `hostfakesplit_multi`, ...), any
  other `luaexec` code, debug
  functions, `drop` with nothing sent before it, orchestrators, phase-zero
  techniques (`syndata`, `synack`, `wsize/wssize`, `oob`), functions of the
  wrong protocol, `pass` alone; `fool=` must name a stock function;
* every blob a function reads (`blob= pattern= seqovl_pattern= fallback=`,
  `seqovl=#name` = its length) is built in, inline hex, made by
  `tls_client_hello_clone` or `z2l_tls_mod`, or declared by the
  source with a file that exists (stock `/opt/zapret2/files/fake` first, else
  downloaded from the source, at most 16 KB). The INI catalogs reference
  `blob=tls_google` without declaring it (the declaration is in the presets) —
  an undeclared blob makes nfqws2 raise a Lua error on every packet. Imported blobs are renamed `ext_<name>` (blob names
  are Lua globals) and kept in `/etc/zapret2-luci/blobs`. Declarations are
  kept in line by themselves (`decl_fix`, on *Apply*, in Autotune and before
  every apply through `safe-apply.sh`, also of a hand-edited `NFQWS2_OPT`): a
  blob a strategy names gets `--blob=` on the first line when there is a file
  for it (`ext_<name>` of the catalogs, or a stock
  `/opt/zapret2/files/fake/<name>.bin`), such a declaration goes again once
  no strategy names it, and `z2l_*` instances get the `--lua-init=` of the
  plugin Lua; the user's own other declarations are never touched;
* markers, numbers and TTLs are well formed (`ip_ttl=-1,3-20` and z2k's
  `repeats=2-6` raise a Lua error on every packet in stock nfqws2);
* the rest is started by the real nfqws2 (`check-opt.sh`, groups of 200, a
  failing group entry by entry).

Duplicates, also of the plugin catalog, are dropped; a failing source keeps its
previous result; files change only when their content does; blob files are
removed once neither the catalog nor the config refers to them.

The package ships a snapshot made by the same script
(`contrib/fetch-catalog-sources.py` + `contrib/make-catalog-snapshot.sh`):
`/usr/share/zapret2-luci/catalog-ext.txt.gz` + `blobs/`. It is used while
nothing has been downloaded; applying one of its strategies copies the blob to
`/etc/zapret2-luci/blobs`, so the config never depends on a file a later
package drops.

The plugin catalog also holds techniques found in the zapret2 code that
blockcheck2 never scans: the ClientHello as two IP fragments (`ipfrag` is a send
option of every function, with `ipfrag_disorder`), a fooled RST before it
(`rst`), fakes that are the real ClientHello cloned with another or no SNI
(`tls_client_hello_clone`), the real ClientHello sent late by a timer
(`send:delay` + `drop`), and the nfqws1 segment order (`multidisorder_legacy`).
The test suite runs every one of them through a real test nfqws2.

The QUIC profile needs a curl with HTTP/3 on the router (downloaded by the package itself, see below); without it the profile
is skipped. A curl built with mbedTLS 2.x (OpenWrt 23.05) has no TLS 1.3; the
candidates are then measured with TLS 1.2 and the log says so.

The *Blockcheck* page has a *Parallel instances* setting (default 1): more
means one blockcheck2 per domain, several at once (`bc_run_parallel` in
`comfunc.sh`), faster but exposed to the same rate limits.
blockcheck2 only intercepts the addresses of its own domain with its own nft
table and queue, and domains sharing an address+protocol are never run
together, so results cannot mix. Each instance logs separately; the main log
shows the lines prefixed with `[domain]` and ends with a merged SUMMARY and a
COMMON computed over all domains.

## Health check, devices, voice, scheduled check, removal

**Like a browser.** curl on a router (mbedTLS) sends a small ClientHello in one
packet; Chrome and Firefox send about 1.8 KB with a post-quantum key share
(X25519MLKEM768), which takes two packets and looks different to a DPI - the
usual reason a strategy "works in the test and not in the browser". The
strategies that reach the final checks (alone, full loads) also get a
ClientHello shaped like Chrome's sent to every domain (`autotune.sh` `ch_hex`,
sent with busybox `nc` under its own group id so that nft tells it apart);
a reply of the server means the DPI let it through. Column "Like a browser",
note `#browser|profile|answered|domains|strategy`; a strategy that fails it is
ranked below the ones that pass and is not recommended.

**Health check** (Strategy tools → Diagnostics, `diag.sh health`): the service
and its firewall table, flow offloading of the firewall (fix: off there,
`FLOWOFFLOAD=software|hardware` in zapret2), vendor acceleration that takes
connections away from netfilter (MediaTek HNAT, Shortcut-FE, NSS ECM), IPv6 in
use while `DISABLE_IPV6=1`, memory against the size of the host lists, DNS
spoofing by the provider (plain 8.8.8.8 vs DoH, and whether the router passes
the spoofed answers on), sites blocked by IP address, another DPI bypass
running, a wrong clock, and - with Podkop running and answering the DNS of the router (its
own name `fakeip.podkop.fyi` gets a fake address) - names of Podkop's hand-made list that get their real
addresses, that is a list Podkop did not take at its last start (fix: restart Podkop). Findings are `@level|code|fix|values`; the texts are in
`diagnost.js` (translatable). A fix runs only from its button
(`diag.sh fix start|restart|offload|ipv6|pin|kmod|podkop`).

**Anonymous diagnostic export** downloads the latest saved results for health,
sites, DNS, YouTube and TCP checks, together with a CPU, memory, connection and
nfqws2 resource snapshot. The JSON keeps check timestamps and finding codes. It
does not include raw logs, domain names, addresses, MAC addresses or keys.

**GL.iNet firmware** is recognised (`/etc/glversion`, `gl_*` services): the
findings name the GL panel settings, and a firewall table removed by the
firmware's own reloads is reported with a restart as the fix. Nothing in the
plugin depends on it: on stock OpenWrt these lines simply do not appear.

**Encrypted DNS on stock OpenWrt** is a separate action in the strategy
diagnostics. The tools package carries `dns-resolvers.tsv` with DoH and DoT
endpoints and bootstrap addresses. DoH candidates are tested with a DNS wire
query over HTTPS. Setup then installs and starts `https-dns-proxy` or Stubby,
checks DNS answers through the selected local listener and dnsmasq, and accepts
the change only when both checks succeed. DoT is checked with real DNS queries
through Stubby, including its TLS certificate validation. In automatic mode it
tests three queries per candidate in batches of three. DoT probes use stunnel in inetd mode.
The minimum is two valid responses, ranked by success count then average time.
A minute cron tick checks the configured interval, the local listener and the dnsmasq route.
The private plan and original settings live in /etc/zapret2-luci/encrypted-dns.plan and
encrypted-dns.original. Manual URLs may contain private profile IDs. Live checks,
failure counts, measurement results and switch history live in RAM. The packaged `https-dns-proxy` exits at
startup with only one configured bootstrap resolver, so setup adds a second
public fallback when only one address was supplied.
A provider selection tests just that provider and protocol. Manual DoH accepts a full
HTTPS URL and an optional bootstrap DNS server for the hostname lookup. Manual DoT takes
the TLS authentication name and the IPv4 or IPv6 address that Stubby will connect to.
An unsuccessful setup restores the previous configuration. The dialog is available from
Diagnostics and the DNS spoofing warning. GL.iNet firmware provides its own encrypted DNS
controls. [Manual setup examples](../README.md#manual-doh-and-dot-setup)

On GL.iNet, the explicit **Diagnostics → DNS check** reads the provider files in
`/etc/dnsproxy/provider/`. It samples one standard or unfiltered profile per provider
when available, including both supported transports and the first IPv4 address.
Older firmware uses Stubby and a subset of public DoH entries in the DNSCrypt catalog.
Private DNSProxy configuration and custom profile URLs are outside this check.

The check sends an A query for example.com and up to two names from the check,
preferring names with suspicious or missing answers. It skips proxy addresses and
common local suffixes. When there is no eligible name it adds youtube.com. Up to four
profiles run concurrently. TLS certificate verification, a matching question and a
usable public IPv4 answer are required. At least two answers must pass. More successful
answers win, followed by lower mean response time. A successful TLS handshake alone
does not qualify. Only a manual DNS check performs this benchmark. Automated strategy
selection does not change GL.iNet settings or run these extra queries.

**Devices** (Settings → Devices, `devices.sh`): `DEV_EXCLUDE` - devices zapret2
leaves alone, `DEV_GROUP` - devices with their own strategy (their connections
carry the mark `0x04000000`; a profile with `--filter-mark=0x04000000/0x04000000`
serves only them, "Add profiles for these devices" puts a TLS and a QUIC one in
front of the others). Both lists offer the devices the router knows
(`devices.sh hosts`: DHCP leases, static leases, the hosts files and the
neighbour table of both families, WAN side left out) by name with their IPv4,
IPv6 and MAC addresses; a picked device is kept as its MAC, which covers its
IPv4 and every IPv6 address. Pick
phones from the list: they use a private MAC per Wi-Fi network, not the one their
settings show. Typed entries can be IPv4/IPv6 addresses, subnets or MAC addresses
(`aa:bb:..` or `AA-BB-..` as Windows shows them). The rules are an nft table of their own (`inet zapret2_luci_dev`,
hook forward): neither zapret2 nor the firmware's firewall is changed; it is
rebuilt on every apply and on `ifup` (hotplug). Autotune lists such profiles
among "your own profiles" and measures them without the mark filter.

`devices.sh pause <entry> <minutes>` / `resume <entry>` (Settings → Devices,
"Leave a device alone for a while"): the device is excluded at once, for 1 to
1440 minutes, and taken back by itself; kept in /tmp, nothing saved - a test
of "is it the bypass?" without switching zapret2 off for the household.

**YouTube check** (Diagnostics, `diag.sh youtube [servers]`): asks YouTube which
video servers it gives this address (its player service and `report_mapping`)
and tries each through zapret2 and without it, under its own name and under a
name nobody blocks: blocked by name (a strategy opens it), filtered by address
(opens only now and then with any strategy; each failure costs a player about
5 s) or the provider's cache (a video not in it: no answer within 5 s, the
server). The Google-owned servers it finds are also asked by the scheduled
check; its page shows per day how many connections to them got through.
Before that it checks the other hosts of a YouTube session the same way (the
site, youtu.be, thumbnails, channel pictures, fonts, ads, sign-in,
redirector.googlevideo.com, the API hosts of the apps): opens through zapret2,
and without it open / blocked by name / filtered by address. A host whose router
DNS answer is a stand-in address of a proxy on the router (198.18.0.0/15, e.g.
Podkop's fake-IP) is only named: its traffic does not go through zapret2.

**Do not use the provider's YouTube cache** (Diagnostics, `diag.sh skipcache
on|off|status`, experimental): YouTube sends a player to the provider's cache
first; for a video the cache lacks it gave no answer for 5-12 s or an HTTP 503 at
one provider. The switch refuses the devices' TCP/UDP 443 to the /24s of
the cache servers the YouTube check found (own nft table, forward hook, no
restart), so the player goes to Google at once; the page shows how many
connections were refused. Put back after a boot by the hotplug hook.
*Measured during the scans*: every YouTube check, and every Autotune / Strategy
catalogs / Blockcheck run with YouTube names, asks for the first 64 KB of 4 videos
at the provider's cache - the host YouTube's player service gives first - and AT
THE SAME TIME at Google's next server of the same URL (`diag.sh skipcache measure
[switch]`; zapret2 must be running). The page shows the
last measuring; it switches nothing.

**Quick end of cut handshakes** (Diagnostics, `diag.sh fastfail on|off|status`,
experimental): one more nfqws2 (a custom.d script) that gets only the packets of
the filtered Google video servers and resets a handshake whose ClientHello the
server acknowledged and left without an answer for 1.5 s; reports when the
firmware takes the answers past it ("blind"); refuses to start other custom.d
scripts that sit switched off.

**The cache switch per device** (`diag.sh skipcache mode <MAC|IPv4|others>
on|off|auto|default`; the watcher: `diag.sh fastfail mode <entry> off|default`): a table on the page - every device the router
knows, with *Switch on* / *Switch off* / *Automatic mode* (and *As the others* once
it has a mode of its own) - and *All other devices*: automatic (the default: every
device is decided by its own traffic), on or off. Nothing restarts on a change; a
task once a minute (`diag.sh tick`) reads counters only and rebuilds when a device
joins. **The cache switch** counts per device from its own packets (`ether saddr`
/ `ip saddr`, forward hook, chain `luci_sccount`): new TCP / QUIC connections to
the cache, cache connections that carried data (their 10th packet), the same for
Google's video servers (the /24s the checks found), refusals. Automatic starts with
the cache refused; a device that, after 6 refusals, has not opened one connection
to Google's servers (it keeps knocking at the cache - the app does that
while the web player moves on) gets the cache, with the reason. No cache server
known: the task asks YouTube for them itself, once an hour at most. **The watcher** watches every device that is not excluded - a table of its own (`inet
zapret2_luci_ffdev`) marks their connections to the watched networks with
0x00400000 in the ct mark, one counted rule per device, and its queue rule takes
only marked ones; fastfail.lua counts per device address (`/tmp/zapret2-fastfail.dev`:
watched, answered, reset, came back within 3 s, recovered).
A new SYN-ACK for the same client and destination consumes one pending reset.
Recovery requires the first response on that new connection within 10 seconds
of the reset. Older parallel connections cannot claim it. This is a correlation,
not proof that the application retried the same request.

**The watcher's own mode.** The watcher follows the mode of "*"
(`diag.sh fastfail master auto|on|off`, the page's Auto / On / Off): automatic
(the default) starts it by the minute task as soon as filtered video servers are
known and nothing is against it (one zapret2 restart), not while a strategy
selection runs, not again for a day after a failed start, and switches it off for
a week when it finds itself blind; off stops it. What keeps it from running is
looked at once an hour, the networks file is written only on a change. The minute
task runs only while one of the switches has work. The Diagnostics page: a line
with the load of the router (`diag.sh load`: one second of /proc, per nfqws2 its
memory and CPU), the checks as one row of buttons (what each does: tooltips and
one fold), the findings with what needs attention first (the rest folded), the log
folded. The decisions with their numbers go to the router's log (logread).

**The watcher's copies follow the package.** A running watcher runs copies (the
Lua where nfqws2 reads it, the custom.d script). `diag.sh fastfail refresh` (the postinst, and the
minute tick as a safety net) copies them again when they differ from the originals and restarts zapret2
once; equal copies change nothing.

**Quiet pages.** Service: the state on top (service,
autorun, version, a newer release), the technical rows under *Details*, one block of
controls (service, autorun, upgrade), saved configs, the rare and destructive jobs
under *Maintenance* (debug log, reset, remove; opened while the debug log is on).
Strategy catalogs: how the strategies are checked is folded; Blockcheck: how each
method works is the tooltip of *Method*; the logs of every tool are folded; Settings:
the long explanations (ports, devices, external lists, custom.d switches) are
tooltips or a fold; Log Viewer: an empty page says how to switch the log on. One
helper for the (i) mark and one for a fold (`tools.tip`, `tools.fold`).

**What you do not see is not read from the router.** A folded log, a tab not
shown and a browser tab in the background ask the router nothing; opening the fold
or picking the tab reads it at once. Service reads the installed packages once per
page instead of every 2 s; Log Viewer reads only the log of the tab shown.

**The two YouTube switches.** *Provider's cache*: Auto (the default) tests every
device with the cache refused - a device that goes to Google's servers stays without
the cache, one that knocks at it 6 times and never goes to Google gets it back (once a
minute); On / Off for every device; a mode per device by hand. *Quick end of cut
handshakes*: on or off for every device, a device can be excluded; only its blind safety switches it.

**Working addresses.** When the provider blocks the address DNS gives for a name
(an API name at an address that is dead under any name, while other addresses of the
service answer), the router finds another address of the same
service that answers through zapret2 with the real name and certificate, and its dnsmasq
gives that one for the exact name (a hosts file in /tmp/hosts, HUP on change). The
names come from the checks (YouTube, sites, the check before a selection) and by hand
(Diagnostics, *Blocked addresses*); each is checked again every 30 minutes, a pin that
stops working is replaced or dropped. googlevideo names are never pinned. A device with
its own DNS (Private DNS, DoH in the browser) does not see the pins.

**The small window of the quick end.** The provider's filter of Google's own video
servers tells TLS by the first bytes of the server's answer and reads them only within the
receive window the client announced. The watcher also takes a device's first packets to
those servers: the SYN loses the window scale option and the window is 2 bytes until the
server's first data.
Price: no window scaling for that connection, at most 64 KB in flight (~11 Mbit/s at 50 ms).
The first 40 connections alternate with and without it; it stays only when it helped (the
page shows the numbers, *Test the small window again* repeats the test).

**YouTube TCP window (r220)**. The watcher tags each eligible connection in conntrack.
The separate `ff_window` instance calls the stock `wssize` or `wssize_fixer` function with
`wsize=2:scale=6`. This keeps the stock cutoff local to the window function. The fixer
needs the outgoing packets after the handshake. The queue therefore includes packets
past the sixth during comparison and while the fixer is selected. Flow offloading
disables this comparison.

Auto starts after a positive small-window verdict. Only clients offering a shift above
six contribute to the comparison. The watcher measures acknowledged bytes over eight
seconds, ignoring transfers below 128 KiB. After at least ten samples per arm the
fixer wins if it gains at least 25% on average and loses at most 15 percentage points
of reply rate. The saved verdict in `fastfail.ws109` is separate from the previous
scaling experiment. `diag.sh fastfail method auto|wssize|wssize_fixer|off` controls the
override stored in `fastfail.method`. Off disables scaling independently of the simple window. A forced scaling method takes priority on the same SYN. With the simple window disabled, scaleonly skips any legacy rewrite when scaling is unavailable. The cut switch gates only the TLS timer. SYN timers remain independent. A full Lite setup returns to Auto.

**YouTube page**: the cache switch and the quick end
with its small window, per device. The YouTube check that finds their servers stays on Diagnostics.

**Every video server**: the YouTube check asks YouTube about a dozen videos (the two fixed
ones and those it offers next), so it learns every cluster this address is given, and lists each
one with all its servers and addresses (rr1, rr2, ... up to the first name that has no address).
It still checks six servers, but takes the first server of every cluster first. Every server of
the provider's cache is kept for the cache switch, so a second cache cluster is covered too.

**The cache switch tells the servers by name.** Counted only by the /24 of the servers the YouTube check found, a
device that moved to another cluster of Google would look as if it had not moved. So, as a part of the cache switch
(no switch of its own): while the cache switch is in use, dnsmasq (with nftset) puts the address of every
*.googlevideo.com a device asks for into a set, Google's published networks (`google-nets4.txt`) tell Google's
servers from caches, connections get the marks 0x00200000 / 0x00100000, and the cache switch counts and refuses by
them as well as by its networks. dnsmasq restarts once when it starts and once when the cache switch is switched
off for everybody. Without nftset in dnsmasq it counts by the networks of the YouTube check alone and the YouTube page says so.

**The names of the cache are not resolved.** In a real player a
refused connection is not a quick failure. By address it takes 1.0 s (Windows repeats the SYN twice after a
reset), by name 4.0 s (the browser tries QUIC first and waits out the rejected UDP); the player goes back to the
cache every 20-60 s and at every seek, so a seek stalls 4.5-5.1 s. With the request failing at once the same
seek stalls 0.7-0.9 s and the player asks the cache a third as often. So while every device is without the
cache, the drop-in of the by-name listing also carries `bogus-nxdomain=<cache network>` for every network of
`skipcache.nets`: dnsmasq answers "no such name" for a name whose address lies there, Google's servers are not
touched. It cannot be done per device, so one device with the cache (set by hand or given back by the automatic
test) takes the lines out for everybody; the refusal by address stays underneath for devices with a DNS of their
own. The router's own checks ask DoH for a hidden cache name (`yt_ips`). `diag.sh skipcache hide on|off`
switches it (`auto` = the default; row *Hide the names of the cache* on the YouTube page); status line `hide|on|off|mixed|via6|cannot|refused|wait|noalt|pending`. *Auto* hides the names only while it is proven that a player has somewhere else to go (a player that has no other server does not load the video): video came to a device from Google's servers within the last 7 days (`skipcache.alt` = `<time> <sum>`, renewed when the sum of Google connections with data changes) and no device knocked at the refused cache since the last change without also going to Google's servers (`pending`); such a device gets the names back at once and the cache switch decides for it as before.

*YouTube speed-up* (`diag.sh fastfail self on|off`, marker `/etc/zapret2-luci/fastfail.self`): in *Auto* the router owns five
functions - the cache for a stuck player, hiding the names of the cache (set to `auto`), the quick end of cut handshakes, the small window and the quick end of a silent
connection. It switches them on, each keeps its own measurement (A/B of the small window and of window scaling, the
self-off of the silent-connection refusal, the blind check of the watcher), a small window that did not help is tested
again a week later. A step that restarts zapret2 (the watcher's start or stop, dropping window scaling, the re-test) is
done between 04:00 and 05:00, once a night; within 30 minutes after *Auto* is chosen it is done at once. The page shows
the five functions as rows of their own, each with Auto / On / Off, no group switch and no fold: `diag.sh fastfail item open|hide|watcher|win|syn auto|on|off`
puts one function by hand (`/etc/zapret2-luci/fastfail.hand`, one name a line; the router leaves it alone, the others stay automatic) or gives it back.
`fastfail self on` clears the list, `fastfail self off` (marker `fastfail.byhand`) is by hand for all; `item` on such a router turns that into
automatic with every function in the list.
An update of the watcher's files (postinst, the minute step) restarts zapret2; when that restart is refused the reason is kept
(`/tmp/zapret2.d/ff.stale` "tries|nfqws2 pids|time|why", status `stale|...`, the router's log), it is tried again a minute later (5 times, then hourly)
and dropped when nfqws2 runs under other pids. Counters without the seventh number (written by older watcher code) mark the running watcher as old the same way.
Measured gain, from the router's own counters: the quick end of cut handshakes stops ending them for the run
after 20 ended handshakes with no repeat that got an answer (`fastfail.lua` `FFW.cutoff`, 7th field of
`/tmp/zapret2-fastfail.stat`); the cache for a stuck player is switched off when it was opened 3 times and no connection
of such a device carried data from the cache for 10 minutes (rule `open|od`, verdict `/etc/zapret2-luci/skipcache.openv`,
status `open|nogain|<time>|<opened>|<data>`, tested again a week later; Automatic only); hiding the names of the cache
is preceded by a measurement with the names resolved (`/etc/zapret2-luci/skipcache.gain` = `m|g|n|<time>|..`, status
lines `gain|...` and `hide|measure|nogain`): the refusals of the cache over 30 video connections (Google connections
with data) and at least an hour - 6 or more = hidden for a week, fewer = not hidden, then measured again. The stall of
the player itself is not seen by the router: a refusal is counted as 1-4 s.
Default: automatic (the marker of *By hand* is `/etc/zapret2-luci/fastfail.byhand`; the first minute step sets the switches, a restart it needs waits for the night); status line `self|on|<pend>|<night>[|<names set by hand>]` or `self|off`. *YouTube* and *Diagnostics* are pages of their own in the menu, right of *Strategy tools*; the test of methods for the address-filtered servers is on *Diagnostics*.

**The cache over IPv6**. A refused cache has a worse fault than its delay: after a long pause (and on long
videos) the player leaves its one fallback to Google, asks the cache again and never falls back a second time - it
stalls for good; a network error or HTTP 400 does not move it, only HTTP 403 or a redirect issued by the server does.
The cache servers have IPv6 addresses, and a request that reaches the cache from an address other than `ip=` of the
player link gets a SABR redirect (a freshly signed link to a Google node) instead of data; the player keeps that node
and does not return to the cache. So with IPv6 on WAN and the ucode socket module (OpenWrt 24.10+) the cache is not
refused: `cache6.uc` is a TCP relay (one process, bytes only, TLS untouched) and the cache table redirects a refused
device's TCP 443 to a cache server to the relay port of that server (`luci_scnat`, nat prerouting), which goes on
to the same server over IPv6. The map `v4 v6` is `/etc/zapret2-luci/cache6.map` (AAAA of the names the YouTube check
found, kept when `generate_204` answers over IPv6; rebuilt hourly). Cache addresses without a relay and QUIC are
refused as before; while the relay works the names are not hidden. `diag.sh skipcache via6 on|off|again`; status
`via6|on|servers|accepted|connected|failed`, `nowan6`, `nosock`, `nocache6`, `off`.
Servers the YouTube check did not find are learned from the devices: while the relay runs, TCP 443 to a cache
address that has no relay port and is not known to lack IPv6 (set `c6no`, `/tmp/zapret2.d/c6.no6`) is redirected to the
relay's learn port 18499 (4 a minute at most, the rest is refused and counted as before). The relay reads the server
name of the ClientHello, closes the connection and writes `rrN---sn-...googlevideo.com` to `/tmp/zapret2.d/c6.learn`;
the minute step lists the servers of that cluster (inside the cache networks only), keeps them in
`/etc/zapret2-luci/cache6.names` and rebuilds the map at once.

**The cache for a stuck player** (where the cache is only refused: no IPv6, or a cache server without an
IPv6 address). On IPv4 nothing but the cache's own data moves a player that went back to the cache: a network
error leaves it spinning, a readable HTTP 400 ends in the fatal "playback ID" error after about 70 s. So the cache
table watches for it: `gact` holds a device that got video data from a Google server in the last 45 s (by the
by-name mark or the networks of the YouTube check); a device's first refused SYN to the cache puts it into `sca`
(15 s) and `scb` (90 s); a later SYN while it is in `scb`, no longer in `sca` and not in `gact` adds it to `scopen`
and is accepted. A device in `scopen` keeps the cache: the set is carried over a rebuild of the table, saved to `/etc/zapret2-luci/skipcache.opened` by the minute step and put back after a reboot; an entry ends after 7 days without a visit to the cache. A player that
fell back to Google keeps getting data, so its probes of the cache open nothing. It needs the video servers by
name. `diag.sh skipcache open on|off`; status `open|on|devices now|times`, `off`, `noname`.

**Dual stack**. Google maps a client to a cache by its IPv4 and by its IPv6 address separately: a device
that talks to YouTube over IPv6 gets links with `ip=<IPv6>` and a cache of the provider as the primary host over
IPv6. The relay therefore works both ways: every cache server of `cache6.map` has two ports, 185xx (IPv4 in, on to
the server over IPv6) and 186xx (IPv6 in, on over IPv4), and `luci_scnat` redirects a refused device's TCP 443 to
the cache in either family; the cache always sees the other family than the link names. The /64 of every cache
IPv6 address is the set `cache6`: QUIC and TCP to other addresses of it are refused for refused devices. IPv6 rules
match devices by MAC (an entry given as an IPv4 address has none).

**Range lab** (Diagnostics, started by hand). Google's video servers that the provider filters by address
answer or not depending on the pair (source port, server), so a method is judged only on the same pairs. The lab
runs from the router, apart from the running zapret2 (one test nfqws2, queue 41000, local ports 42000-42099): the
strategy in use on 10 pairs, then every pair that failed again from up to 3 other source ports (port + 11, + 22,
+ 33; SYN wait 1 s; result `#labredial|pairs|1st|2nd|3rd|none`), then every line of `lab-strategies.txt` (empty:
handshake-time fakes and SYN shapes open no failed pair) on the pairs that failed plus
one that worked, and the strategy in use once more, 3 s between connections. About 30 connections in about
3 minutes; two unanswered SYNs in a round make it wait 45 s. It changes nothing. `autotune.sh lab start|status [lines]|abort`; the log is `/tmp/zapret2.d/diag.log`, the
result lines `#lab|...`, `#labbad|method|opened|failed pairs`, `#labend|done|nobad` are in `/tmp/zapret2.d/lab.res`.

**Quick end of a silent connection** (switch on the YouTube page, off by default; `diag.sh fastfail syn on|off`
restarts zapret2 when the watcher runs). In a real player about 8 % of the requests to the filtered
servers get no answer at all and the player waits 5.4 s before it repeats on a new connection. With the switch file
`/etc/zapret2-luci/fastfail.synon` the watcher gets `:syn=350:synnets=<fastfail.nets>`: a device SYN to these
networks that sees no SYN-ACK within 350 ms is answered to the device with RST+ACK, and every repeat of that SYN at
once. It needs 3 SYN-ACKs seen first (a blind watcher refuses nothing) and switches itself off for the run after 20
refusals with no data after any of them. `/tmp/zapret2-fastfail.syn` = "refused recovered selfoff" (recovered =
data came to the device within 4 s after a refusal); `fastfail status` prints `synsw|on|off` and `syn|...`.

**Pairs counter** (no switch, changes no traffic). While filtered networks are known (`fastfail.nets`) the
minute step keeps table `inet zapret2_luci_pairs`: every SYN to them after NAT (postrouting, `srcnat + 10`) is
counted in set `syn` by (source port, server), every SYN-ACK from them (prerouting, `raw - 10`) in set `ans`;
elements live a day. `diag.sh pairs status` prints `pairs|since|pairs|answered|never answered|mixed|SYNs|SYNs to
the never answered` (mixed = answered, but 2 or more SYNs above the answers); `pairs list` the elements, `pairs
clean` removes the table. The line is part of `fastfail status`, of the hourly "minute step" log line and of the
lab fold on Diagnostics.

**Mode of each device** (Settings → Devices): the devices that have a mode of their own are listed; pick a
device (or *another address...*) and *Set up* opens it: *its own strategy*, *without bypass* or *like the others*.
An own strategy is set per profile - Google, general TLS, QUIC (the ones NFQWS2_OPT has), each of them optional:
the switch next to the mode picks the run (*Autotune* or *Strategy catalogs*; *Blockcheck* when it found something),
then the profile and the strategy itself (only what that run opened something with for that very profile: the ones
that passed the final checks first, then the ones that opened every attempt, then faster), or *like the others*. It
lands in a text box where it can be changed; *Insert...* adds templates and *Check* runs nfqws2 with it (actions
only). *What the device gets* shows the profiles made for it (`devices.sh preview`): a copy of each chosen
profile's filters with the device's mark and the strategy, put in front of that profile; a profile left *like the
others* is not copied. Kept as `<entry>|google=<s>;tls=<s>;quic=<s>` in DEV_STRAT (a TLS-only one as
`<entry>|<s>`); 4 different sets at most.
Its TLS connections to the same sites as everybody else's get that strategy; the
profiles exist only in the config zapret2 reads, NFQWS2_OPT does not show them. Up to 4
different strategies (a mark each), any number of devices per strategy. Applied at once: a new
strategy is checked by nfqws2 first. An older "devices with their own strategy" group is taken
over on install (each device keeps the strategy of its profile).

**More on the YouTube page.** *Small window* has its own On/Off switch (Off = never used, the
connections to the filtered servers keep their full speed). *YouTube check after a restart*:
a minute after zapret2 starts the router runs the YouTube check by itself, once a day at most
and only when no selection or other check runs; its findings are shown on Diagnostics. The
counts the automatic cache decides by survive every rebuild of its table (a device joins,
an interface comes up, an upgrade, a boot), and a table that went missing is put back within
a minute. The *blocked addresses* of YouTube are listed on the YouTube page, the other names
on Diagnostics (one list, one switch). Video servers (googlevideo) are never pinned:
another server of the cluster sends the player back to the server named in the URL.

**Voice and games** (Settings → custom.d): the upstream custom.d examples
people need most as switches - STUN (calls), Discord voice, QUIC on any port,
WireGuard handshakes (`customd.sh preset on|off <name>`).

**Scheduled check** (Diagnostics, `diag.sh watch`, cron marker
`zapret2-luci-watch`): the watched sites are checked through the running
zapret2, a failure is re-checked once, the result is kept in
`/tmp/zapret2.d/watch.state` and a line goes to `/etc/zapret2-luci/watch.log`
only when the set of failing sites changes. Nothing is switched by itself; the
Service page shows the last result.

**Removal** (Service → Remove…, `uninstall.sh`): stops zapret2, removes it
(the package when it came as one, else `/opt/zapret2` with its init script and
hotplug link) and the packages of this application; the settings are kept
(host lists saved to `/etc/zapret2-luci/ipset.saved.tar.gz`) unless "also
remove the settings" is ticked.

**Russian interface**: `/usr/lib/lua/luci/i18n/zapret2.ru.lmo` is part of the
package (source `contrib/i18n/zapret2.ru.po`, `contrib/make-i18n.sh`); it is
used when LuCI itself is switched to Russian (`luci-i18n-base-ru`).

**.apk and .ipk are the same thing**: `contrib/test/compare-pkgs.sh` (part of
`build-and-test.sh`) compares names, version, every file with its mode,
dependencies, provides and the install/remove scripts. The SDK build does not
minify the views.

## What the pages may do on the router

The ACL of the application (`/usr/share/rpcd/acl.d/luci-app-zapret2*.json`) lets its pages run only the helper
scripts in `/usr/libexec/zapret2-luci/` and the zapret2 init script. System tools are not on the list: what a page
needs from the system (the process list, the installed packages, the debug logs, saving a host list or a custom.d
script) is a fixed action of `ui-helper.sh`, which checks its paths - `/tmp/zapret2*` for scratch files, files
directly in `/opt/zapret2/ipset` and `init.d/openwrt/custom.d` for edits. Text typed into an editor reaches the
router as an argument of that script, never as part of a shell command.

## Applying settings safely

A change the router can make by itself - a strategy from a tool page, the
profiles for the marked devices, the debug log switch - is one call:
`autotune.sh apply`, `devices.sh profile apply`, `safe-apply.sh debug`, all of
them through `safe-apply.sh opt <file>`: UCI gets the new `NFQWS2_OPT`, nfqws2
checks the resulting config, a running zapret2 restarts with it (`reload`), and
when the check fails UCI is put back. Only the settings form still goes through
the LuCI apply (which reloads the page) with the service action run by the
reloaded page.

`NFQWS2_OPT` is read by one parser (`$OPT_AWK` in comfunc.sh) and checked before
every apply for its profile layout: every profile but the last ends with
`--new` (`RESULT: FAIL new`, with the place named).

Every *Save & Apply*, *Start* and *Restart* goes through `safe-apply.sh`.
A change of the settings committed in LuCI by any way (the Settings page, the
*Unsaved changes* apply of the header on any page, `ubus call uci commit`) is
applied by the router itself: `/etc/init.d/zapret2-luci` runs nothing but a procd
reload trigger on the UCI config `zapret2`, which calls `safe-apply.sh apply 0
auto` - a running zapret2 restarts only when its config really changed, so the
page applying the same change too, or a commit that changed nothing zapret2
reads, restarts nothing (one apply at a time, a lock). A plain `uci commit` in a
shell sends no event: run `safe-apply.sh apply 0 auto` after it. Each apply:

1. the new `/opt/zapret2/config` is built from UCI into a candidate file
   (`sync_config.sh -o`), the live config is not touched yet;
2. `check-opt.sh` builds the nfqws2 command line exactly like the init script
   (`<HOSTLIST>` expansion, `--user`, `--fwmark`, the standard Lua files) and runs
   `nfqws2 --dry-run` (options, list/blob files) and `nfqws2 --intercept=0`
   (Lua init, every `--lua-desync` function must exist). NFQUEUE is never opened,
   so the running service is unaffected. A failure rejects the apply and the
   service keeps the previous settings;
3. when the effective config changed, the config in use goes to the history
   `/etc/zapret2-luci/history` (the newest five, they survive a reboot);
4. the config is written and the service restarted, at once, without a
   confirmation window. *Service → Roll back the config* (`safe-apply.sh
   rollback`) restores the newest saved config (and imports it into UCI),
   restarts a running service and drops that entry: every click goes one apply
   further back. Up to five configs can also be kept by name
   (`safe-apply.sh save <name>` / `saved` / `restore <id>` / `delete <id>`,
   /etc/zapret2-luci/saved): a restore is checked by nfqws2 first and the
   config it replaces goes to the history. `safe-apply.sh apply <seconds>`
   still offers the timed automatic rollback for scripts.

The strategy editor (*Settings → NFQWS2 options → Edit*) shows the profiles of
the text live, inserts templates for filters, actions, fooling and markers
(including `--filter-mark` and `--filter-ssid-neg` of nfqws2 1.0.5) and has a
*Check* button that runs the same `check-opt.sh` on the unsaved text.

## Updating

**zapret2 is updated from its upstream releases:**
<https://github.com/bol-van/zapret2/releases>. This LuCI application is never
replaced by that updater; it has its own update ("Updating the plugin itself"
below).

Both entry points drive `update-pkg.sh`, which asks the GitHub API for the
latest release, downloads its `zapret2-<tag>-openwrt-embedded.tar.gz` and
unpacks it over `/opt/zapret2`.

**Manual** — *Service → zapret2 update → Upgrade…*: check, then install.
The output of the background task is streamed into the dialog.

**Scheduled** — *Service → zapret2 update*, the On | Off switch (`autoupdate.sh on|off|status`): a cron entry
(marker `zapret2-luci-autoupdate`, every day at 05:00 unless UCI `AUTOUPDATE_SCHEDULE` / `AUTOUPDATE_CRONTAB` say
otherwise) runs `autoupdate.sh`. It installs only when the check reports `RESULT: (L)` (an installed version
older than the published one) and writes to `/tmp/zapret2.d/autoupdate.log`, readable from the *Auto update log*
button. It is off by default.

### Updating the plugin itself

`selfupdate.sh` (core package) updates the LuCI application from the releases of this repository; zapret2 is
not touched or restarted by it.

- `status` - installed version and packages, `auto|on|off|HH:MM`, the running job, the last check and result,
  the release to go back to (`prev`), the release the nightly run leaves alone (`skip`).
- `check` - asks GitHub for the latest release (`/releases/latest`), nothing else.
- `start [tag]` / `run [tag]` - install the latest release or the named one (`v<version>-r<N>`, also an older
  one), detached or in the foreground. `auto` - what cron runs.
- `on` / `off` - the nightly run (marker `/etc/zapret2-luci/selfupdate.on`; it is not part of a saved config).
  The cron line (`zapret2-luci-selfupdate`, 03:MM with the minute taken from the router's MAC address) is put
  in by the package's postinst, only after explicit opt-in.

Starting with r222, the installed updater runs `opkg update` or `apk update` once after
verifying the new packages and before installing them. A feed error is logged and the
package manager can still use available lists. Version checks and downgrades skip this
refresh. On r189 the older updater may need a manual list refresh to resolve `stunnel`.

A run takes every installed package of the plugin (`luci-app-zapret2`, or `-lite` with `-tools`) in the format
of the router's package manager, downloads the release's `sha256sums` and `sha256sums.sig`, verifies the signature with the key the package ships
(`/usr/libexec/zapret2-luci/release.pub` or the spare `release2.pub`, `usign`), checks every file against that signed list, and installs
them in one step from a copy of the script in `/tmp` (the package replaces the script itself). It does not
start while a strategy selection or Blockcheck runs. Afterwards it checks that every package has the new
version, that every helper script parses and that zapret2 still runs if it ran before. When that fails the
previous release is downloaded and installed again and the failed one is written to
`/etc/zapret2-luci/selfupdate.skip`: the nightly run does not install it again (the button does). Going back
by hand marks the release that was left the same way. Its files (log, state, the
downloads, the copy of the script) live in `/tmp/zapret2.d/su`, a directory only root can enter; `selfupdate.sh log`
prints the log, results also go to the system log (`plugin update ...`). A release without a valid signature is
never installed, so a release older than the first signed one cannot be gone back to. Releases are signed with
`contrib/sign-release.sh <secret key>`; the secret key is kept outside the repository.

### What the install does

1. picks the release (prereleases only when asked for)
2. downloads the openwrt-embedded tarball
3. extracts everything except `binaries/`, then only the `binaries/` directory
   matching this CPU. The candidate is chosen from `DISTRIB_ARCH`, its ELF
   header is compared with `/bin/sh` and `ip2net` is actually run before the
   directory is accepted, so a wrong-architecture build cannot be installed
4. verifies `nfqws2`, `mdig` and `ip2net` against the `sha256sum.txt` of the
   release — that file lists the archive members, not the archive itself
5. stops the service, copies the tree over `/opt/zapret2` as an **overlay**:
   nothing is deleted, so `config`, the lists in `ipset/`, the `custom.d`
   scripts and any files belonging to an installed OpenWrt package survive
6. drops a stale uncompressed file whenever the release ships a `.gz` of it.
   Upstream ships `lua/*.lua.gz` while the OpenWrt package ships plain `.lua`,
   and `nfqws2` resolves `@file` by trying `file` before `file.gz` — without
   this the old lua would keep shadowing the new one
7. installs the binaries as `nfq2/nfqws2`, `mdig/mdig`, `ip2net/ip2net`
8. re-applies the per-daemon log patch (see below)
9. writes the tag to `/opt/zapret2/.zapret2-version`, refreshes the UCI config
   and restarts the service if it was running

Before step 5 the installed files (without `config`, `ipset/` and `custom.d`)
are saved to `/opt/zapret2.prev.tar.gz` when the filesystem has three times
the archive size free; *Roll back* in the update dialog (`update-pkg.sh -r`)
restores them. A check prints the upstream `docs/changes.txt` entries newer than
the installed version.

An existing `/etc/init.d/zapret2` is never touched. When it is missing (zapret2
unpacked from a tarball only), it is created as a link to
`/opt/zapret2/init.d/openwrt/zapret2` and enabled, and the interface hotplug
hook is linked too, as upstream `install_easy.sh` does.

### Version reporting

An upstream tarball install does not change what opkg/apk report, so
`update-pkg.sh` records the installed tag in `/opt/zapret2/.zapret2-version`
and both the checker and the status table prefer that file.

## Layout

```
Makefile
htdocs/luci-static/resources/view/zapret2/
    env.js        paths and package names, single place to change them
    tools.js      rpc/ubus helpers, file and string edit dialogs, poller,
                  background-script runner (execAndRead)
    service.js    Service page
    settings.js   Settings page
    dmnlog.js     Log Viewer page
    diagnost.js   Diagnostics page
    blockcheck.js Blockcheck page
    strategy.js   Strategy tools page: Strategy catalogs, Autotune, Blockcheck, Diagnostics as tabs
    updater.js    update dialog and auto update log dialog
    styles.css
root/etc/uci-defaults/99-luci-app-zapret2   creates lists and /etc/config/zapret2
root/usr/libexec/zapret2-luci/
    comfunc.sh          shared functions, config parser, cron task handling
    def-cfg.sh          UCI default values and NFQWS2_OPT presets
    renew-cfg.sh        create or merge /etc/config/zapret2
    sync_config.sh      UCI -> /opt/zapret2/config, refresh cron tasks
    restore-def-cfg.sh  reset to defaults
    script-exec.sh      run a script in background with a log and an rc file
    update-pkg.sh       check / download / install release packages
    autoupdate.sh       cron entry point for unattended updates
    check-opt.sh        validate an nfqws2 command line (dry-run + Lua init)
    safe-apply.sh       apply with validation and automatic rollback
    diag.sh             sites / DNS / TCP 16-20 diagnostics
    blockcheck.sh       run upstream blockcheck2 in the background
    autotune.sh         automatic strategy selection (blockcheck2 + measuring)
    customd.sh          enable/disable the upstream custom.d examples
    status-info.sh      extra status values for the Service page
root/usr/share/luci/menu.d/luci-app-zapret2.json
root/usr/share/rpcd/acl.d/luci-app-zapret2.json
```

The helper scripts live in `/usr/libexec/zapret2-luci` rather than `/opt/zapret2`
so that this package never collides with files owned by the `zapret2` package.

## Configuration flow

`/etc/config/zapret2` (UCI, edited by LuCI) → `sync_config.sh` → `/opt/zapret2/config`
(the shell file the init script sources). Only the parameters listed in
`get_managed_param_list` are written; every other line of the config file,
including comments, is left as is. A parameter absent from UCI is not written at
all, so hand-made settings are never clobbered by an empty value.

On first install `renew-cfg.sh` seeds UCI with the defaults and then imports the
values currently present in `/opt/zapret2/config`, so installing this application
on a tuned system does not reset it. On later installs only parameters missing
from UCI are added.

## Building

In an OpenWrt buildroot or SDK, drop the directory into a feed (or `package/`):

```bash
make package/luci-app-zapret2/compile V=s
```

zapret2 itself is not listed in `LUCI_DEPENDS`: it is not a package in the
public feeds, and it may equally well have been installed from an upstream
tarball. The menu entry hides itself while `/etc/init.d/zapret2` and the helper
scripts are missing. Add `+zapret2` if your own feed provides the package.

### Without a buildroot

The package is `PKG_ARCH:=all` and holds nothing but data files, so the `.ipk`
can be assembled directly — no toolchain, works on Windows too:

```bash
python3 contrib/build-ipk.py
```

It reads the version and the `postinst`/`prerm` blocks out of the `Makefile`,
maps `htdocs/` to `/www` and `root/` to `/`, sets the exec bit on the helper
scripts and `/etc/uci-defaults`, and writes
`dist/luci-app-zapret2_<version>_all.ipk`. Output is byte-reproducible when
`SOURCE_DATE_EPOCH` is set.

The `.apk` format used by OpenWrt 24.10+ is apk-tools' own binary ADB
container, not a tarball, so it needs apk-tools and therefore a real SDK build.
On Linux, WSL or Docker:

```bash
./contrib/build-sdk.sh
```

That downloads an OpenWrt SDK, stages the package into it and builds. Note that
25.12 and later dropped opkg, so those SDKs emit `.apk` only — use
`contrib/build-ipk.py` for the `.ipk`, or an SDK of 23.05.x.

### Testing

`contrib/test/` runs the backend against real OpenWrt rootfs images in a
chroot — busybox, opkg/apk, uci and jshn are the genuine ones, not stand-ins:

```bash
sudo ./contrib/test/run-openwrt-tests.sh
```

It exercises 25.12.5 (apk) and 23.05.5 (opkg): package install and removal,
file modes, the uci-defaults run, the updater, the config pipeline, the reset
presets, the cron entries, the background runner, update backup/rollback and
changelog, init script creation, option checks with the real nfqws2, safe apply
with confirm/manual/automatic rollback, the custom.d examples, the blockcheck
runner (with a stub blockcheck2: arguments, abort, time limit) and the
diagnostics helpers and the strategy selection (profile replacement, ranking,
abort, time limit, exclusion of blockcheck/safe-apply; stub blockcheck2, probe
and restart; real parallel measuring with test nfqws2 instances against a
local HTTPS stub, checking that every instance only saw its own port range and
that a `drop` candidate fails next to working ones) — 212 assertions each.

`contrib/test/luci-live.sh start` serves a real LuCI with the package from an
OpenWrt 25.12.5 chroot on port 8081 (ubusd, rpcd and uhttpd; small rpcd stand-ins
replace the procd objects `system` and `service`), for looking at the pages in
a browser. The throw-away root password is written to `/root/owrt-luci/password`.

The release feed is served by `contrib/test/mirror.py` on 127.0.0.1:8099 from a
local cache, so after the first download the suite is offline and
deterministic, and the tag/prerelease paths can be exercised without hitting
GitHub. The address of a feed is not taken from the environment: a test root names its mirror in
`/etc/zapret2-luci/update.test` (`GH_API=`, `GH_RAW=`) and `/etc/zapret2-luci/selfupdate.test`, files only root can write.

Note that TLS does not work inside these chroots, so the harness switches the
OpenWrt package feeds to plain http; that is an artefact of the test
environment only.

### Installing

Three packages, one version:

| Package | What |
|---|---|
| `luci-app-zapret2` | **Full**: everything in one package, as before - Service, Settings, Log Viewer and the Strategy tools |
| `luci-app-zapret2-lite` | **Lite**: Service, Settings, Log Viewer - for weak routers |
| `luci-app-zapret2-tools` | the **Strategy tools** module for Lite: Strategy catalogs, Autotune, Blockcheck, Diagnostics (+ the catalog snapshot and blockcheck2's strategy list) |

Full (also the upgrade of an older luci-app-zapret2):

```bash
opkg install luci-app-zapret2_<version>_all.ipk
apk add --allow-untrusted luci-app-zapret2-<version>.apk
```

Lite, optionally with the module:

```bash
opkg install luci-app-zapret2-lite_<version>_all.ipk luci-app-zapret2-tools_<version>_all.ipk
apk add --allow-untrusted luci-app-zapret2-lite-<version>.apk luci-app-zapret2-tools-<version>.apk
```

Full holds the files of Lite and of the module, so the package manager refuses
to put it next to them: switch by removing one way first (`apk del
luci-app-zapret2-tools luci-app-zapret2-lite`, or `apk del luci-app-zapret2`);
the UCI config and /etc/zapret2-luci stay. The module can be added to or
removed from a Lite install at any time. `contrib/bump-release.sh <N>` keeps
the three Makefiles (`Makefile` = Full, `lite/`, `tools/`) on one version; the
build scripts stage the core tree (htdocs/, root/) and tools/ into Full.

### QUIC checks: curl with HTTP/3

OpenWrt builds its curl without HTTP/3, so the QUIC profile cannot be measured
with it. The strategy tools can use a separate curl with HTTP/3 (the
static build of stunnel/static-curl for the router's CPU, about 4 MB, unpacked
about 10 MB). When Full or Tools is installed, `curl-h3.sh ensure` starts a background
download if neither curl supports HTTP/3. Installation requires 16 MB of free space. The archive is checked against the
SHA-256 GitHub publishes for it and the binary against the SHA256SUMS inside,
then kept at `/opt/zapret2-luci/curl-h3` and used only by these checks (also
for TLS 1.3 where the router's curl has mbedTLS 2). The router's own curl is
not touched. The archive is `.tar.xz` and OpenWrt has no xz unpacker: the
strategy tools ship one (XZ Embedded, 0BSD, a ~25-55 KB static binary per
CPU family, `contrib/build-xzdec.sh`); the install picks the one that runs on
this router and keeps it at `/opt/zapret2-luci/xzdec`, so no package feed is
needed (a blocked router often cannot reach it while zapret2 is not running
yet). If none runs, the installer first fetches `xzdec`
from the OpenWrt repository.

`curl-h3.sh remove` deletes the downloaded binary. Package removal also deletes it.

zapret2 itself comes with the Full package: when the router has no zapret2 yet,
the release shipped inside it (`/usr/share/zapret2-luci/bundle`, refreshed by
`contrib/fetch-bundle.sh`) is installed at the package install - no download,
no separate zapret2 package. An older zapret2 is updated to the shipped release
at the package install (`update-pkg.sh -n`: the usual backup, and a rollback when
the new version refuses the settings in use); the same or a newer one is left as
it is. The updater on the Service page upgrades it further. Lite carries no bundle (flash space): there
zapret2 is installed by the updater or from remittor/zapret-openwrt.

## Notes / current limits

- `Reset settings → Restore ipset configs` only restores files that have a
  pristine copy in `/opt/zapret2/ipset_def/`. Without that directory the user
  lists are deliberately left untouched instead of being emptied.
- `NFQWS2_OPT` presets: `empty`, `default`, `autohostlist` and `tuned` (a
  general config with its ports);
  `default` is the strategy from upstream `config.default`. Add more by
  following the `if [ "$strat" = "..." ]` form in `def-cfg.sh` — the drop-down
  list is built by scanning that file.
- `DAEMON_LOG_ENABLE` needs a zapret2 whose OpenWrt init script writes a
  per-daemon debug log. Upstream has no such thing; the OpenWrt package of
  remittor adds it with a patch, and an upstream tarball would overwrite it
  away. `update-pkg.sh` therefore re-applies that patch itself after every
  install and reports whether it succeeded. If it ever fails — because upstream
  restructured `run_daemon()` — the update still completes, and only the Log
  Viewer stays empty.
- Updating from an upstream tarball writes into `/opt/zapret2` behind the
  package manager's back. opkg/apk keep reporting the version of the installed
  `zapret2` package and consider its files unmodified, so reinstalling or
  upgrading that package afterwards will overwrite the upstream files again.
  The status page shows the tag from `.zapret2-version` to make the real state
  visible.
- The diagnostics (DPI check) dialog of the reference application is not
  included.

## License

MIT, see [LICENSE](../LICENSE). The packages also carry work of other projects under their own
licenses (MIT, ISC, 0BSD): zapret2 (the Full package bundles its release), zapret-openwrt (the
structure this application was modelled on), OpenWrt's ucode socket module, XZ Embedded, and the
strategy catalogs of z2k, nfqws2-keenetic, blockcheckw and youtubediscord/zapret. Each one, with
its copyright notice and license text, is listed in
[THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md); the packages install that file under
`/usr/share/doc/`.

## Disclaimer

This software is provided "as is", without warranty of any kind (see the license). It changes how
the router handles network traffic; a wrong setting can make sites or the whole connection
unavailable - the Service page can roll the configuration back. The strategy tools contact
third-party servers from the router to measure them (the sites you enter, YouTube video servers,
Discord voice servers, CDN files, the hosts of the TCP 16-20 test). It works by changing
packets of connections (DPI circumvention); it is not a VPN and does not hide traffic. The one
exception is the Telegram switch (enabled during full Lite setup): with it the connections of the Telegram apps, and of
the sites added to the Worker, go through Cloudflare and third-party domains, which see the addresses and
the amount of data; the content stays encrypted between the device and Telegram or the site.
Laws on circumventing network filtering differ between countries: you are responsible for using
it where and how it is allowed. Service names (Discord, YouTube, Google, Cloudflare, OpenWrt,
GL.iNet and others) are trademarks of their owners; this project is not affiliated with or
endorsed by any of them.

## Telegram through Cloudflare

For a provider that blocks the addresses of Telegram: no TCP connection to them starts, so no strategy has
anything to act on. The page *Telegram* (Strategy tools package, enabled during full Lite setup) has one switch.

How it works. Telegram's data centers accept the same obfuscated MTProto stream inside a WebSocket (`/apiws`, the
entry of the web clients). A domain behind Cloudflare whose records `kws1`..`kws5`, `kws203` point at the data
centers makes Cloudflare carry that WebSocket. With the switch on:

- the table `zapret2_luci_tg` (nat, prerouting, priority -110) catches the TCP connections of the devices to the
  networks of Telegram on ports 80, 443 and 5222 and redirects each to a local port of the relay: a port per data
  center for the addresses whose data center is known, a port of its own for an address that is being learned, one
  common port for an address seen for the first time. The rule has a counter;
- the relay `tgws.uc` (ucode, one process, needs the ucode socket module) reads the first 64 bytes, decrypts the
  last 8 with the key the packet itself carries (AES-256-CTR, one block) and goes on only when they hold a Telegram
  transport tag - anything else (a TLS hello, a browser) is closed. The data center is the number the app wrote
  into that packet when it names one (an app that leaves the field random names none, as a rule); otherwise the
  one of the port, that is of the address the device called. A test data center is refused;
- it opens `ws://kws<N>.<domain>/apiws` to Cloudflare over port 80, waits for `101`, and passes the bytes both ways
  in binary frames, unchanged. A connect that is not answered in 0.6 s is made again; a domain that does not
  answer the upgrade within 2.5 s is set aside for a minute and the next one is tried, five tries per connection.

The messages are encrypted by Telegram end to end with its servers; the relay and Cloudflare see addresses and
sizes only. Not covered: calls (UDP), the web version and `t.me` in a browser (HTTPS to the blocked addresses).

Domains. `tg.sh domain <name[,name]>` sets domains of one's own (Cloudflare proxied, SSL/TLS Flexible, records
`kws1 149.154.175.50`, `kws2 149.154.167.51`, `kws3 149.154.175.100`, `kws4 149.154.167.91`, `kws5 149.154.171.5`,
`kws203 91.105.192.100`); `domain -` returns to the public list of the tg-ws-proxy project, read from GitHub once a
day into `/etc/zapret2-luci/tg.list`. At a start and every six hours the domains are asked in turn (a WebSocket
upgrade for `kws2`); the first four through which Telegram answers are used. When none answers the table is
removed, so that devices are not sent into a relay that cannot reach Telegram.

Addresses that are not in the table are learned. An address called through the common port is noted in the set
`tgunk`; the minute step gives it a port of its own (map `tgl`; eight ports per usual data center of a range and
eight for the rest). On such a port the relay looks at the
first packet after the 64 bytes: a connection that carries a key (the `auth_key_id` is not zero) is sent to the
data centers in turn. A data center that does not know the key closes the WebSocket with the reason `-404`; the
relay then repeats the same bytes to the next one, and the app sees none of it. The data center that answers
with data is the one of the address: the relay uses it at once, the minute step writes it to
`/etc/zapret2-luci/tg.learned` and moves the address to the port of that data center. Until then a connection
without a key (any data center answers it, so it teaches nothing) goes to the data center that is usual for the
range of the address; outside those ranges it is refused unless the app names its data center. A learned address is kept for 30 days and then
learned again; `tg.sh relearn` forgets all of them.

A private endpoint can run the [Go relay](../relay/README.md) or a Cloudflare Worker.
Below, Worker refers to either implementation. With its address set the apps go through it instead of the public domains. The
table then hands the TCP connections of the devices to the networks of Telegram to the relay by tproxy (chain
`luci_tgtp`, mark 0x10000000, routing table 251; status `mode|exact`), so the relay knows the address and port each
connection was sent to, and asks the Worker for a TCP connection to that very address and port - media servers,
the HTTP transport and every other entry of Telegram included; the bytes pass unchanged. A firewall without tproxy
falls back to the ports by data center (`mode|ports`). When the Worker
does not answer twice in a row for a connection, or at the minute check, the public domains are used. A connection
that is used to learn the data center of an address always goes through the public domains: only the WebSocket
entry says `-404`, a data center reached over plain TCP stays silent. A browser reaches `t.me`, `telegram.org` and `web.telegram.org` over HTTPS at
the blocked addresses, which the entry of the web clients does not carry. `tg.sh workercode <hostname>` generates Worker code with the router-wide key shared by every configured hostname.
The Go service reads that same router key from a file. Treat both the key and generated code as secrets.
The router stores the current key in `/etc/zapret2-luci/tg.routerkey`. After an authenticated HTTPS
check, stunnel verifies the server certificate and hostname on data connections to port 443.
The browser's inner TLS connection remains end to end.

`tg.sh worker a,b` sets up to 16 endpoints. `tg.sh worker -` removes the list.
The relay ranks available endpoints for new connections by throughput, success rate, failures,
first response and connection latency. Apps and sites have separate throughput and first-response estimates.
An available preferred server takes precedence. With a backup ready, an app connection waiting for
payload closes after 8 seconds plus eight times the estimated first-response time, capped at 30 seconds.
Without an estimate the timeout is 30 seconds. The app must reconnect to use the backup.
The router keeps up to 1,440 minute samples in RAM for 24 hours. Every six hours the router saves only the month, aggregate byte count and timestamp in /etc/zapret2-luci/tg.usage. A restart clears the chart and can lose the most recent six hours of usage. A manual comparison uses up to four parallel authenticated
WebSocket upgrades with a 32 KiB response on /relay?probe=1. It measures the link to the
relay only. The UI uses the status and byte count, without validating the payload contents.

During migration, `tg.r192` records configured hosts that still use the r192 path key in `tg.wkey`.
`tg.oldhosts` and `tg.epoch.<hostname>` preserve r212 per-host keys for the saved hosts, with
`tg.prevkey` retaining the prior shared key when a key is rotated. Checks try the current router
key first and allow old keys only for recorded hosts over verified HTTPS/WSS. A successful health
check with the current key retires compatibility for that host; old key material is removed after
the final host completes migration. Key rotation is blocked while a previous rotation is unfinished.
Both project builders embed contrib/preinst.in and contrib/postinst.in in the package scripts.
The r192 preflight archives settings under /tmp and checks Worker prerequisites.
The post-install hook checks versions and key hashes. apk can unpack files even if
pre-upgrade fails. Full and Tools declare stunnel and ca-bundle as dependencies. Lite alone does not require them.

With 1.0.9 the declaration pass recognizes negative length references (-#). The catalog
excludes wssize_fixer from automatic hostname-specific selection because it runs before
the hostname is known. The strategy checker rejects --interpreter as a service option.

Since r228 the TLS Worker upgrade has a 3 s deadline per attempt. After 750 ms the first
pending MTProto upgrade may start one other available Worker. At most 16 such extra sockets
are active at once. The first HTTP 101 wins. The losing socket closes before the client
payload is framed. Site and public-domain connections use a single path. Existing streams
stay on their original server.

A burst of at least 64 KiB identifies a likely media destination for this source IP for two
minutes. Speed samples span at least 250 ms and reset after an idle gap of 1.5 s. A recent
media rate contributes up to 45 score points for a known bulk destination and up to 20
for a new app connection. Measurements expire after five minutes. A manual preference
still takes priority among available servers.

The relay keeps counters in RAM for up to 64 LAN peers, expiring idle entries after 30 minutes.
The local status rows use `device|ip|active|opened|failed|retries|max_ms|rx_bytes|bulk|backup_wins`
and `race|started|backup_wins`. Active includes pending handshakes. Bulk counts connections
that received at least 64 KiB. It cannot identify files or operating systems. Anonymous
exports omit LAN addresses. To test the delayed handshake locally, run
`unshare -nm --propagation private python3 contrib/test/telegram-race.py ROOTFS25`
as root with the prepared 25.12.5 test root containing the socket module.

In r230, `runtime|build|remaining` reports the build at process start (empty for
older processes), and -1 when no change is pending. The first changed-code
upgrade records the time in RAM. The minute tick can restart a busy relay
after 600 seconds. Normal restarts preserve the last 256 events. The device
profile holds at most 16 worker records per peer. Five minutes of inactivity
reset rate, upgrade latency and the moving quality estimate. The backup waits
750 ms without a history, then 300–1000 ms, with 300 ms after a lost race.
Client resets do not penalize a worker. Cancellation hints are heuristic.

`diag.sh ytflows` reads up to 128 identified IPv4 video flows with at least
64 KiB received and existing conntrack byte counters. LuCI compares the same
tuple twice, five seconds apart. Each flow with outbound traffic
includes the measured receive rate and transport, even when the receive
counter stops. The HAR summary reports the median and range of individual
response rates for transfers of at least 1 MB over at least five seconds.
Concurrent requests may overlap, so their rates are not added together. It never enables accounting. Offload and idle
players can skew results. `diag.sh ytload 1440|2160` uses twelve 5-second
video-only range requests via the active router path. The profile names are
throughput targets, independent of the source resolution. No codecs are
decoded. HTTP refusal ends the test. Transport errors count against the
target, and the last curl code is exposed via `ytload status`.

The optional `diag.sh ytload pair` test uses a video-only format and requests
the first 6 and 15 decimal MB via the same curl process. It accepts a partial
second sample at the ten-second deadline. It rejects a new connection, a
changed address or a non-206 response. Rates include time to first byte.
This is a range test, not a replay of a browser SABR request.

In r231 the minute job starts a separate bounded sampler when conntrack accounting is available. The plugin does not change the accounting sysctl. It takes five snapshots eight seconds apart for up to 32 known connections, covering TCP and UDP over IPv4 and IPv6. TCP sequence counters and conntrack bytes are separate sources. Counter resets and idle intervals do not qualify as sustained traffic. Only automatic IPv4 TCP policies may act on a slow-flow hint. UDP port 443 does not prove HTTP/3.

The endpoint history holds at most 256 records in RAM. The display excludes records older than one hour. Flow samples identify endpoints by IP and transport and omit LAN addresses from the history. The latest client hints are used for up to 90 seconds. The minute job skips extra sampling and the optional finalist speed test under CPU pressure (85%), SoftIRQ pressure (30%), conntrack pressure (85%) or increasing queue drops. It never switches off the live packet handler to shed load.

The manual matrix test uses ascending ranges on a shared curl invocation and descending ranges on separate connections. A second advertised host may supply one additional 1 MB control. The output shows actual reuse and receive speed excluding time to first byte. Compare HTTP 206 samples only. Delivery pacing, a player pause and a transport bottleneck may look similar in flow counters.

The Google side-by-side stage can use the current strategy and up to two confirmed candidates on the existing isolated port map. It samples two 7.5 MB ranges per participant on the same endpoint. Scoring weights are 30 for availability, 30 for transfer rate up to 12 Mbps, 20 for completed ranges, 10 for first-byte delay and 10 for CPU headroom. The CPU metric is system-wide. An incomplete pair or a changed server cannot promote or penalize a row. Set AUTOTUNE_VIDEO=0 to skip this step. No playback URL is written to the result.

With fastfail rate auto, ACK monitoring still uses traffic already queued by wssize_fixer. On queues ACKs independently on the selected subnets. Off disables observation and clears temporary retries. ACK progress is sampled
in four consecutive windows of at least eight seconds. A gap of three
seconds resets the streak. Samples must be 250000–625000 B/s and within
15% of the moving mean. A report is rate-limited per flow for five minutes.
The last 16 device hints in /tmp/zapret2-fastfail.rate expire logically
after 90 seconds. No URL, headers or content are logged. The minute job
adds an IPv4 client to the two-minute scslow set when the normal cache
fallback is available. The exception only applies in Auto and precedes
the cache refusal, after the established-flow return and any explicit
device override. It never resets connections or alters DNS. Hidden cache
names suppress the temporary exception. Since r237 the prerouting chain
also checks the exception before redirecting new IPv4 TCP connections.
Relay writes in the last 15 seconds protect that client unless its own
relay connection has a sustained low rate.

The private ytlog diagnostic shows up to 256 flow samples and 64 trial
events from the last hour in RAM. The sampler needs conntrack accounting.
After two minutes the watcher compares the original rate with new direct
cache transfers from the same client with at least three measured intervals.
A gain below 25% triggers a 30-minute cooldown. A clear gain or a lack
of comparable data triggers a five-minute cooldown. These observations
cannot establish that two connections carried the same video.

The r230 updater probes previously available DNS resolution, IPv4 default
route, dnsmasq, rpcd and uhttpd after package verification. It retries after
2, 4 and 8 seconds, then checks the previous release after recovery.
The rollback cache covers plugin packages only. The first upgrade *to* r230
still runs the installed version of the updater.

In r229 each app peer has a bounded set of error counters with the latest occurrence
per reason. The local row is `deverr|ip|reason|count|unix_time|code|rx_bytes|server`.
The code is a numeric socket error for error-c (device) or error-u (upstream),
a WebSocket close code for ws-close, or zero when unavailable. The bytes are for
that connection. No free-form close reason or message content is stored. Normal
device closes, idle expiry, WebSocket 1000/1001 and successful retries are excluded.
Setup failures also appear in the existing failed counter. Do not add the two totals.
The rows expire with their peer or when the relay restarts. A client socket error
alone does not establish that playback failed or that a user cancelled a transfer.

The collapsed Telegram error log uses `tg.sh errors` to read up to 256 records across
devices. The existing remote command `tg status` also returns the last five. The format is
`tgevent|unix_time|ip|source_port|reason|code|server|elapsed_ms|rx_bytes|gap_ms|queued_bytes|backup`.
Elapsed time starts at the first upstream attempt. The gap measures time since the last
payload from upstream (-1 means none). Queued bytes are still in the relay's client-bound
buffer and exclude the kernel queue. A backup flag of 1 means the parallel socket was
promoted. The router writes a private snapshot to `/tmp/zapret2.d/tg.stat.events` during
the five-second statistics cycle, only after changes. A sudden relay restart may lose
unsaved events. Saved events survive a relay restart and are cleared by reboot or cleanup.
The log contains LAN IPs, ports and server names. It is not part of anonymous export.

The private log also records a tggap row for a possible transfer pause. After
64 KiB of MTProto data, both the time since the last download and the wait for
a reply must reach 15 seconds with empty buffers. Log once until new data arrives.
This signal neither closes a connection nor changes a score. It cannot identify
the file type or prove playback has stalled. The page excludes tggap rows.
A reset or broken pipe with a recent payload and no queued data is labelled a
possible cancellation only. Device errors retain their original errno.

The RAM file tg.stat.events.minutes stores anonymous minute totals for the latest
1,440 minutes. The hour and day include the current partial minute. Filtering by
device uses only retained event details. The clock comes from the router.
The Telegram site report separates the router HTTPS test from recent app and
site payload through Relay. Without fresh payload a single configured Worker
control endpoint can be checked. This does not confirm delivery from Telegram.

The Telegram page shows full byte totals and counts closed connections by Worker hostname and reason.
The same counts are available in `tg.sh status` as `wkcl|<hostname>|<reason>|<count>`. They distinguish
client closures, idle timeouts, socket errors and WebSocket closures. Socket error numbers are shown when
available. The counts cover established tunnels and reset when the relay restarts.

Calls are not carried: the call servers of Telegram take UDP only, and a Worker carries TCP.

Other sites through the Worker (`tg.sh sites <name[,name]|->`, `/etc/zapret2-luci/tg.sites`, up to 64 names, their
subdomains included). For a site blocked by its address. With the Telegram switch on and a Worker that answers, a
dnsmasq drop-in (`zapret2-luci-tgsites.conf`, `nftset=/<names>/4#inet#zapret2_luci_tg#wks4`; needs dnsmasq with
nftset) tracks the configured names and built-in Telegram domains, including their subdomains, in `wks4` (6 h).
The table sends TCP 443 to port 18487 for addresses outside the transparent Telegram ranges and refuses UDP 443
(QUIC) for tracked addresses so that browsers use HTTPS over TCP. The fake addresses of
Podkop (198.18.0.0/15) are left alone. The relay reads the server name of the TLS hello and asks the Worker for a TCP
connection to that name; the TLS session stays between the browser and the site. The Worker accepts any host name
(and only the networks of Telegram as addresses) from the router that holds its key. Not covered: devices with a DNS
of their own and sites that are themselves behind Cloudflare (a Worker cannot connect to Cloudflare's addresses).
A name the check of blocked addresses finds blocked by its address, with no other address of the service that
answers, is added by itself (`tg.sh auto-add`, `/etc/zapret2-luci/tg.sites.auto`, up to 32; status `autosite|`); it is
taken out again (`auto-del`) when its address from DNS or a pinned one answers. YouTube's names are never added.

Warm connections. The relay keeps two TCP connections to the Cloudflare address it would use next (of the Worker and of
the public domains) open in advance, each for at most 12 s, and gives a new connection one of them, so that the
opening does not wait for a TCP handshake to Cloudflare (`W=<n>` sets the number; the status line `pl|made|used`).
The status also counts how relayed connections ended (`cl|<path>-<how>|n`: path `pub` = public domains, `wk` = the
apps through the Worker, `site` = a browser through the Worker; how = `client`, `server-<close code and reason>`,
`idle`, `error-c|u`) and the largest amount received by a connection that the far side ended (`big|bytes`).

`tg.sh status|on|off|domain|worker|workercode|check|relearn|tick`. The minute step calls `tick`: a relay that died or a table that was
removed is put back. State: `/etc/zapret2-luci/tg.on`, `tg.domain`; counters `/tmp/zapret2.d/tg.stat` (connections
taken, opened, failed, refused as not Telegram with the reason, bytes, per data center, the time an opening took
and the repeats). A test setup reads
`/etc/zapret2-luci/tg.test` (`TG_URL`, `TG_UPORT`, `TG_FIXIP`).

## Podkop packet order

The integration follows [Podkop's default hooks](https://github.com/itdoginfo/podkop/blob/c654bf5/podkop/files/usr/bin/podkop#L310-L329)
and [mark values](https://github.com/itdoginfo/podkop/blob/c654bf5/podkop/files/usr/lib/constants.sh#L23-L24).
Custom Podkop marks or priorities require separate verification.

| Hook | Priority | Action |
| --- | ---: | --- |
| prerouting | -150 | Podkop selects proxy traffic with bit 0x00100000. |
| prerouting | -149 | Telegram TPROXY handles eligible connections outside that selection. |
| prerouting | -110 | Telegram port redirects and web redirects also respect the Podkop bit. |
| prerouting | -100 | Podkop handles its selected traffic. |
| output | -150 | Podkop checks the exact outbound mark 0x00200000. |
| output | -148 | For resolved Podkop servers the plugin adds DESYNC_MARK with OR. |

When the Podkop configuration exists, both Telegram hooks return early on the proxy bit.
The Telegram firewall signature includes the priority and guard. When either changes,
one nft transaction replaces the hooks and keeps the address sets. A missing or
incompatible table triggers a full rebuild. The server rule signature includes its
priority so an unchanged address list still migrates on the next apply.

Run `sh contrib/test/podkop-order.sh` as root on the isolated Linux test host after preparing
both OpenWrt caches. A LAN client generates real TCP connections. A small fixture
implements the relevant Podkop rules and counts packets at the proxy hook.

## Podkop kill switch

With Podkop on the router, the names it sends through its proxy can still leave
another way: a device with its own DNS (DoH in a browser), an address remembered
from before, Podkop stopped. The switch *Podkop kill switch* (Settings, enabled by
default when Podkop is installed) closes that. `podkop-kill.sh build`
reads Podkop's UCI config (both the `config section` schema and the older
`config main` one): the names of every proxy / vpn / block section - its own
domains (list or text), the community lists (plain lists of itdoginfo/allow-domains,
fetched once a day, kept in `/etc/zapret2-luci/podkop-kill/`), local list files,
remote lists (text, `.json`, `.srs` through `sing-box rule-set decompile`) - go to
`ipset/zapret-hosts-podkop.txt`, the names of exclusion sections to
`zapret-hosts-podkop-direct.txt`. At render time two profiles are put in front of
every other one (TLS and QUIC on port 443, the list, the exclusions) with
`--lua-desync=pk_kill` (`/usr/libexec/zapret2-luci/pkill.lua`): the packet that
carries the name is dropped and the device gets a reset. They match only packets
marked as forwarded from a device (`meta mark` bit 0x00800000, set in the forward
hook of the table `zapret2_luci_dev`), so the proxy's own connections and the
router's are left alone. Counters by name: `/tmp/zapret2-pkill.stat`,
`podkop-kill.sh status`. Not covered: plain HTTP, a hidden name (ECH), devices
excluded from zapret2. The profiles never reach UCI `NFQWS2_OPT`.

After every config change `chgcheck.sh` tries the sites that opened before it
again and the Service page names one that stopped opening.


### Comparing Telegram releases

On an isolated Linux amd64 test host with the OpenWrt 25.12.5 test rootfs, stunnel4 and OpenSSL, run
`bash contrib/test/relay-compare.sh /path/to/rootfs /path/to/old /path/to/new`
as root, using trusted release directories only. It alternates the two clients and Go servers three times, checks WSS echo and certificate rejection and reports medians for elapsed time and client peak RSS. Local loopback timings include deliberate pauses. They do not measure a hosting provider.
