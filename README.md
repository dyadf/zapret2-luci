# luci-app-zapret2

**English** | [Русский](README.ru.md)

[![release](https://img.shields.io/github/v/release/dyadf/zapret2-luci)](https://github.com/dyadf/zapret2-luci/releases/latest)
[![checks](https://github.com/dyadf/zapret2-luci/actions/workflows/checks.yml/badge.svg)](https://github.com/dyadf/zapret2-luci/actions/workflows/checks.yml)
[![license](https://img.shields.io/github/license/dyadf/zapret2-luci)](LICENSE)

LuCI web interface for [zapret2](https://github.com/bol-van/zapret2) on OpenWrt: service control, settings and
automatic selection of DPI bypass strategies.

Detailed technical reference: [docs/TECHNICAL.md](docs/TECHNICAL.md).

## Changes in r237

- **YouTube playback.** A running IPv6 relay no longer blocks automatic cache trials for other devices. A trial affects only new IPv4 TCP connections for two minutes. Manual choices and existing streams stay in place.
- **Connection log.** Open YouTube → Check video playback → Connection log to compare transfer rates by client, server and route. A gain of at least 25% counts as an improvement. A smaller gain postpones the next trial for 30 minutes. If no comparable new transfer appears, the result stays inconclusive.

## Changes in r236

- **Telegram.** The private log separates possible client cancellations from interrupted transfers. A long pause after a large transfer is logged once per pause. The encrypted stream does not reveal the file type. Site checks report the direct HTTPS result separately from observed Relay activity.
- **Site checks.** HTTP 400 means the server rejected the probe. Lite and scheduled checks leave availability undecided. FastFail now attributes a recovery to a new connection to the same server.
- **DNS.** Selection warns about suspicious router replies and flags differences on port 53 separately. On a second router behind a GPON gateway, let LAN clients use the second router as their DNS server. Configure encrypted forwarding there and keep local proxy rules in the resolver path. A different CDN address alone cannot establish DNS tampering.

## Changes in r235

- **GL.iNet DNS checks.** Run **Diagnostics → DNS check** before selecting a strategy. The plugin compares firmware presets and recommends a protocol, profile and address. Apply the choice in GL.iNet's own panel and repeat the check. The plugin leaves the router settings unchanged.
- **Multiple DNS answers.** The checker reads every address to prevent broken pipe errors.

- **Telegram and Podkop.** Both Telegram modes leave connections selected by Podkop to its proxy. Updating the hooks preserves live DNS entries and learned data center addresses.
- **Podkop servers.** The plugin adds the zapret2 exclusion bit after Podkop checks its outbound mark.
- **Diagnostics.** The audit checks the bits cleared by an AND assignment and merges duplicate marks with different leading zeros.

## Changes in r234

- **Lite mode.** Expand a profile to inspect saved results, select a strategy, move in either direction, save a stable choice or restore it. Automatic cycling skips weak and rejected results. Manual selection still validates the configuration.
- **No full rescan required.** A manual change pauses the affected profile. Resume from the saved list or recheck one profile. Rollback restores the previous configuration and synchronizes the selectors.
- **Adaptive search.** Quick expands to Standard if fewer than two reliable options remain. Force runs only for profiles still lacking a reliable option. A server rate limit is reported separately.
- **Google video.** A timed-out transfer cannot win the speed comparison. Up to four challengers and the current strategy can be measured. A sustained transfer checks the leader when possible. Budget up to 105 MB of video data per search round.
- **Diagnostics.** With an IPv6 default route, finalists get separate IPv4 and IPv6 checks on a comparison host. Lite checks the combined profiles before and after applying them.

## Changes in r233

- **Packet marks.** Automatic selection accounts for symbolic OR and XOR rules and a manually assigned partner mark. If no pair is available, the plugin keeps the previous values and logs a warning.
- **YouTube.** The monitor counts intervals with outgoing traffic and no incoming bytes separately from idle connections. FIN and RST clear the pending handshake timer.
- **Google video addresses.** Rebuilding the nftables cache preserves the remaining lifetime of learned IPv6 addresses.
- **Strategy selection.** Lite and advanced mode share the same video ranking. Results identify partial transfers, timeouts, errors, changed servers, unstable speeds and missing samples.
- **Site checks.** Lite verifies the HTTP response after the TLS handshake. Diagnostics distinguish network errors from service responses.
- **Network monitor.** Queue drops are shown separately. Test and unrelated queues do not count towards service pressure. A warning explains when flow offloading can hide traffic.
- **Device history.** Expand the panel to see YouTube TCP and UDP observations and Telegram relay statistics for approximately 15 minutes, one hour or one day. The router stores local addresses and counters in RAM in five-minute intervals. Restarting the router clears them.

## Changes in r232

- **Lite mode → Network monitor.** Select a service to see details. Refresh on demand, on page load or after setup and repairs. DNS is hidden on GL.iNet. DNS time covers the route check. Grey indicates an inactive service or missing recent data.
- **YouTube → Check video playback → TCP and QUIC by device.** View flow counts, summed mean rates, sustained slow flows and quiet intervals per client address for the last sample (up to 90 seconds old). Requires conntrack accounting and monitoring. UDP/443 suggests QUIC. These counters cannot identify HTTP versions. One device may have separate IPv4 and IPv6 rows.
- **Podkop.** Read-only checks compare packet and connection marks, hook priorities, Telegram routing table 251, DNS redirection and overlapping client lists. Review matches before deciding whether there is a conflict.
- **nftables.** Each of `gact`, `sca`, `scb` and `scopen` holds up to 512 addresses. The monitor warns at 80% capacity. Reapplying unchanged rules preserves counters and temporary entries.

## Changes in r231

- **YouTube.** The 6/15 MB comparison shows the received portion, timeouts and first-byte timings. A separate manual test requests 1, 5, 10, 15 and 25 MB in both orders, up to 113 MB of video data. Check server IPs and connection reuse. Redirects and HTTP refusals do not count as media throughput.
- **Video servers.** An hour of bounded in-memory samples shows median throughput, low rates alongside fast transfers and intervals without replies. Passive monitoring needs conntrack accounting. Low throughput alone cannot establish its cause.
- **Google selection.** Where time and server availability permit, up to 45 MB of extra traffic compares confirmed finalists. The LuCI order changes only for measured rows. Address failures with suspect DNS answers get another isolated check before exclusion.
- **Health.** Inspect each queue, listener, drop counters, CPU, SoftIRQ and conntrack pressure. Heavy load reduces diagnostic sampling.
- **Telegram.** Separate idle gaps from delayed replies and keep distinct per-device application, media and website measurements. Recent samples across relay changes are shown on the device.

## Features

- **Service** - start, stop, autostart, updating zapret2 from its GitHub releases, saving and rolling back the config.
  The plugin updates itself from the releases of this repository: every night by itself (can be switched off) or
  with a button.
- **Settings** - zapret2 parameters and a strategy editor checked by nfqws2. A config is validated before it is
  written; the one it replaces goes to the history and comes back with one button.
- **Strategy selection** - Autotune, strategy catalogs from open sources, Blockcheck. Profiles: general TLS,
  Google/YouTube, QUIC, Discord voice (UDP) and the Discord voice gateway (TLS on ports 2053-8443).
- **YouTube** - the provider's cache, quick end of cut handshakes with a small window.
- **Telegram** on OpenWrt 24.10 or later works without device configuration. Calls are unsupported.
  In r228, a slow app connection can try a second configured Worker after 750 ms. Only the first successful tunnel receives application data. The Telegram page groups connection times, retries and received bytes by LAN IP. These addresses stay out of anonymous reports.
  In r229, expand **App connections by device** and then **Connection errors** for a LAN IP to see error counts and the last occurrence for each reason. The details stay collapsed by default and are excluded from anonymous reports.
  Open **Telegram error log** and select a device to see individual failures. Use Refresh after reproducing the issue. The router keeps up to 256 records in RAM until reboot. Hourly and daily totals use minute counters. A device filter counts only retained details. The log contains LAN addresses and server names. Keep it private.
  For t.me and Telegram Web, use a [Go server or Cloudflare Worker](relay/README.md).
  The Telegram page explains how to set up a Worker or host the Go relay on Oracle Cloud or Google Cloud. Google Cloud includes 1 GB of monthly outbound transfer, while a public IPv4 address costs about $3.65/month. The router checkpoints monthly usage every six hours.

  From r230 the Telegram status includes the running relay build. Changed code activates when idle or on the first check after ten minutes, which may interrupt open connections. Server selection and the backup delay use recent quality samples per LAN IP.

  **YouTube → Check video playback** compares byte counters five seconds apart. A pause can also be normal buffering. The optional one-minute tests exercise the current strategy with 12 and 25 Mbps targets for 1440p and 4K, using up to 90 and 188 MB respectively. The local HAR report flags slow transfers after headers.

  **Compare 6 and 15 MB on one connection** requests two overlapping video ranges starting at byte zero (up to 21 MB). The comparison requires two partial responses on the same connection. It cannot identify who sets the rate.

  Auto samples connection counters independently of the TCP window and uses available ACKs from wssize_fixer. On also observes ACKs independently of window changes and may raise CPU usage. The watcher flags sustained rates of 2–5 Mbps for at least 32 seconds. Under Auto, the minute check can allow new TCP connections from that device to the provider cache for two minutes if cache names are available. Established connections stay on the original server. The player decides whether to retry via the cache. An HTTPS router cannot resize the requests made by the player.

  When started from r230 the updater prefetches signed recovery packages. Automatic updates wait when recovery files cannot be verified. Manual updates can still proceed but may need internet access to roll back.

  Upgrading from r189 or r192 backs up settings and checks the migration. Full includes zapret2 v1.0.9. Full and Tools require `stunnel` and `ca-bundle`. Starting with r222, the plugin refreshes OpenWrt package lists before installing a newer version. It does not upgrade unrelated LuCI packages. Use the [migration guide](relay/README.md) to keep the old key and switch one host at a time.
- **Devices** - exclude a device from the bypass or give it a strategy of its own.
- **Diagnostics** - sites, DNS, TCP 16-20, YouTube.
- **Encrypted DNS** - a DNS spoofing warning opens setup on stock OpenWrt. Choose automatic selection, a provider from the package, or your own server. [Manual DoH and DoT setup](#manual-doh-and-dot-setup)
- **QUIC checks** - the package installs an HTTP/3-enabled curl automatically when the system curl lacks HTTP/3.
- **External host lists** on a schedule.

The interface is in English and Russian and follows the language of LuCI.

## Packages

| Package | Contents |
|---|---|
| `luci-app-zapret2` | everything in one: the interface, the strategy tools and a zapret2 release inside |
| `luci-app-zapret2-lite` | the interface without the strategy tools, for weak routers |
| `luci-app-zapret2-tools` | the strategy tools for Lite |

Install either `luci-app-zapret2`, or Lite together with Tools.

## Installation

**Updating r189 on OpenWrt 24.10.** If the plugin stays on r189 and the log says `cannot find dependency stunnel`, open **System → Software → Update lists**. Wait for the lists to load and retry the plugin update. A reboot can clear the lists. If refreshing fails, check the feeds for your OpenWrt release.

The packages are in [Releases](../../releases). Copy the file to the router and install it.

OpenWrt 25.12 (apk):

```bash
apk add --allow-untrusted luci-app-zapret2-<version>.apk
```

OpenWrt 23.05 and 24.10 (opkg):

```bash
opkg install luci-app-zapret2_<version>_all.ipk
```

Reload the page without its cache afterwards (Ctrl+F5).

Automatic updates are off by default. Enable nightly installation of plugin releases on the Service page. The switch and the buttons Check / Install / Roll back are on the
Service page, row "Plugin update"; from a shell: `/usr/libexec/zapret2-luci/selfupdate.sh on`.

## Lite defaults

Full Lite setup enables automatic YouTube handling and Telegram with public servers unless a custom domain or Worker is configured. The Podkop kill switch defaults to on when Podkop is installed. Sites routed through Podkop may be unavailable while sing-box is stopped. You can disable the switch in Settings.

TLS, Google and QUIC default to five final checks each. Discord voice and voice TLS default to three each. UDP voice testing requires ucode-mod-socket. Google tests include dynamically discovered *.googlevideo.com hosts. With catalog updates disabled, Lite uses locally available strategies.

## YouTube TCP window

Open **YouTube → YouTube TCP window**. This requires zapret2 1.0.9 or later, the packet handler and flow offloading disabled. **Off** disables scaling only. Turn off Small window too to disable all window rewrites. A manual scaling method takes priority over Small window. Once the small-window test ends or if Small window is disabled, **Auto** alternates between `wssize` and `wssize_fixer` on new video connections. It compares the first eight seconds of at least ten qualifying downloads per method. The fixer wins with at least 25% more data on average and a reply rate within 15 percentage points of the baseline or higher. Otherwise the router uses `wssize`.

Pick either method to override the test. Switching methods restarts zapret2 if the watcher is running. Returning to **Auto** reuses the saved result.

## Encrypted DNS

On stock OpenWrt, open **Settings → DNS**. Compare DoH, DoT or both without changing DNS settings. Automatic setup ranks three queries per server by success count and then mean latency. It requires two successful replies and keeps up to two backups. Set backups explicitly for fixed providers. Review any warnings about other DNS services before applying.

The defaults are five minutes between checks, three consecutive failures before switching and a 15-minute delay before retesting the primary. The monitor allows 90 seconds for network startup after reboot. Plain WAN fallback and LAN DNS redirection (TCP/UDP 53) are off by default. Comma-separated exceptions such as `office.example@192.168.1.2` use unencrypted DNS. The last 50 events stay in RAM. Disable and restore settings before uninstalling. The baseline is the configuration before the first setup.

## Manual DoH and DoT setup

1. Open **Settings → DNS** in LuCI. On GL.iNet firmware, open **Network → DNS → Encrypted DNS** in the router's own panel.
2. On stock OpenWrt, select a DNS provider and protocol. The catalogue includes Control D, NextDNS, Quad9, CleanBrowsing, Cloudflare, AdGuard DNS, Google DNS and OpenDNS. Select **Manual** to enter a custom server.
3. Fill in the fields for your protocol.

   | Protocol | Fields | Example |
   |---|---|---|
   | DoH | Full HTTPS URL with its path. Optionally supply a plain DNS server's IPv4 or IPv6 address for the initial hostname lookup. A second bootstrap resolver is added automatically. | `https://cloudflare-dns.com/dns-query`, bootstrap DNS `1.1.1.1` |
   | DoT | TLS hostname for certificate verification and the IPv4 or IPv6 address of that resolver. The router connects on port 853. | Host `dns.google`, IPv4 `8.8.8.8` |

   **Personal NextDNS profile.** Copy your address from the profile's setup page. For a profile with ID `abc123`, the DoH URL is `https://dns.nextdns.io/abc123` and the DoT hostname is `abc123.dns.nextdns.io`. For DoT, also enter a NextDNS IPv4 address from the setup page, such as `45.90.28.0`. Replace the example ID with yours. [NextDNS setup](https://my.nextdns.io/)

4. Select **Test and apply**. The router probes the server, configures the service, and resolves `example.com`, `youtube.com`, `discord.com` and `t.me` through its local DNS. The dialog shows the active server on success. If the check fails, the router restores the previous settings.

## Requirements

- OpenWrt 23.05, 24.10 or 25.12 with nftables.
- `kmod-nft-queue` (installed as a dependency), `curl`, `unzip`, `jshn`.
- On a fresh installation, the plugin installs `dnsmasq-full` in the background if the stock resolver lacks `nftset`.
  This supports tracking YouTube cache servers by name and Telegram site rules. DNS may briefly restart.
  The installation needs access to the OpenWrt feeds. Check `/tmp/zapret2.d/dnsmasq-full.log` for the result.
- YouTube cache over IPv6 (the provider's cache hands the player to Google by itself, no stall after a pause): IPv6
  from the provider on WAN and the ucode socket module (OpenWrt 24.10+); without them the cache is refused as before.
- Discord voice: the ucode socket module. For 24.10 and 25.12 it ships inside the package and installs without
  internet; 23.05 has no such check.

## Building and testing

- `.ipk`: `python3 contrib/build-ipk.py`
- `.apk`: `contrib/build-sdk.sh` (OpenWrt SDK)
- Build and every check on OpenWrt 25.12 and 23.05: `contrib/test/build-and-test.sh`

Details are in [docs/TECHNICAL.md](docs/TECHNICAL.md).

## License

MIT, see [LICENSE](LICENSE). The packages also carry work of other projects under their own licenses (MIT, ISC,
0BSD): zapret2, zapret-openwrt, OpenWrt's ucode socket module, XZ Embedded, and the strategy catalogs of z2k,
nfqws2-keenetic, blockcheckw and youtubediscord/zapret. Each one, with its copyright notice and license text, is
listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md); the packages install that file under `/usr/share/doc/`.

## Disclaimer

This software is provided "as is", without warranty of any kind (see the license). It changes how the router
handles network traffic: a wrong setting can make sites or the whole connection unavailable; the Service page can
roll the configuration back. The strategy tools contact third-party servers from the router to measure them: the
sites of your lists, YouTube video servers, Discord voice servers, CDNs and the hosts of the TCP 16-20 test. It
works by changing packets of connections (DPI circumvention); it is not a VPN and does not hide traffic. The one
exception is the Telegram switch (enabled during full Lite setup): with it the connections of the Telegram apps, and of the
sites added to the list, go through the selected server or third-party domains, which see the addresses and the amount of
data; the content stays encrypted between the device and Telegram or the site. Laws on circumventing network filtering differ between countries: you are responsible for using it where
and how it is allowed. Service names (Discord, YouTube, Google, Cloudflare, OpenWrt, GL.iNet and others) are
trademarks of their owners; this project is not affiliated with or endorsed by any of them.
