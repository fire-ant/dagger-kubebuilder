#!/usr/bin/env bash
# Stop the dev cluster started by scripts/cluster-up.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

pidfile=.kube/dev-cluster.pid
if [ -f "$pidfile" ]; then
  kill "$(cat "$pidfile")" 2>/dev/null || true
  rm -f "$pidfile"
  echo "dev cluster stopped"
else
  echo "no dev cluster running"
fi
