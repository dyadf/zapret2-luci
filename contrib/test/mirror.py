#!/usr/bin/env python3
"""Local stand-in for the GitHub releases API + downloads, for offline tests.

Serves, on 127.0.0.1:8099:
    /releases/latest        -> newest non-prerelease
    /releases?per_page=N    -> the full list (query string ignored)
    /releases/tags/<tag>    -> one release
    /dl/<file>              -> release assets
    /raw/<tag>/docs/changes.txt -> cached upstream changelog
    /lists/<file>           -> host list fixtures (contrib/test/lists);
                               toggle-<x>.txt answers once per name, then HTTP 500
    /ghapi/repos/<o>/<r>/git/trees/<ref>, /ghraw/<o>/<r>/<ref>/<path>,
    /ghgit/<o>/<r>.git/info/refs
                            -> GitHub stand-in for repositories in
                               contrib/test/repos/<r> or cache/repos/<r>
                               (flaky-<x>: catalog-test once, then HTTP 500)
Asset urls in the JSON are rewritten to point back here.
"""
import time
import hashlib, http.server, json, os, re, socketserver, sys, threading, urllib.parse

CACHE = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "cache")
BASE = "http://127.0.0.1:8099"
ASSET_DIR = os.path.join(CACHE, "assets")

with open(os.path.join(CACHE, "releases.json"), encoding="utf-8") as fh:
    RELEASES = json.load(fh)

for rel in RELEASES:
    for a in rel["assets"]:
        a["browser_download_url"] = "%s/dl/%s" % (BASE, a["name"])

LATEST = next((r for r in RELEASES if not r["prerelease"] and not r["draft"]), RELEASES[0])
TARBALL = next((os.path.join(ASSET_DIR, f) for f in sorted(os.listdir(ASSET_DIR))
                if f.endswith("openwrt-embedded.tar.gz")), None)


LISTS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "lists")
PKG_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SELF_DIRS = os.environ.get("MIRROR_SELF", os.path.join(PKG_ROOT, "dist") + os.pathsep +
                           os.path.join(PKG_ROOT, "dist-next")).split(os.pathsep)
SELF_SIG = os.environ.get("MIRROR_SIG", os.path.join(PKG_ROOT, "dist-sig"))


def self_releases(variant):
    """tag -> {name: path}; variant cur = only the first directory (nothing newer)"""
    out = {}
    for d in SELF_DIRS[:1] if variant == "cur" else SELF_DIRS:
        if not os.path.isdir(d):
            continue
        for f in sorted(os.listdir(d)):
            m = re.match(r"luci-app-zapret2[a-z-]*[-_](\d[\d.]*-r\d+)(_all)?\.(apk|ipk)$", f)
            if m:
                out.setdefault("v" + m.group(1), {})[f] = os.path.join(d, f)
    return out


def self_json(variant, tag, files):
    assets = []
    for name, fn in sorted(files.items()):
        with open(fn, "rb") as fh:
            data = fh.read()
        digest = hashlib.sha256(data).hexdigest()
        assets.append({"name": name, "size": len(data), "digest": "sha256:" + digest,
                       "browser_download_url": "%s/self/%s/dl/%s/%s" % (BASE, variant, tag, name)})
    if variant == "nofile":
        assets = assets[:0]
    return json.dumps({"tag_name": tag, "draft": False, "prerelease": False,
                       "body": "test release", "assets": assets}).encode()
TOGGLE = {}


def pick(base, rel):
    """The file or directory rel under base, every step taken from the directory listing; None when there is none."""
    cur = base
    for part in rel.split("/"):
        try:
            found = [n for n in os.listdir(cur) if n == part]
        except OSError:
            return None
        if not found:
            return None
        cur = os.path.join(cur, found[0])
    return cur


if os.environ.get("MIRROR_REPOS"):
    REPOS = os.environ["MIRROR_REPOS"].split(":")
