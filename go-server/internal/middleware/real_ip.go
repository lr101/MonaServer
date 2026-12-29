package middleware

import (
	"net"
	"net/http"
	"strings"
)

func TrustedRealIP(cidrs string) func(http.Handler) http.Handler {
	trusted := parseTrustedNetworks(cidrs)
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			peer := remoteHost(r.RemoteAddr)
			client := peer
			if ip := net.ParseIP(peer); ip != nil && ipInNetworks(ip, trusted) {
				if forwarded := forwardedClientIP(r, trusted); forwarded != "" {
					client = forwarded
				}
			}
			if parsed := net.ParseIP(client); parsed != nil {
				port := ""
				if _, p, err := net.SplitHostPort(r.RemoteAddr); err == nil {
					port = p
				}
				if port != "" {
					r.RemoteAddr = net.JoinHostPort(parsed.String(), port)
				} else {
					r.RemoteAddr = parsed.String()
				}
			}
			next.ServeHTTP(w, r)
		})
	}
}

func parseTrustedNetworks(raw string) []*net.IPNet {
	var networks []*net.IPNet
	for _, value := range strings.Split(raw, ",") {
		value = strings.TrimSpace(value)
		if value == "" {
			continue
		}
		if _, network, err := net.ParseCIDR(value); err == nil {
			networks = append(networks, network)
		}
	}
	return networks
}

func ipInNetworks(ip net.IP, networks []*net.IPNet) bool {
	for _, network := range networks {
		if network.Contains(ip) {
			return true
		}
	}
	return false
}

func remoteHost(remote string) string {
	if host, _, err := net.SplitHostPort(strings.TrimSpace(remote)); err == nil {
		return host
	}
	return strings.TrimSpace(remote)
}

func forwardedClientIP(r *http.Request, trusted []*net.IPNet) string {
	xForwardedFor := strings.TrimSpace(r.Header.Get("X-Forwarded-For"))
	if xForwardedFor == "" {
		if ip := net.ParseIP(strings.TrimSpace(r.Header.Get("X-Real-IP"))); ip != nil {
			return ip.String()
		}
		return ""
	}
	parts := strings.Split(xForwardedFor, ",")
	for i := len(parts) - 1; i >= 0; i-- {
		ip := net.ParseIP(strings.TrimSpace(parts[i]))
		if ip == nil {
			return ""
		}
		if !ipInNetworks(ip, trusted) {
			return ip.String()
		}
	}
	return ""
}
