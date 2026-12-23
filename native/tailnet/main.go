// Command tailnet builds libroxytailnet, a shared library that runs a
// Tailscale node inside the app (userspace networking, no VPN permission)
// and forwards localhost TCP ports to a host on the tailnet.
//
// The app downloads this library only when remote access is turned on, so
// it is built separately for each Android ABI (see build-android.sh) and
// served by the Jellyfin "Tailscale Access" add-on.
//
// Every exported function is safe to call from any thread. Strings returned
// to the caller are JSON and must be released with TnFree.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"strings"
	"sync"
	"time"
	"unsafe"

	"tailscale.com/ipn"
	"tailscale.com/tsnet"
)

// Bumped when the exported API changes, so the app can refuse a library it
// doesn't understand.
const apiVersion = 1

var (
	mu        sync.Mutex
	srv       *tsnet.Server
	forwards  = map[int]net.Listener{}
	lastError string
	logRing   []string
)

func logf(format string, args ...any) {
	line := fmt.Sprintf(format, args...)
	mu.Lock()
	defer mu.Unlock()
	logRing = append(logRing, line)
	if len(logRing) > 200 {
		logRing = logRing[len(logRing)-200:]
	}
}

func cJSON(v any) *C.char {
	b, err := json.Marshal(v)
	if err != nil {
		b = []byte(`{"error":"marshal failed"}`)
	}
	return C.CString(string(b))
}

func errJSON(err error) *C.char {
	mu.Lock()
	lastError = err.Error()
	mu.Unlock()
	return cJSON(map[string]any{"ok": false, "error": err.Error()})
}

//export TnApiVersion
func TnApiVersion() C.int { return apiVersion }

//export TnFree
func TnFree(p *C.char) { C.free(unsafe.Pointer(p)) }

// TnStart brings the node up. stateDir keeps the node's identity between
// runs, so authKey is only needed the first time (pass "" after that).
// acceptRoutes lets the node reach LAN addresses through a subnet router.
// It blocks until the node is running or timeoutMs passes.
//
//export TnStart
func TnStart(stateDir, hostname, authKey, controlURL *C.char, acceptRoutes C.int, timeoutMs C.int) *C.char {
	mu.Lock()
	if srv != nil {
		mu.Unlock()
		return cJSON(map[string]any{"ok": true, "already": true})
	}
	dir := C.GoString(stateDir)
	// tailscale's logpolicy.LogsDir falls back to /var/lib/tailscale, which
	// an Android app can't create, and exits the process when it finds no
	// directory. Point it at our own state dir.
	if dir != "" {
		_ = os.MkdirAll(dir, 0o700)
		_ = os.Setenv("TS_LOGS_DIR", dir)
	}
	s := &tsnet.Server{
		Dir:        dir,
		Hostname:   C.GoString(hostname),
		AuthKey:    C.GoString(authKey),
		ControlURL: C.GoString(controlURL),
		Logf:       func(string, ...any) {}, // backend chatter stays out of the ring
		UserLogf:   logf,
	}
	srv = s
	mu.Unlock()

	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeoutMs)*time.Millisecond)
	defer cancel()
	st, err := s.Up(ctx)
	if err != nil {
		s.Close()
		mu.Lock()
		srv = nil
		mu.Unlock()
		return errJSON(fmt.Errorf("up: %w", err))
	}
	if acceptRoutes != 0 {
		if lc, err := s.LocalClient(); err == nil {
			_, err = lc.EditPrefs(ctx, &ipn.MaskedPrefs{
				Prefs:       ipn.Prefs{RouteAll: true},
				RouteAllSet: true,
			})
			if err != nil {
				logf("accept routes: %v", err)
			}
		}
	}
	ips := []string{}
	for _, ip := range st.TailscaleIPs {
		ips = append(ips, ip.String())
	}
	return cJSON(map[string]any{"ok": true, "ips": ips})
}

// TnForward listens on 127.0.0.1:preferredPort (or any free port when that
// one is taken or 0) and pipes each connection to target ("host:port") over
// the tailnet. Returns the port, or -1 on error (see TnStatus).
//
//export TnForward
func TnForward(target *C.char, preferredPort C.int) C.int {
	mu.Lock()
	s := srv
	mu.Unlock()
	if s == nil {
		errJSONQuiet(errors.New("forward: node not started"))
		return -1
	}
	dest := C.GoString(target)
	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", int(preferredPort)))
	if err != nil {
		ln, err = net.Listen("tcp", "127.0.0.1:0")
	}
	if err != nil {
		errJSONQuiet(fmt.Errorf("listen: %w", err))
		return -1
	}
	port := ln.Addr().(*net.TCPAddr).Port
	mu.Lock()
	forwards[port] = ln
	mu.Unlock()
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go pipe(s, c, dest)
		}
	}()
	return C.int(port)
}

func errJSONQuiet(err error) {
	mu.Lock()
	lastError = err.Error()
	mu.Unlock()
}

func pipe(s *tsnet.Server, local net.Conn, dest string) {
	defer local.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	remote, err := s.Dial(ctx, "tcp", dest)
	cancel()
	if err != nil {
		logf("dial %s: %v", dest, err)
		return
	}
	defer remote.Close()
	done := make(chan struct{}, 2)
	go func() { io.Copy(remote, local); closeWrite(remote); done <- struct{}{} }()
	go func() { io.Copy(local, remote); closeWrite(local); done <- struct{}{} }()
	<-done
	<-done
}

func closeWrite(c net.Conn) {
	if cw, ok := c.(interface{ CloseWrite() error }); ok {
		cw.CloseWrite()
	}
}

// TnStatus reports the backend state, the node's addresses, whether the
// connection to target's peer is direct or relayed, and recent log lines.
//
//export TnStatus
func TnStatus() *C.char {
	mu.Lock()
	s := srv
	out := map[string]any{"running": s != nil, "lastError": lastError, "log": append([]string(nil), logRing...)}
	mu.Unlock()
	if s == nil {
		return cJSON(out)
	}
	lc, err := s.LocalClient()
	if err == nil {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		if st, err := lc.Status(ctx); err == nil {
			out["backendState"] = st.BackendState
			ips := []string{}
			for _, ip := range st.TailscaleIPs {
				ips = append(ips, ip.String())
			}
			out["ips"] = ips
			peers := []map[string]any{}
			for _, p := range st.Peer {
				if !p.Online {
					continue
				}
				peers = append(peers, map[string]any{
					"name":   strings.TrimSuffix(p.DNSName, "."),
					"direct": p.CurAddr != "",
					"relay":  p.Relay,
				})
			}
			out["peers"] = peers
		}
	}
	return cJSON(out)
}

// TnStop closes every forward and shuts the node down. The node keeps its
// identity in stateDir, so TnStart can bring it back without a key.
//
//export TnStop
func TnStop() {
	mu.Lock()
	s := srv
	srv = nil
	for p, ln := range forwards {
		ln.Close()
		delete(forwards, p)
	}
	mu.Unlock()
	if s != nil {
		s.Close()
	}
}

// TnLogout removes this node from the tailnet (used when remote access is
// turned off) and shuts it down.
//
//export TnLogout
func TnLogout() *C.char {
	mu.Lock()
	s := srv
	mu.Unlock()
	if s == nil {
		return cJSON(map[string]any{"ok": true})
	}
	var err error
	if lc, e := s.LocalClient(); e == nil {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		err = lc.Logout(ctx)
		cancel()
	}
	TnStop()
	if err != nil {
		return errJSON(fmt.Errorf("logout: %w", err))
	}
	return cJSON(map[string]any{"ok": true})
}

func main() {}
