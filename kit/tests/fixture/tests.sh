#!/usr/bin/env bash
set -euo pipefail
IMAGE="${IMAGE:?IMAGE is not set}"
out="$(docker run --rm --init --network none --entrypoint /usr/local/bin/hello "$IMAGE")"
[ "$out" = hello ] || { echo "hello printed '$out'" >&2; exit 1; }
echo "fixture: ok"
