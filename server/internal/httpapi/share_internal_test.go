package httpapi

import (
	"net/netip"
	"testing"
)

func TestPublicAddr(t *testing.T) {
	for _, a := range []string{
		"93.184.216.34", "8.8.8.8", "1.1.1.1", "2606:4700:4700::1111", "2a00:1450:4001::200e", "::ffff:8.8.8.8",
	} {
		if !publicAddr(netip.MustParseAddr(a)) {
			t.Errorf("%s refused, want public", a)
		}
	}
	for _, a := range []string{
		"127.0.0.1", "127.1.2.3", "::1", "0.0.0.0", "::", "10.0.0.1", "172.16.5.4", "172.31.255.255", "192.168.1.1",
		"169.254.169.254", "169.254.0.1", "100.64.0.1", "100.127.255.255", "192.0.0.1", "192.0.2.1", "198.18.0.1", "198.51.100.1",
		"203.0.113.9", "224.0.0.1", "239.255.255.250", "240.0.0.1", "255.255.255.255", "fc00::1", "fd12:3456::1", "fe80::1",
		"fec0::1", "ff02::1", "2001:db8::1", "64:ff9b::7f00:1", "2002:7f00:1::1", "::ffff:127.0.0.1", "::ffff:10.0.0.1", "::ffff:169.254.169.254",
	} {
		if publicAddr(netip.MustParseAddr(a)) {
			t.Errorf("%s accepted, want refused", a)
		}
	}
}

func TestShareDialControlChecksAddressAndPort(t *testing.T) {
	for addr, ok := range map[string]bool{
		"93.184.216.34:443": true, "93.184.216.34:80": true, "[2606:4700:4700::1111]:443": true,
		"93.184.216.34:8080": false, "93.184.216.34:22": false, "127.0.0.1:443": false, "[::1]:80": false, "10.0.0.5:443": false,
		"not-an-address": false, "93.184.216.34": false,
	} {
		if err := shareDialControl("tcp", addr, nil); (err == nil) != ok {
			t.Errorf("%s: err = %v, want ok = %v", addr, err, ok)
		}
	}
}
