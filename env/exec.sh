#!/usr/bin/env bash
# Runs couchbase-index-manager in a container attached to the test cluster network.
# Connection and credential options for the test cluster are added automatically,
# and the example folder is mounted read-only at /example (the working directory).
#
# Usage: ./env/exec.sh [--no-build] [--image <image>] <couchbase-index-manager args...>
# Example: ./env/exec.sh sync beer-sample ./beer-sample
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMAGE="cbindexmgr-testexec"
BUILD=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-build) BUILD=0; shift ;;
        --image) IMAGE="$2"; BUILD=0; shift 2 ;;
        *) break ;;
    esac
done

if [[ $BUILD -eq 1 ]]; then
    BUILD_ARGS=()
    # Optional extra CA bundle, for builds behind a TLS-intercepting proxy
    if [[ -n "${CA_BUNDLE:-}" ]]; then
        BUILD_ARGS+=(--secret "id=ca_bundle,src=${CA_BUNDLE}")
    fi
    docker build "${BUILD_ARGS[@]}" -t "$IMAGE" "$SCRIPT_DIR/.." >&2
fi

TTY_ARGS=(-i)
if [[ -t 0 && -t 1 ]]; then
    TTY_ARGS=(-it)
fi

exec docker run --rm "${TTY_ARGS[@]}" --network cbindexmgr \
    -v "$SCRIPT_DIR/../example:/example:ro" -w /example \
    "$IMAGE" \
    -c couchbase://node1.cbindexmgr,node2.cbindexmgr,node3.cbindexmgr \
    -u Administrator -p password \
    "$@"
