#!/usr/bin/env bash
# Starts the three node Couchbase Server test cluster in the background and waits until
# the cluster is rebalanced, the beer-sample and travel-sample buckets are loaded,
# and all indexes created by the samples are ready.
#
# Usage: ./env/up.sh [version|image]   (default: CBIMAGE from .env, couchbase:enterprise-8.0.0)
# Example: ./env/up.sh 7.6.5
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ $# -gt 0 ]]; then
    if [[ "$1" =~ ^([0-9]+\.)*[0-9]+$ ]]; then
        export CBIMAGE="couchbase:enterprise-$1"
    else
        export CBIMAGE="$1"
    fi
fi

docker compose -p cbindexmgr -f "$SCRIPT_DIR/docker-compose.yaml" up -d

echo "Waiting for cluster initialization..." >&2
docker wait cbindexmgr-startup-1 > /dev/null

# Run checks from inside the cluster network so a published port is not required
api() {
    docker exec cbindexmgr-node1-1 curl -sf -u Administrator:password "http://localhost:8091$1"
}

# Evaluates a JavaScript expression against the JSON response from a REST endpoint
check() {
    api "$1" | node -e '
        let d = "";
        process.stdin.on("data", (c) => d += c).on("end", () => {
            const r = JSON.parse(d);
            process.exit(eval(process.argv[1]) ? 0 : 1);
        });' "$2"
}

# Polls a check every 5 seconds, failing the script if it does not pass in time
WAIT_ATTEMPTS="${WAIT_ATTEMPTS:-120}"
wait_for() {
    local description="$1"; shift
    echo "Waiting for $description..." >&2
    for _ in $(seq 1 "$WAIT_ATTEMPTS"); do
        if "$@"; then
            return 0
        fi
        sleep 5
    done
    echo "Timed out waiting for $description" >&2
    exit 1
}

samples_loaded() {
    check /pools/default/buckets 'r.filter((b) => /^(beer|travel)-sample$/.test(b.name)).length === 2' &&
        check /pools/default/tasks '!r.some((t) => t.type === "loadingSampleBucket" && t.status === "running")'
}

indexes_ready() {
    check /indexStatus 'r.indexes.length > 0 && r.indexes.every((i) => i.status === "Ready")'
}

wait_for "sample buckets to load" samples_loaded
wait_for "sample indexes to be ready" indexes_ready

echo "Cluster is ready: http://localhost:8091 (Administrator/password)" >&2
