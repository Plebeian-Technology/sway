package tsdial

import (
	"context"
	"errors"
	"net"
)

// @lat: [[pipeline-request-traffic#Private HTTP proxy]]
func (d *Dialer) ProxyDial(ctx context.Context, network, addr string) (net.Conn, error) {
	dst, err := d.userDialResolve(ctx, network, addr)
	if err != nil {
		return nil, err
	}
	if d.NetstackDialTCP == nil || d.UseNetstackForIP == nil || !d.UseNetstackForIP(dst.Addr()) {
		return nil, errors.New("no userspace route")
	}
	return d.NetstackDialTCP(ctx, dst)
}
