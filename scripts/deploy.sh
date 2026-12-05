#!/bin/sh
# Stage the realm under your own address-based namespace and publish it.
# usage: scripts/deploy.sh <key name> [chain id] [rpc url]
# Needs gnokey on PATH, a funded key, and a password on stdin or at the prompt.
set -eu
KEY="$1"
CHAIN="${2:-onyx-1}"
RPC="${3:-https://rpc.onyx.testnets.gno.land:443}"
ADDR=$(gnokey list | awk -v k="$KEY" '$2==k {for(i=1;i<=NF;i++) if($i=="addr:") print $(i+1)}')
[ -n "$ADDR" ] || { echo "key $KEY not found"; exit 1; }
HERE=$(cd "$(dirname "$0")/.." && pwd)
STAGE=$(mktemp -d)
mkdir -p "$STAGE/tavernescrow"
for f in "$HERE"/realm/*.gno; do case "$f" in *_test.gno) ;; *) cp "$f" "$STAGE/tavernescrow/";; esac; done
printf 'module = "gno.land/r/%s/tavernescrow"\ngno = "0.9"\n' "$ADDR" > "$STAGE/tavernescrow/gnomod.toml"
gnokey maketx addpkg -pkgpath "gno.land/r/$ADDR/tavernescrow" -pkgdir "$STAGE/tavernescrow" \
  -gas-fee 50000ugnot -gas-wanted 40000000 -broadcast -chainid "$CHAIN" -remote "$RPC" "$KEY"
echo "realm: gno.land/r/$ADDR/tavernescrow"
echo "page:  https://onyx.testnets.gno.land/r/$ADDR/tavernescrow"
rm -rf "$STAGE"
