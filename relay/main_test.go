package main

import (
	"bytes"
	"context"
	"github.com/gorilla/websocket"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"runtime"
	"strings"
	"testing"
	"time"
)

func TestPolicy(t *testing.T) {
	for _, tc := range []struct {
		h, p string
		ok   bool
	}{
		{"t.me", "443", true}, {"web.telegram.org", "443", true}, {"149.154.167.51", "5222", true}, {"127.0.0.1", "443", false}, {"eviltelegram.org", "443", false}, {"example.com", "443", false}, {"t.me", "80", false}, {"::1", "443", false}, {"91.108.4.1", "25", false},
	} {
		if allowed(tc.h, tc.p) != tc.ok {
			t.Error(tc)
		}
	}
}
func TestWSS(t *testing.T) {
	key := strings.Repeat("a", 64)
	s := server{key, make(chan struct{}, 1), func(context.Context, string, string) (net.Conn, error) {
		a, b := net.Pipe()
		go func() { defer b.Close(); io.Copy(b, b) }()
		return a, nil
	}}
	srv := httptest.NewTLSServer(s)
	defer srv.Close()
	d := websocket.Dialer{TLSClientConfig: srv.Client().Transport.(*http.Transport).TLSClientConfig}
	url := "wss" + strings.TrimPrefix(srv.URL, "https") + "/relay?h=t.me&p=443"
	header := http.Header{"Authorization": {"Bearer " + key}}
	check := func(url string, h http.Header, want int) {
		t.Helper()
		c, r, e := d.Dial(url, h)
		if c != nil {
			c.Close()
		}
		if e == nil || r == nil || r.StatusCode != want {
			t.Fatalf("want %d, got %v", want, r)
		}
		r.Body.Close()
	}
	check(url, nil, 404)
	check(strings.Replace(url, "t.me", "example.org", 1), header, 403)
	c, _, err := d.Dial(url, header)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetReadDeadline(time.Now().Add(15 * time.Second))
	check(url, header, 503)
	if _, b, e := c.ReadMessage(); e != nil || string(b) != "o" {
		t.Fatal(e)
	}
	payload := bytes.Repeat([]byte("0123456789abcdef"), 2048)
	for i := 0; i < 512; i++ {
		payload[0] = byte(i)
		if err := c.WriteMessage(2, payload); err != nil {
			t.Fatal(err)
		}
		kind, b, err := c.ReadMessage()
		if err != nil || kind != 2 || !bytes.Equal(b, payload) {
			t.Fatalf("frame %d: %v", i, err)
		}
	}
}

func TestProbe(t *testing.T) {
	key := strings.Repeat("b", 64)
	srv := httptest.NewTLSServer(server{key, make(chan struct{}, 1), func(context.Context, string, string) (net.Conn, error) {
		t.Error("probe tried to reach destination")
		return nil, net.ErrClosed
	}})
	defer srv.Close()
	d := websocket.Dialer{TLSClientConfig: srv.Client().Transport.(*http.Transport).TLSClientConfig}
	url := "wss" + strings.TrimPrefix(srv.URL, "https") + "/relay?probe=1"
	c, _, err := d.Dial(url, http.Header{"Authorization": {"Bearer " + key}})
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetReadDeadline(time.Now().Add(5 * time.Second))
	kind, b, err := c.ReadMessage()
	if err != nil || kind != websocket.BinaryMessage || len(b) != 32768 {
		t.Fatalf("probe %d %v", len(b), err)
	}
	if _, _, e := c.ReadMessage(); !websocket.IsCloseError(e, 1000) {
		t.Fatal(e)
	}
}

func TestSlowSession(t *testing.T) {
	duration := 2 * time.Second
	if os.Getenv("RELAY_SOAK") == "1" {
		duration = 2 * time.Minute
	}
	key := strings.Repeat("c", 64)
	srv := httptest.NewTLSServer(server{key, make(chan struct{}, 1), func(context.Context, string, string) (net.Conn, error) {
		a, b := net.Pipe()
		go func() { defer b.Close(); io.Copy(b, b) }()
		return a, nil
	}})
	defer srv.Close()
	d := websocket.Dialer{TLSClientConfig: srv.Client().Transport.(*http.Transport).TLSClientConfig}
	c, _, err := d.Dial("wss"+strings.TrimPrefix(srv.URL, "https")+"/relay?h=t.me&p=443", http.Header{"Authorization": {"Bearer " + key}})
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	end := time.Now().Add(duration)
	c.SetReadDeadline(end.Add(10 * time.Second))
	if _, b, e := c.ReadMessage(); e != nil || string(b) != "o" {
		t.Fatal(e)
	}
	var start, finish runtime.MemStats
	runtime.GC()
	runtime.ReadMemStats(&start)
	b := make([]byte, 8192)
	n := 0
	for time.Now().Before(end) {
		b[0] = byte(n)
		if err := c.WriteMessage(2, b); err != nil {
			t.Fatal(err)
		}
		time.Sleep(50 * time.Millisecond)
		if _, out, e := c.ReadMessage(); e != nil || !bytes.Equal(b, out) {
			t.Fatalf("round %d: %v", n, e)
		}
		n++
	}
	runtime.GC()
	runtime.ReadMemStats(&finish)
	t.Logf("%d frames, heap %d -> %d", n, start.HeapAlloc, finish.HeapAlloc)
	if finish.HeapAlloc > start.HeapAlloc+8*1024*1024 {
		t.Fatal("heap grew by over 8 MiB")
	}
}
