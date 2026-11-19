package main

import (
	"net"
	"net/http"
	"testing"
	"time"
)

func TestS4HealthcheckIPv6(t *testing.T) {
	ln, err := net.Listen("tcp6", "[::1]:0")
	if err != nil {
		t.Skipf("IPv6 loopback unavailable: %v", err)
	}
	s := &http.Server{Handler: newHandler(func(string) string { return "" })}
	go s.Serve(ln)
	defer s.Close()
	client := &http.Client{Timeout: time.Second}
	resp, err := client.Get("http://" + ln.Addr().String() + "/health")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("control: /health returned %d", resp.StatusCode)
	}
	if code := runHealthcheck(ln.Addr().String(), client); code != 0 {
		t.Fatalf("healthy IPv6 listener: exit = %d, want 0", code)
	}
}
