package tsdial

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"testing"
)

func TestProxyDial(t *testing.T) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()

	route := false
	lost := errors.New("route lost during dial")
	d := &Dialer{
		UseNetstackForIP: func(netip.Addr) bool { return route },
		NetstackDialTCP: func(context.Context, netip.AddrPort) (net.Conn, error) {
			route = false
			return nil, lost
		},
	}
	dial := func() error {
		conn, err := d.ProxyDial(t.Context(), "tcp", listener.Addr().String())
		if conn != nil {
			conn.Close()
			t.Fatal("connected directly")
		}
		return err
	}
	if err := dial(); err == nil || err == lost {
		t.Fatalf("missing route returned %v", err)
	}
	route = true
	if err := dial(); err != lost {
		t.Fatalf("lost route returned %v", err)
	}
}
