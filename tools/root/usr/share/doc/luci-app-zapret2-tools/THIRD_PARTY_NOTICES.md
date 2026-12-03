# Third-party notices

luci-app-zapret2 is MIT licensed (see `LICENSE`). The packages and this repository also carry
work of other projects. Each is listed with where it is, its license and its copyright notice;
the license texts follow. The packages install this file as
`/usr/share/doc/luci-app-zapret2/THIRD_PARTY_NOTICES.md` (Full, Lite) and
`/usr/share/doc/luci-app-zapret2-tools/THIRD_PARTY_NOTICES.md` (Strategy tools).

| Component | Where | License | Copyright notice | Source |
|---|---|---|---|---|
| zapret2 | the release bundled in the Full package (`bundle/.../zapret2-v*-openwrt-embedded.tar.gz`); lists made from its blockcheck2 and checks made with its nfqws2 (`bc-list.*.gz`, `catalog-engine.*.gz`) | MIT | Copyright (c) 2016-2026 bol-van | https://github.com/bol-van/zapret2 |
| zapret-openwrt (luci-app-zapret) | the structure and parts of the LuCI views and helper scripts this package was modelled on | MIT | Copyright (c) 2016-2024 bol-van (as stated in that repository) | https://github.com/remittor/zapret-openwrt |
| ucode socket module (`ucode-mod-socket`) | OpenWrt's binary packages for 24.10 and 25.12, every architecture (`tools/.../ucode-socket/`) | ISC | Copyright (c) 2021 Jo-Philipp Wich <jo@mein.io> | https://github.com/jow-/ucode, binaries from https://downloads.openwrt.org |
| XZ Embedded | the xz unpackers built from it (`tools/.../xzdec/`, tag v2024-12-30) | 0BSD | Copyright (C) The XZ Embedded authors and contributors | https://github.com/tukaani-project/xz-embedded |
| z2k | strategies and blobs in the catalog snapshot (`catalog-ext.txt.gz`, `blobs/ext_*.bin`) and test fixtures | MIT | Copyright (c) 2026 Necronicle | https://github.com/necronicle/z2k |
| nfqws2-keenetic | strategies in the catalog snapshot and test fixtures | MIT | Copyright (c) 2026 nfqws | https://github.com/nfqws/nfqws2-keenetic |
| blockcheckw | strategies in the catalog snapshot and test fixtures | MIT | Copyright (c) 2026 Stanislav Zemlyakov | https://github.com/rcd27/blockcheckw |
| nfqws2-router (formerly nfqws2-flowseal) | strategies and blobs in the catalog snapshot and test fixtures (the Flowseal strategy sets as nfqws2 configs) | MIT | Copyright (c) 2026 klaymm; Copyright (c) 2016-2026 bol-van; Copyright (c) 2024-2026 Flowseal | https://github.com/klaymm/nfqws2-flowseal |
| zapret2-discord-youtube-strats | strategies and blobs in the catalog snapshot and test fixtures | MIT | Copyright (c) 2016-2026 bol-van; Copyright (c) 2024-2026 Flowseal; Copyright (c) 2026 kinlay0 | https://github.com/kinlay0/zapret2-discord-youtube-strats |
| youtubediscord/zapret | the archived catalogs and presets (`tools/.../sources/youtubediscord.tar.gz`), strategies and blobs of the catalog snapshot | MIT | Copyright (c) 2025 censorliber | https://github.com/youtubediscord/zapret (removed from GitHub; license as archived on 2025-12-24) |
| Google IP ranges | `tools/.../google-nets4.txt`: the IPv4 prefixes of Google's published list (facts, no license claimed) | - | - | https://www.gstatic.com/ipranges/goog.json |

Downloaded on the router, not part of the packages or of this repository: the strategy tools fetch a static curl
with HTTP/3 from the releases of stunnel/static-curl (https://github.com/stunnel/static-curl, MIT; curl and the
libraries built into it keep their own licenses) after the install, for the QUIC checks only. `curl-h3.sh remove`
deletes it and stops the download.

Telegram through Cloudflare (`tg.sh`, `tgws.uc`) follows the method of tg-ws-proxy
(https://github.com/Flowseal/tg-ws-proxy, MIT, Copyright (c) 2026 Flowseal): Telegram's WebSocket entry reached
through a domain behind Cloudflare. The code here is written for this package; nothing of that project is
shipped. While the switch is on and no domain of one's own is set, the router reads that project's public list
of domains (`.github/cfproxy-domains.txt`) from GitHub once a day.

Also not shipped: github.com/zemidala/nfqws2-strategies (strategies by provider; that repository states no
license). It is a source of the strategy catalogs that is off by default: the router downloads its data only
when the person who runs it switches that source on.

Names of services (Discord, YouTube, Google, Cloudflare, OpenWrt, GL.iNet and others) are trademarks
of their owners; this project is not affiliated with or endorsed by any of them.

## MIT License

Applies to: zapret2, zapret-openwrt, z2k, nfqws2-keenetic, blockcheckw, nfqws2-router (nfqws2-flowseal),
zapret2-discord-youtube-strats, youtubediscord/zapret
(each with its copyright notice above):

    Copyright (c) 2016-2026 bol-van
    Copyright (c) 2016-2024 bol-van
    Copyright (c) 2026 Necronicle
    Copyright (c) 2026 nfqws
    Copyright (c) 2026 Stanislav Zemlyakov
    Copyright (c) 2025 censorliber
    Copyright (c) 2026 klaymm
    Copyright (c) 2024-2026 Flowseal
    Copyright (c) 2026 kinlay0

    Permission is hereby granted, free of charge, to any person obtaining a copy
    of this software and associated documentation files (the "Software"), to deal
    in the Software without restriction, including without limitation the rights
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
    copies of the Software, and to permit persons to whom the Software is
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
    SOFTWARE.

## ISC License

Applies to: the ucode socket module (ucode-mod-socket).

    Copyright (c) 2021 Jo-Philipp Wich <jo@mein.io>

    Permission to use, copy, modify, and/or distribute this software for any
    purpose with or without fee is hereby granted, provided that the above
    copyright notice and this permission notice appear in all copies.

    THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH
    REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY
    AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT,
    INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM
    LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR
    OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR
    PERFORMANCE OF THIS SOFTWARE.

## Zero-Clause BSD (0BSD)

Applies to: XZ Embedded.

    Copyright (C) The XZ Embedded authors and contributors

    Permission to use, copy, modify, and/or distribute this
    software for any purpose with or without fee is hereby granted.

    THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL
    WARRANTIES WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED
    WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL
    THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT, INDIRECT, OR
    CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM
    LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT,
    NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN
    CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
