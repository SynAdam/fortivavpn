// Calls each function of FortivaCore through its C interface.
//
// ios/core/build.sh compiles it twice: for the Mac, linked with a macOS
// build of the same binding, and run, so the C interface is tested on this
// machine; and for the iPhone and the simulator, linked with the framework
// and not run, so a framework whose functions or header do not match fails
// the build. No call reaches the network.

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "FortivaCore.h"

static int failures;

// expect frees got, and counts a failure when it does not contain want.
static void expect(const char *what, char *got, const char *want) {
	int ok = got != NULL && strstr(got, want) != NULL;
	printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
	if (!ok) {
		printf("       got %s\n", got ? got : "(null)");
		failures++;
	}
	FortivaFree(got);
}

int main(int argc, char **argv) {
	if (argc != 2) {
		fprintf(stderr, "usage: abi_check STATE_DIR\n");
		return 2;
	}
	char init[2048];
	snprintf(init, sizeof init, "{\"process\": \"extension\", \"stateDir\": \"%s\", \"version\": \"abi-check\"}", argv[1]);

	expect("FortivaInit with no process", FortivaInit("{\"stateDir\": \"/nonexistent\"}"), "BAD_REQUEST");
	expect("FortivaInit", FortivaInit(init), "\"ok\":true");
	expect("hello", FortivaCall("{\"v\":1,\"method\":\"hello\"}"), "\"protocol\":1");
	expect("a link that cannot be read", FortivaCall("{\"v\":1,\"method\":\"realPing\",\"params\":{\"link\":\"x\"}}"), "\"result\":-1");
	expect("setNat64", FortivaCall("{\"v\":1,\"method\":\"setNat64\",\"params\":{\"prefixes\":[\"64:ff9b::/96\"],\"ipv4\":false}}"), "\"nat64\":true");
	expect("attach with nothing prepared", FortivaAttachTun(0), "NOT_CONNECTED");
	expect("a call that is not JSON", FortivaCall("not json"), "BAD_REQUEST");
	expect("a NULL call", FortivaCall(NULL), "BAD_REQUEST");
	expect("stop", FortivaCall("{\"v\":1,\"method\":\"stop\"}"), "disconnected");
	expect("init again", FortivaInit(init), "\"lastCrash\":false");
	return failures == 0 ? 0 : 1;
}
