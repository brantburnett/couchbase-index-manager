#!/usr/bin/env bash
# End-to-end smoke test of the couchbase-index-manager Docker image against the test cluster.
#
# Requires a freshly started cluster (./env/down.sh && ./env/up.sh), because the scenarios
# mutate indexes and assert on the plans generated from the sample bucket starting state.
#
# Usage: ./env/smoke-test.sh [--no-build] [--image <image>]
#   CA_BUNDLE=/path/to/ca.crt may be set to pass an extra CA bundle to docker build.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMAGE="cbindexmgr-testexec"
BUILD=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-build) BUILD=0; shift ;;
        --image) IMAGE="$2"; BUILD=0; shift 2 ;;
        *) echo "Unknown argument: $1" >&2; exit 2 ;;
    esac
done

if [[ $BUILD -eq 1 ]]; then
    BUILD_ARGS=()
    if [[ -n "${CA_BUNDLE:-}" ]]; then
        BUILD_ARGS+=(--secret "id=ca_bundle,src=${CA_BUNDLE}")
    fi
    docker build "${BUILD_ARGS[@]}" -t "$IMAGE" "$SCRIPT_DIR/.." >&2 || exit 1
fi

FAILURES=0
OUT=""
CODE=0

# Runs the CLI with the example and fixture folders mounted, capturing output and exit code
cbim() {
    OUT=$(docker run --rm -i --network cbindexmgr \
        -v "$SCRIPT_DIR/../example:/example:ro" \
        -v "$SCRIPT_DIR/fixtures:/fixtures:ro" \
        -w /example \
        "$IMAGE" \
        -c couchbase://node1.cbindexmgr,node2.cbindexmgr,node3.cbindexmgr \
        -u Administrator -p password \
        "$@" 2>&1 < "${STDIN_FILE:-/dev/null}")
    CODE=$?
}

# Lists "<index name>@<host>" for every index replica/partition on a bucket
index_hosts() {
    docker exec cbindexmgr-node1-1 curl -sf -u Administrator:password http://localhost:8091/indexStatus |
        node -e '
            let d = "";
            process.stdin.on("data", (c) => d += c).on("end", () => {
                for (const i of JSON.parse(d).indexes.filter((i) => i.bucket === process.argv[1])) {
                    for (const h of i.hosts) console.log(`${i.index}@${h}`);
                }
            });' "$1" |
        sort
}

step() { echo; echo "=== $*"; }
pass() { echo "  PASS: $*"; }
fail() { echo "  FAIL: $*"; echo "$OUT" | sed 's/^/    | /'; FAILURES=$((FAILURES + 1)); }

expect_code() { if [[ $CODE -eq $1 ]]; then pass "exit code $1"; else fail "expected exit code $1, got $CODE"; fi; }
expect_out() { if grep -qF -- "$1" <<< "$OUT"; then pass "output contains '$1'"; else fail "output missing '$1'"; fi; }
reject_out() { if grep -qF -- "$1" <<< "$OUT"; then fail "output contains '$1'"; else pass "output omits '$1'"; fi; }
expect_count() {
    local n; n=$(grep -cF -- "$2" <<< "$OUT")
    if [[ $n -eq $1 ]]; then pass "$1 x '$2'"; else fail "expected $1 x '$2', got $n"; fi
}