else:
    REPOS = [os.path.join(os.path.dirname(os.path.abspath(__file__)), "repos"),
             os.path.join(CACHE, "repos")]


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _repo(self, name, count=True):
        """Directory of a fake GitHub repository; None = server error.
        flaky-<x>: the catalog-test repository for one tree listing per name,
        HTTP 500 afterwards (a source that goes down)."""
        if name.startswith("flaky"):
            if count:
                TOGGLE[name] = TOGGLE.get(name, 0) + 1
                if TOGGLE[name] > 1:
                    return None
            name = "catalog-test"
        for base in REPOS:
            d = pick(base, os.path.basename(name)) if name else None
            if d and os.path.isdir(d):
                return d
        return ""

    def _wk(self):
        hh = (self.headers.get("Host") or "").split(":")[0]
        if hh.startswith("dotonly") and not hh.endswith("."):
            return self._send(403, b"no")
        if (self.headers.get("Upgrade") or "").lower() != "websocket":
            return self._send(200, b"ok", "text/plain")
        q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
        silent = False
        tag = ("raw:%s:%s:" % (q.get("h", [""])[0], q.get("p", [""])[0])).encode()
        self.wfile.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n" + bytes([0x81, 1]) + b"o")
        self.close_connection = True
        first = True
        while True:
            h = self.rfile.read(2)
            if len(h) < 2:
                return
            n = h[1] & 0x7f
            if n == 126:
                n = int.from_bytes(self.rfile.read(2), "big")
            elif n == 127:
                n = int.from_bytes(self.rfile.read(8), "big")
            mask = self.rfile.read(4) if h[1] & 0x80 else bytes(4)
            data = bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(n)))
            if (h[0] & 0x0f) == 8:
                return
            if not (h[1] & 0x80) or mask == bytes(4):
                return
            if (h[0] & 0x0f) == 9 and not silent:
                self.wfile.write(bytes([0x8a, len(data)]) + data)
                continue
            if (h[0] & 0x0f) > 2:
                continue
            if first and hh.startswith("dotonly") and data.endswith(b"CLOSE"):
                self.wfile.write(bytes([0x88, 6, 3, 243]) + b"read")
                return
            if first and hh.rstrip(".") == "tgwk.test" and data.endswith(b"STALL"):
                silent = True
                continue
            if first:
                data = tag + data
                first = False
            self.wfile.write(bytes([0x82]) + (bytes([len(data)]) if len(data) < 126 else bytes([126]) + len(data).to_bytes(2, "big")) + data)

    def _ws(self):
        host = (self.headers.get("Host") or "").split(":")[0]
        name, _, dom = host.partition(".")
        if (self.headers.get("Upgrade") or "").lower() != "websocket" or not name.startswith("kws") or dom.startswith("tgbad"):
            return self._send(403, b"no")
        self.wfile.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
        self.close_connection = True
        first = True
        while True:
            h = self.rfile.read(2)
            if len(h) < 2:
                return
            n = h[1] & 0x7f
            if n == 126:
                n = int.from_bytes(self.rfile.read(2), "big")
            elif n == 127:
                n = int.from_bytes(self.rfile.read(8), "big")
            mask = self.rfile.read(4) if h[1] & 0x80 else bytes(4)
            data = bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(n)))
            op = h[0] & 0x0f
            if op == 8:
                return
            if op == 10:
                TOGGLE["tgpong"] = TOGGLE.get("tgpong", 0) + 1
                continue
            if op > 2:
                continue
            if first and b"RIGHTDC=" in data and not data.endswith(b"RIGHTDC=" + name[3:].encode()):
                self.wfile.write(bytes([0x88, 13, 3, 0xe8]) + b"       -404")
                return
            if first:
                data = ("dc%s:" % name[3:]).encode() + data
                first = False
            out = bytes([0x89, 2]) + b"hi"
            for part in (data[:3], data[3:]):
                if not part:
                    continue
                out += bytes([0x82]) + (bytes([len(part)]) if len(part) < 126 else bytes([126]) + len(part).to_bytes(2, "big")) + part
            self.wfile.write(out[:5])
            self.wfile.flush()
            time.sleep(0.05)
            self.wfile.write(out[5:])

    def _send(self, code, body, ctype="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = urllib.parse.unquote(self.path.split("?")[0])
        if path == "/relay" and self.headers.get("Authorization") == "Bearer suitekey0123456789ab":
            return self._wk()
        if path == "/apiws":
            return self._ws()
        if path == "/tg/pongs":
            return self._send(200, str(TOGGLE.get("tgpong", 0)).encode(), "text/plain")
        if path == "/tg/domains.txt":
            return self._send(200, b"tgbad.test\n# a note\ntgok.test\nyljsh.com\nnot a domain\n", "text/plain")
        if path == "/releases/latest":
            return self._send(200, json.dumps(LATEST).encode())
        if path == "/releases":
            return self._send(200, json.dumps(RELEASES).encode())
        if path.startswith("/releases/tags/"):
            tag = path.rsplit("/", 1)[1]
            for r in RELEASES:
                if r["tag_name"] == tag:
                    return self._send(200, json.dumps(r).encode())
            return self._send(404, b'{"message":"Not Found"}')
        if path.startswith("/raw/") and path.endswith("/docs/changes.txt"):
            fn = os.path.join(CACHE, "changes.txt")
            if os.path.exists(fn):
                with open(fn, "rb") as fh:
                    return self._send(200, fh.read(), "text/plain")
            return self._send(404, b"not found")
        if path.startswith("/lists/"):
            name = os.path.basename(path)
            if name.startswith("toggle"):
                TOGGLE[name] = TOGGLE.get(name, 0) + 1
                if TOGGLE[name] > 1:
                    return self._send(500, b"server error", "text/plain")
                name = "toggle.txt"
            fn = pick(LISTS, name)
            if fn and os.path.isfile(fn):
                with open(fn, "rb") as fh:
                    return self._send(200, fh.read(), "text/html" if name.endswith(".html") else "text/plain")
            return self._send(404, b"not found", "text/plain")
        if path.startswith("/self/"):
            parts = path.split("/")
            variant = parts[2] if len(parts) > 2 else ""
            rels = self_releases(variant)
            rest = "/".join(parts[3:])
            if variant == "down" or not rels:
                return self._send(404, b'{"message":"Not Found"}')
            key = lambda t: [int(x) for x in re.findall(r"\d+", t)]
            if rest == "releases/latest":
                tag = max(rels, key=key)
                return self._send(200, self_json(variant, tag, rels[tag]))
            if rest.startswith("releases/tags/") and parts[-1] in rels:
                return self._send(200, self_json(variant, parts[-1], rels[parts[-1]]))
            if rest.startswith("dl/") and len(parts) == 6 and parts[5] in rels.get(parts[4], {}):
                with open(rels[parts[4]][parts[5]], "rb") as fh:
                    return self._send(200, fh.read() + (b"x" if variant == "bad" else b""), "application/octet-stream")
            if rest.startswith("dl/") and len(parts) == 6 and parts[4] in rels and parts[5] in ("sha256sums", "sha256sums.sig"):
                fn = pick(SELF_SIG, parts[4] + "/" + parts[5])
                if not fn or (variant == "nosig" and parts[5].endswith(".sig")):
                    return self._send(404, b"not found", "text/plain")
                with open(fn, "rb") as fh:
                    data = fh.read()
                if variant == "badsig" and parts[5] == "sha256sums":
                    data = data.replace(b"0", b"1", 1)
                return self._send(200, data, "application/octet-stream")
            return self._send(404, b'{"message":"Not Found"}')
        if path.startswith("/ghapi/repos/"):
            parts = path.split("/")
            repo = self._repo(parts[4] if len(parts) > 4 else "")
            if not repo or "/git/trees/" not in path:
                return self._send(404 if repo is not None else 500, b'{"message":"Not Found"}')
            tree = []
            for root, dirs, files in os.walk(repo):
                dirs.sort()
                rel = os.path.relpath(root, repo).replace(os.sep, "/")
                if rel != ".":
                    tree.append({"path": rel, "mode": "040000", "type": "tree"})
                for f in sorted(files):
                    p = f if rel == "." else rel + "/" + f
                    tree.append({"path": p, "mode": "100644", "type": "blob",
                                 "size": os.path.getsize(os.path.join(root, f))})
            body = json.dumps({"sha": "0" * 40, "tree": tree, "truncated": False}, indent=2)
            return self._send(200, body.encode())
        if path.startswith("/ghgit/") and path.endswith(".git/info/refs"):
            parts = path.split("/")
            name = parts[3][:-4] if len(parts) > 3 else ""
            repo = None if name.startswith("flaky") else self._repo(name, count=False)
            if not repo:
                return self._send(404 if repo is not None else 500, b"not found", "text/plain")
            h = hashlib.sha1()
            for root, dirs, files in os.walk(repo):
                dirs.sort()
                for f in sorted(files):
                    fn = os.path.join(root, f)
                    h.update(os.path.relpath(fn, repo).encode())
                    with open(fn, "rb") as fh:
                        h.update(fh.read())
            sha = h.hexdigest()
            body = "001e# service=git-upload-pack\n0000" + "".join(
                "%04x%s %s\n" % (len(sha) + len(r) + 6, sha, r)
                for r in ("HEAD", "refs/heads/main", "refs/heads/master")) + "0000"
            return self._send(200, body.encode(), "application/x-git-upload-pack-advertisement")
        if path.startswith("/ghraw/"):
            parts = path.split("/", 5)
            repo = self._repo(parts[3] if len(parts) > 3 else "", count=False)
            if not repo or len(parts) < 6 or ".." in parts[5]:
                return self._send(404, b"not found", "text/plain")
            fn = pick(repo, parts[5])
            if fn and os.path.isfile(fn):
                with open(fn, "rb") as fh:
                    return self._send(200, fh.read(), "text/plain")
            return self._send(404, b"not found", "text/plain")
        if path.startswith("/dl/"):
            name = os.path.basename(path)
            fn = pick(ASSET_DIR, name)
            if not fn and name.endswith("openwrt-embedded.tar.gz") and TARBALL:
                fn = TARBALL
            if fn and os.path.isfile(fn):
                with open(fn, "rb") as fh:
                    return self._send(200, fh.read(), "application/octet-stream")
            return self._send(404, b"not found")
        return self._send(404, b"not found")


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True


if __name__ == "__main__":
    print("latest = %s, releases = %d, assets = %s" %
          (LATEST["tag_name"], len(RELEASES), [a["name"] for a in LATEST["assets"]]))
    sys.stdout.flush()
    Server(("127.0.0.1", 8099), Handler).serve_forever()
