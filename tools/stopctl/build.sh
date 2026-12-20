#!/usr/bin/env bash
# Builds stopctl for this POSIX machine into tools/stopctl/build/. No fallback: if the
# compiler rejects the primitives check, the platform is unsupported (fail closed).
set -eu
cd "$(dirname "$0")"
mkdir -p build
${CC:-cc} -O2 -Wall -Wextra -Werror -std=c11 -o build/stopctl stopctl.c
echo "built $(pwd)/build/stopctl"