step "version"
cbim --version
expect_code 0
expect_out "$(grep -m1 -o '"version": *"[^"]*"' "$SCRIPT_DIR/../packages/couchbase-index-manager-cli/package.json" | cut -d'"' -f4)"

step "validate (offline)"
cbim validate ./beer-sample ./travel-sample
expect_code 0
expect_out "Definitions validated, no errors found."

step "validate --validate-syntax (includes a lifecycle drop definition)"
cbim validate --validate-syntax beer-sample ./beer-sample
expect_code 0
expect_out "Definitions validated, no errors found."

step "sync --dry-run beer-sample"
cbim sync --dry-run beer-sample ./beer-sample
expect_code 0
expect_count 5 "Create: "
expect_out "Create: BeersByAbv"
expect_out "Create: sg_roleAccess_x1"
reject_out "Executing"

step "sync with interactive confirmation declined"
STDIN_FILE=<(printf 'n\n') cbim sync beer-sample ./beer-sample
expect_code 0
expect_out "Cancelling due to user input"
reject_out "Executing"

step "sync -f beer-sample"
cbim sync -f beer-sample ./beer-sample
expect_code 0
expect_out "Plan completed"

step "re-sync beer-sample is a no-op"
cbim sync --dry-run beer-sample ./beer-sample
expect_code 0
expect_out "No mutations to be performed"

step "validate and sync --dry-run with definitions from stdin"
# Reading from stdin forces non-interactive mode, so the plan is not printed.
# The post_process handler in the definition logs "Num replicas", proving the file was parsed.
STDIN_FILE="$SCRIPT_DIR/../example/beer-sample/default.yaml" cbim validate -
expect_code 0
expect_out "Num replicas: 0"
expect_out "Definitions validated, no errors found."
STDIN_FILE="$SCRIPT_DIR/../example/beer-sample/default.yaml" cbim sync --dry-run beer-sample -
expect_code 0
expect_out "Num replicas: 0"
reject_out "Executing"

step "sync --dry-run travel-sample (scopes, collections, node placement)"
cbim sync --dry-run travel-sample ./travel-sample
expect_code 0
expect_count 3 "Create: "
expect_out "Create: inventory.hotel.def_inventory_hotel_url"
expect_out "Nodes: node1.cbindexmgr:8091,node2.cbindexmgr:8091"

step "sync -q travel-sample (quiet, no prompt)"
cbim -q sync travel-sample ./travel-sample
expect_code 0
reject_out "Create: "

step "re-sync travel-sample is a no-op"
cbim sync --dry-run travel-sample ./travel-sample
expect_code 0
expect_out "No mutations to be performed"

step "sync --safe -f beer-sample-v2 skips unsafe mutations"
cbim sync --safe -f beer-sample /fixtures/beer-sample-v2
expect_code 0
reject_out "Delete: "
reject_out "Update: "
expect_out "Resize: BreweriesByAddress"
expect_out "Create: BeersByName_replica1"
if index_hosts beer-sample | grep -q '^BeersByIbu@'; then pass "BeersByIbu still exists"; else fail "BeersByIbu was dropped"; fi

step "sync -f beer-sample-v2 (update, drop)"
cbim sync -f beer-sample /fixtures/beer-sample-v2
expect_code 0
expect_out "Update: BeersByAbv"
expect_out "Delete: BeersByIbu"
expect_out "Plan completed"
HOSTS=$(index_hosts beer-sample)
if ! grep -q '^BeersByIbu@' <<< "$HOSTS"; then pass "BeersByIbu dropped"; else fail "BeersByIbu still exists"; fi
if grep -q '^BeersByName@node1.cbindexmgr' <<< "$HOSTS" && grep -q '^BeersByName_replica1@node3.cbindexmgr' <<< "$HOSTS"; then
    pass "manual replicas placed on node1 and node3"
else
    OUT="$HOSTS"; fail "manual replicas not placed as defined"
fi
if [[ $(grep -c '^BreweriesByAddress' <<< "$HOSTS") -eq 2 ]]; then pass "BreweriesByAddress has 1 replica"; else OUT="$HOSTS"; fail "BreweriesByAddress replica count"; fi

step "re-sync beer-sample-v2 is a no-op"
cbim sync --dry-run beer-sample /fixtures/beer-sample-v2
expect_code 0
expect_out "No mutations to be performed"

step "sync -f travel-sample-v2 (move)"
cbim sync -f travel-sample /fixtures/travel-sample-v2
expect_code 0
expect_out "Move: inventory.route.def_inventory_route_stops"
# ALTER INDEX ... move runs asynchronously on the server, poll until it settles
for _ in $(seq 1 24); do
    cbim sync --dry-run travel-sample /fixtures/travel-sample-v2
    grep -qF "No mutations to be performed" <<< "$OUT" && break
    sleep 5
done
expect_out "No mutations to be performed"

step "bad credentials fail with a non-zero exit code"
OUT=$(docker run --rm --network cbindexmgr -v "$SCRIPT_DIR/../example:/example:ro" -w /example "$IMAGE" \
    -c couchbase://node1.cbindexmgr -u Administrator -p wrong sync --dry-run beer-sample ./beer-sample 2>&1)
CODE=$?
expect_code 1
expect_out "AuthenticationFailureError"

echo
if [[ $FAILURES -eq 0 ]]; then
    echo "All smoke tests passed."
else
    echo "$FAILURES smoke test assertion(s) failed."
    exit 1
fi
