#!/bin/sh
# Entrypoint of the k3s service (k3sServer in main.dang). Runs k3s as PID 1 so Dagger's teardown stops it
# cleanly, and publishes the admin kubeconfig as /kube/config only once the cluster is ready.
#
#   READY_SELECTOR  optional label selector: also wait for the Deployments it matches to be Available
set -e

# cgroup v2 nesting: move the init processes into a child group and enable every controller for the subtree.
if [ -f /sys/fs/cgroup/cgroup.controllers ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs || :
  sed -e 's/ / +/g' -e 's/^/+/' </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# A kubeconfig left by an earlier run on a persistent volume (the dev cluster) is stale.
rm -f /kube/config /kube/k3s.yaml

# The readiness waiter. It runs in the background and outlives the exec below as k3s's child.
(
  k() { kubectl --kubeconfig /kube/k3s.yaml "$@"; }
  until [ -s /kube/k3s.yaml ] && k wait --for=condition=Ready node --all --timeout=10s >/dev/null 2>&1; do sleep 2; done
  if [ -n "${READY_SELECTOR:-}" ]; then
    until k get deploy -A -l "$READY_SELECTOR" -o name 2>/dev/null | grep -q .; do sleep 2; done
    until k wait --for=condition=Available deploy -A -l "$READY_SELECTOR" --timeout=10s >/dev/null 2>&1; do sleep 2; done
  fi
  cp /kube/k3s.yaml /kube/config.tmp && mv /kube/config.tmp /kube/config
) &

# The kubelet's default eviction thresholds (10-15% free) read the host's disk, and a CI runner with a warm engine
# cache falls under them, tainting the node so nothing schedules. On this throwaway cluster, evict only when the
# disk is truly full, and never garbage-collect images.
exec k3s server \
  --bind-address "$(ip route | grep src | awk '{print $NF}')" \
  --snapshotter=native \
  --node-name=k3s \
  --disable=traefik,metrics-server,local-storage \
  --egress-selector-mode=disabled \
  --tls-san=k3s --tls-san=127.0.0.1 --tls-san=localhost \
  --write-kubeconfig=/kube/k3s.yaml --write-kubeconfig-mode=644 \
  '--kubelet-arg=eviction-hard=imagefs.available<1%,nodefs.available<1%' \
  --kubelet-arg=image-gc-high-threshold=100 \
  --kubelet-arg=image-gc-low-threshold=99
