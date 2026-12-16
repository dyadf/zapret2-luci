package main

import (
	"context"
	"crypto/subtle"
	"crypto/tls"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"strings"
	"time"

	"github.com/gorilla/websocket"
)

var networks = strings.Fields("149.154.160.0/20 91.108.4.0/22 91.108.8.0/22 91.108.12.0/22 91.108.16.0/22 91.108.20.0/22 91.108.56.0/22 91.105.192.0/23 95.161.64.0/20 185.76.151.0/24")
var domains = strings.Fields("contest.com graph.org quiz.directory stel.com t.me telegra.ph telegram.dog telegram.me telegram.org telesco.pe tg.dev")

func allowed(host, port string) bool {
	if ip, err := netip.ParseAddr(host); err == nil {
		for _, n := range networks {
			if netip.MustParsePrefix(n).Contains(ip) {
				return port == "443" || port == "80" || port == "5222"
			}
		}
		return false
	}
	if port != "443" || strings.ContainsAny(host, ":/\\@%") {
		return false
	}
	for _, d := range domains {
		if host == d || strings.HasSuffix(host, "."+d) {
			return true
		}
	}
	return false
}

func connect(ctx context.Context, host, port string) (net.Conn, error) {
	ctx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	ips, err := net.DefaultResolver.LookupNetIP(ctx, "ip", host)
	if err != nil {
		return nil, err
	}
	var addresses []string
	for _, ip := range ips {
		ip = ip.Unmap()
		if !ip.IsGlobalUnicast() || ip.IsPrivate() || netip.MustParsePrefix("100.64.0.0/10").Contains(ip) || netip.MustParsePrefix("198.18.0.0/15").Contains(ip) {
			continue
		}
		addresses = append(addresses, net.JoinHostPort(ip.String(), port))
	}
	for _, addr := range addresses {
		d := net.Dialer{Timeout: 2 * time.Second}
		if c, e := d.DialContext(ctx, "tcp", addr); e == nil {
			return c, nil
		}
	}
	return nil, net.ErrClosed
}

type server struct {
	key   string
	slots chan struct{}
	dial  func(context.Context, string, string) (net.Conn, error)
}

func (s server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != "GET" || r.URL.Path != "/relay" || subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+s.key)) != 1 {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	if !websocket.IsWebSocketUpgrade(r) {
		io.WriteString(w, "ok")
		return
	}
	q := r.URL.Query()
	host, port := strings.ToLower(q.Get("h")), q.Get("p")
	probe := r.URL.RawQuery == "probe=1"
	if !probe && !allowed(host, port) {
		http.Error(w, "forbidden", 403)
		return
	}
	select {
	case s.slots <- struct{}{}:
		defer func() { <-s.slots }()
	default:
		http.Error(w, "busy", 503)
		return
	}
	up := websocket.Upgrader{HandshakeTimeout: 5 * time.Second, Subprotocols: []string{"binary"}}
	ws, err := up.Upgrade(w, r, nil)
	if err != nil {
		return
	}
	defer ws.Close()
	ws.SetReadLimit(65536)
	if probe {
		ws.SetWriteDeadline(time.Now().Add(5 * time.Second))
		ws.WriteMessage(websocket.BinaryMessage, make([]byte, 32768))
		ws.WriteControl(websocket.CloseMessage, websocket.FormatCloseMessage(1000, ""), time.Now().Add(time.Second))
		return
	}
	dst, err := s.dial(r.Context(), host, port)
	if err != nil {
		ws.WriteControl(websocket.CloseMessage, websocket.FormatCloseMessage(1011, "connect"), time.Now().Add(time.Second))
		return
	}
	defer dst.Close()
	ws.SetWriteDeadline(time.Now().Add(10 * time.Second))
	if ws.WriteMessage(websocket.TextMessage, []byte("o")) != nil {
		return
	}
	go func() {
		defer dst.Close()
		for {
			kind, b, err := ws.ReadMessage()
			if err != nil || kind != websocket.BinaryMessage {
				return
			}
			dst.SetWriteDeadline(time.Now().Add(30 * time.Second))
			if _, err = dst.Write(b); err != nil {
				return
			}
		}
	}()
	buf := make([]byte, 32768)
	for {
		dst.SetReadDeadline(time.Now().Add(6 * time.Minute))
		n, e := dst.Read(buf)
		if n > 0 {
			ws.SetWriteDeadline(time.Now().Add(30 * time.Second))
			if ws.WriteMessage(websocket.BinaryMessage, buf[:n]) != nil {
				return
			}
		}
		if e != nil {
			code, msg := 1011, "read"
			if e == io.EOF {
				code, msg = 1000, "eof"
			}
			ws.WriteControl(websocket.CloseMessage, websocket.FormatCloseMessage(code, msg), time.Now().Add(time.Second))
			return
		}
	}
}

func main() {
	key := strings.TrimSpace(os.Getenv("RELAY_KEY"))
	if f := os.Getenv("KEY_FILE"); f != "" {
		b, err := os.ReadFile(f)
		if err != nil {
			log.Fatal(err)
		}
		key = strings.TrimSpace(string(b))
	}
	if len(key) != 64 {
		log.Fatal("expected a per-server key from LuCI")
	}
	domains = append(domains, strings.Fields(strings.ToLower(os.Getenv("EXTRA_DOMAINS")))...)
	addr := os.Getenv("LISTEN")
	if addr == "" {
		addr = ":8443"
	}
	srv := http.Server{Addr: addr, Handler: server{key, make(chan struct{}, 384), connect}, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 45 * time.Second, MaxHeaderBytes: 8192, TLSConfig: &tls.Config{MinVersion: tls.VersionTLS12}}
	if os.Getenv("TLS_TERMINATED") == "1" {
		log.Fatal(srv.ListenAndServe())
	}
	log.Fatal(srv.ListenAndServeTLS(os.Getenv("TLS_CERT"), os.Getenv("TLS_KEY")))
}
