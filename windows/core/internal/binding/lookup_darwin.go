//go:build (ios || darwin) && cgo

package binding

/*
#include <dns_sd.h>
#include <errno.h>
#include <netinet/in.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/time.h>

#define FORTIVA_MAX_ADDRS 16

typedef struct {
	unsigned char addrs[FORTIVA_MAX_ADDRS][16];
	int lens[FORTIVA_MAX_ADDRS];
	int count;
	int none;
	int done;
	DNSServiceErrorType err;
} fortiva_answer;

static void DNSSD_API fortiva_got(DNSServiceRef ref, DNSServiceFlags flags, uint32_t ifindex,
		DNSServiceErrorType err, const char *name, const struct sockaddr *addr,
		uint32_t ttl, void *context) {
	fortiva_answer *a = (fortiva_answer *)context;
	if (err == kDNSServiceErr_NoError) {
		if ((flags & kDNSServiceFlagsAdd) && addr != NULL && a->count < FORTIVA_MAX_ADDRS) {
			if (addr->sa_family == AF_INET) {
				memcpy(a->addrs[a->count], &((const struct sockaddr_in *)addr)->sin_addr, 4);
				a->lens[a->count++] = 4;
			} else if (addr->sa_family == AF_INET6) {
				memcpy(a->addrs[a->count], &((const struct sockaddr_in6 *)addr)->sin6_addr, 16);
				a->lens[a->count++] = 16;
			}
		}
	} else if (err == kDNSServiceErr_NoSuchRecord || err == kDNSServiceErr_NoSuchName) {
		a->none = 1;
	} else {
		a->err = err;
	}
	if (!(flags & kDNSServiceFlagsMoreComing) && (a->count > 0 || a->none || a->err)) {
		a->done = 1;
	}
}

// fortiva_lookup asks the DNS servers of the interface with this index for
// the addresses of one family (kDNSServiceProtocol_IPv4 or _IPv6) and
// waits up to timeout_ms for the answer. kDNSServiceFlagsReturnIntermediates
// makes a name with no such address answer at once rather than never.
// 0 when it answered, with or without addresses; -1 when the time ran out;
// otherwise the dns_sd error.
static int fortiva_lookup(const char *name, uint32_t ifindex, uint32_t protocol,
		int timeout_ms, fortiva_answer *out) {
	DNSServiceRef ref = NULL;
	DNSServiceErrorType err = DNSServiceGetAddrInfo(&ref, kDNSServiceFlagsReturnIntermediates,
		ifindex, protocol, name, fortiva_got, out);
	if (err != kDNSServiceErr_NoError) {
		return err;
	}
	int fd = DNSServiceRefSockFD(ref);
	struct timeval end, now;
	gettimeofday(&end, NULL);
	end.tv_sec += timeout_ms / 1000;
	end.tv_usec += (timeout_ms % 1000) * 1000;
	if (end.tv_usec >= 1000000) {
		end.tv_sec += 1;
		end.tv_usec -= 1000000;
	}
	while (!out->done && fd >= 0) {
		gettimeofday(&now, NULL);
		long left = (end.tv_sec - now.tv_sec) * 1000000L + (end.tv_usec - now.tv_usec);
		if (left <= 0) {
			break;
		}
		struct timeval wait = { left / 1000000L, (int)(left % 1000000L) };
		fd_set set;
		FD_ZERO(&set);
		FD_SET(fd, &set);
		int n = select(fd + 1, &set, NULL, NULL, &wait);
		if (n < 0 && errno == EINTR) {
			continue;
		}
		if (n <= 0) {
			break;
		}
		err = DNSServiceProcessResult(ref);
		if (err != kDNSServiceErr_NoError) {
			out->err = err;
			break;
		}
	}
	DNSServiceRefDeallocate(ref);
	if (out->done) {
		return 0;
	}
	return out->err ? out->err : -1;
}
*/
import "C"

import (
	"context"
	"errors"
	"fmt"
	"net/netip"
	"time"
	"unsafe"
)

// haveScopedLookup: this build looks names up on one interface.
const haveScopedLookup = true

// lookupOnInterface looks host up on the DNS servers of the interface with
// this index, IPv4 and IPv6 at once, through the system's DNS service
// (dns_sd). While a VPN holds the system's resolvers, an app's ordinary
// lookups go to the VPN's; one scoped to an interface goes to that
// interface's own, the way a connection the system binds to an interface
// looks its name up. The answer is the addresses of either family that
// came within ctx's time; an error only when neither family answered.
func lookupOnInterface(ctx context.Context, host string, index int) ([]netip.Addr, error) {
	if index <= 0 {
		return nil, errors.New("no interface to look the name up on")
	}
	wait := scopedLookupTimeout
	if deadline, ok := ctx.Deadline(); ok {
		wait = time.Until(deadline)
	}
	if wait <= 0 {
		return nil, context.DeadlineExceeded
	}
	type result struct {
		addrs []netip.Addr
		err   error
	}
	families := []C.uint32_t{C.kDNSServiceProtocol_IPv4, C.kDNSServiceProtocol_IPv6}
	results := make(chan result, len(families))
	for _, family := range families {
		go func(family C.uint32_t) {
			addrs, err := lookupFamily(host, index, family, wait)
			results <- result{addrs, err}
		}(family)
	}
	var out []netip.Addr
	var firstErr error
	answered := false
	for range families {
		r := <-results
		if r.err != nil {
			if firstErr == nil {
				firstErr = r.err
			}
			continue
		}
		answered = true
		out = append(out, r.addrs...)
	}
	if !answered {
		return nil, firstErr
	}
	return out, nil
}

// lookupFamily is one family's lookup. The error never names the host.
func lookupFamily(host string, index int, family C.uint32_t, wait time.Duration) ([]netip.Addr, error) {
	name := C.CString(host)
	defer C.free(unsafe.Pointer(name))
	var answer C.fortiva_answer
	rc := C.fortiva_lookup(name, C.uint32_t(index), family, C.int(wait.Milliseconds()), &answer)
	switch {
	case rc == -1:
		return nil, errors.New("the interface's resolvers did not answer in time")
	case rc != 0:
		return nil, fmt.Errorf("the interface's resolvers failed (dns_sd %d)", int(rc))
	}
	out := make([]netip.Addr, 0, int(answer.count))
	for i := 0; i < int(answer.count); i++ {
		raw := C.GoBytes(unsafe.Pointer(&answer.addrs[i][0]), answer.lens[i])
		if a, ok := netip.AddrFromSlice(raw); ok {
			out = append(out, a)
		}
	}
	return out, nil
}
