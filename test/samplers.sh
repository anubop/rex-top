#!/bin/sh
# Runs every sampler for a few seconds on this Linux or macOS machine.
# LUA names the Lua to use.
set -eu
cd "$(dirname "$0")/.."
lua=${LUA:-lua}
system=$(uname -s | tr '[:upper:]' '[:lower:]')
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

sample() { # PART NAME
  $lua test/sampler.lua script "$system" "$1" > "$dir/$2.sh"
  # In a process group of its own, so that all of it can be stopped.
  perl -e 'setpgrp; exec @ARGV' sh "$dir/$2.sh" 1 "$2" \
    > "$dir/$2.out" 2> "$dir/$2.err" &
  pid=$!
  sleep 7
  kill -- "-$pid" 2> /dev/null || true
  if [ -s "$dir/$2.err" ]; then cat "$dir/$2.err"; fi
  $lua test/sampler.lua check "$2" < "$dir/$2.out"
}

failed=0
pids=
sample reading reading & pids="$pids $!"
for resource in disk network gpu; do
  sample details "$resource" & pids="$pids $!"
done
for pid in $pids; do wait "$pid" || failed=1; done
exit "$failed"
