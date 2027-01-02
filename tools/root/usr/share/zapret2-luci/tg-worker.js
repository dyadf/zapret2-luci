import { connect } from "cloudflare:sockets";

const KEY = "__KEY__";

const DOMAINS = "__DOMAINS__".split(",");
const NETS = [
  ["149.154.160.0", 20], ["91.108.4.0", 22], ["91.108.8.0", 22], ["91.108.12.0", 22],
  ["91.108.16.0", 22], ["91.108.20.0", 22], ["91.108.56.0", 22], ["91.105.192.0", 23],
  ["95.161.64.0", 20], ["185.76.151.0", 24],
];
function ip4(s) {
  const m = /^(\d+)\.(\d+)\.(\d+)\.(\d+)$/.exec(s);
  if (!m || m.slice(1).some(x => +x > 255 || String(+x) !== x)) return null;
  return ((+m[1] << 24) | (+m[2] << 16) | (+m[3] << 8) | +m[4]) >>> 0;
}

function allowed(host) {
  const a = ip4(host);
  if (a !== null) return NETS.some(([n, bits]) => ((a ^ ip4(n)) >>> (32 - bits)) === 0);
  return DOMAINS.some(d => host === d || host.endsWith("." + d)) && /[a-z]$/i.test(host) && /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/i.test(host);
}

export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.protocol !== "https:" || url.pathname !== "/relay" || request.headers.get("Authorization") !== "Bearer " + KEY) return new Response("not found", { status: 404 });
    if ((request.headers.get("Upgrade") || "").toLowerCase() !== "websocket") return new Response("ok", {headers: {"Cache-Control":"no-store"}});

    if (url.search === "?probe=1") {
      const [client, server] = Object.values(new WebSocketPair());
      server.accept();
      server.send(new Uint8Array(32768).buffer);
      server.close(1000, "probe");
      return new Response(null, { status: 101, webSocket: client });
    }
    const host = url.searchParams.get("h") || "";
    const port = +(url.searchParams.get("p") || 0);
    if (!allowed(host) || !(ip4(host) === null ? port === 443 : [80, 443, 5222].includes(port))) return new Response("forbidden", { status: 403 });

    const pair = new WebSocketPair();
    const client = pair[0];
    const server = pair[1];
    server.accept();

    let sock;
    try {
      sock = connect({ hostname: host, port });
    } catch (e) {
      server.close(1011, "connect");
      return new Response(null, { status: 101, webSocket: client });
    }
    sock.opened.then(() => { try { server.send("o"); } catch (e) {} }).catch(() => { try { server.close(1011, "connect"); } catch (e) {} });

    const writer = sock.writable.getWriter();
    let chain = Promise.resolve();
    server.addEventListener("message", (ev) => {
      const d = ev.data;
      chain = chain
        .then(async () => {
          const bytes = typeof d === "string"
            ? new TextEncoder().encode(d)
            : new Uint8Array(d instanceof ArrayBuffer ? d : await d.arrayBuffer());
          await writer.write(bytes);
        })
        .catch(() => { try { server.close(1011, "write"); } catch (e) {} });
    });
    const end = () => { try { sock.close(); } catch (e) {} };
    server.addEventListener("close", end);
    server.addEventListener("error", end);

    (async () => {
      const reader = sock.readable.getReader();
      try {
        for (;;) {
          const { done, value } = await reader.read();
          if (done) break;
          server.send(value);
        }
        server.close(1000, "eof");
      } catch (e) {
        try { server.close(1011, "read"); } catch (e2) {}
      }
    })();

    return new Response(null, { status: 101, webSocket: client });
  },
};
