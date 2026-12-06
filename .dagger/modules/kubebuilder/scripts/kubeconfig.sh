#!/bin/sh
# The dev cluster's kubeconfig for your host (kubeconfig in main.dang): wait up to two minutes for the cluster to
# publish it, then point it at https://127.0.0.1:$PORT and write it to /kubeconfig.yaml.
set -eu

for _ in $(seq 1 120); do [ -s /kube/config ] && break; sleep 1; done
if [ ! -s /kube/config ]; then
  echo 'no ready dev cluster: start one with scripts/cluster-up.sh' >&2
  exit 1
fi
sed -E "s#https://[^:/]+:6443#https://127.0.0.1:$PORT#" /kube/config >/kubeconfig.yaml
