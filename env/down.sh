#!/usr/bin/env bash
# Stops the test cluster and removes its containers and volumes, so the next ./env/up.sh starts clean.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
docker compose -p cbindexmgr -f "$SCRIPT_DIR/docker-compose.yaml" down -v
