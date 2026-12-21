#!/bin/zsh
# Checks scripts/fetch-host-tools.sh: a download whose hash differs is refused and named,
# a matching one is accepted, and a cached matching file is not fetched again.
set -u
ROOT="${0:A:h:h:h}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
print -n "hello" > "$T/good.bin"
GOOD="$(shasum -a 256 "$T/good.bin" | cut -c1-64)"
fail=0
check() { if eval "$2"; then print "ok   $1"; else print "FAIL $1"; fail=1; fi }

# 1. hash matches -> exit 0, file in the cache
print "demo 1.0 file://$T/good.bin $GOOD fetch-only" > "$T/ok.lock"
HOST_TOOLS_LOCK="$T/ok.lock" HOST_TOOLS_DIR="$T/out" zsh "$ROOT/scripts/fetch-host-tools.sh" --fetch-only > "$T/log1" 2>&1
check "matching hash accepted" '[[ $? -eq 0 && -f "$T/out/cache/demo-1.0" ]]'

# 2. cached and matching -> not fetched again (source removed, still exit 0)
mv "$T/good.bin" "$T/gone.bin"
HOST_TOOLS_LOCK="$T/ok.lock" HOST_TOOLS_DIR="$T/out" zsh "$ROOT/scripts/fetch-host-tools.sh" --fetch-only > "$T/log2" 2>&1
check "cached file reused" '[[ $? -eq 0 ]]'

# 3. a byte changed in the cache -> exit 1 and the tool named
mkdir -p "$T/out/cache"; print -n "jello" > "$T/out/cache/demo-1.0"
HOST_TOOLS_LOCK="$T/ok.lock" HOST_TOOLS_DIR="$T/out" zsh "$ROOT/scripts/fetch-host-tools.sh" --fetch-only > "$T/log3" 2>&1
rc=$?
check "tampered file refused" '[[ $rc -eq 1 ]] && grep -q "demo" "$T/log3"'
check "tampered file removed" '[[ ! -f "$T/out/cache/demo-1.0" ]]'
exit $fail
