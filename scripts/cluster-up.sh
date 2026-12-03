#!/usr/bin/env bash
# Start the dev cluster in the background: k3s as a Dagger service (`kubebuilder dev-cluster`) on localhost, with the
# controller built from your working tree deployed, and write its kubeconfig to .kube/dev.yaml once it is ready.
# Needs dagger and kubectl on PATH (mise installs the pinned ones). Stop it with scripts/cluster-down.sh.
#
#   DEPLOY=false        install only the CRDs, to run the controller on your host (go run ./cmd/main.go)
#   DEV_CLUSTER_PORT    host port for the API server (default 6443)
#   DEV_CLUSTER_TIMEOUT seconds to wait for a ready cluster, build included (default 900)
set -euo pipefail
cd "$(dirname "$0")/.."

port=${DEV_CLUSTER_PORT:-6443}
deploy=${DEPLOY:-true}
timeout=${DEV_CLUSTER_TIMEOUT:-900}
pidfile=.kube/dev-cluster.pid
mkdir -p .kube

if [ -f "$pidfile" ] && kill -0 "$(cat "$pidfile")" 2>/dev/null; then
  echo "dev cluster already running (pid $(cat "$pidfile")); stop it with scripts/cluster-down.sh"
  exit 0
fi

nohup dagger call kubebuilder dev-cluster --deploy="$deploy" up --ports "$port:6443" >.kube/dev-cluster.log 2>&1 &
echo $! >"$pidfile"
echo "starting the dev cluster (build and service log: .kube/dev-cluster.log)"

# The cluster publishes its kubeconfig only once it is ready (node Ready and, with DEPLOY=true, the manager
# Available), so the kubeconfig reaching the API server is the whole readiness check. One left by a killed cluster
# is stale until the new one starts: it fails the check, so keep polling.
deadline=$((SECONDS + timeout))
until dagger call kubebuilder dev-kubeconfig --port "$port" export --path .kube/dev.yaml >/dev/null 2>&1 &&
  kubectl --kubeconfig .kube/dev.yaml get --raw=/readyz >/dev/null 2>&1; do
  if ! kill -0 "$(cat "$pidfile")" 2>/dev/null; then
    echo "the dev cluster exited:" >&2
    tail -30 .kube/dev-cluster.log >&2
    rm -f "$pidfile"
    exit 1
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "timed out waiting for the dev cluster; see .kube/dev-cluster.log" >&2
    exit 1
  fi
  sleep 5
done
echo "dev cluster ready: export KUBECONFIG=$PWD/.kube/dev.yaml"
