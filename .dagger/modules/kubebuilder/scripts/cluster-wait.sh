#!/bin/sh
# Run in a test client bound to the k3s service (withCluster in main.dang): wait for the cluster's kubeconfig,
# point it at the service name `k3s`, write it to $KUBECONFIG, and wait for the API server and the node.
set -eu

until [ -s /kube/config ]; do sleep 1; done
sed -E 's#https://[0-9.]+:6443#https://k3s:6443#' /kube/config >"$KUBECONFIG"
for _ in $(seq 1 90); do kubectl get --raw=/readyz >/dev/null 2>&1 && break; sleep 2; done
for _ in $(seq 1 90); do [ -n "$(kubectl get nodes -o name 2>/dev/null)" ] && break; sleep 2; done
kubectl wait --for=condition=Ready node --all --timeout=180s
