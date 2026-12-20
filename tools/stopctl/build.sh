#!/usr/bin/env bash
# Builds stopctl for this POSIX machine into tools/stopctl/build/. No fallback: if the
# compiler rejects the primitives check, the platform is unsupported (fail closed).
set -eu
cd "$(dirname "$0")"
mkdir -p build
${CC:-cc} -O2 -Wall -Wextra -Werror -std=c11 -o build/stopctl stopctl.c
# test-only variant with a deterministic race window (env STOPCTL_TEST_WINDOW_MS)
${CC:-cc} -O2 -Wall -Wextra -Werror -std=c11 -DSTOPCTL_TEST_HOOKS -o build/stopctl_testhooks stopctl.c
if strings build/stopctl | grep -q STOPCTL_TEST_WINDOW_MS; then echo "test hook leaked into build/stopctl" >&2; exit 1; fi
echo "built $(pwd)/build/stopctl (+ build/stopctl_testhooks for tests only)"
