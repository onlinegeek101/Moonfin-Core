//go:build android

package main

import (
	"github.com/wlynxg/anet"
	"tailscale.com/net/netmon"
)

// Go's net.Interfaces reads netlink, which Android 11+ blocks for apps, so
// the node would think it has no network. anet reads the same list through
// getifaddrs, which apps may still call.
func init() {
	netmon.RegisterInterfaceGetter(func() ([]netmon.Interface, error) {
		ifs, err := anet.Interfaces()
		if err != nil {
			return nil, err
		}
		out := make([]netmon.Interface, 0, len(ifs))
		for i := range ifs {
			ifi := &ifs[i]
			addrs, _ := anet.InterfaceAddrsByInterface(ifi)
			out = append(out, netmon.Interface{Interface: ifi, AltAddrs: addrs})
		}
		return out, nil
	})
}
