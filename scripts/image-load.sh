#!/usr/bin/env bash
# Load the controller image into your host's image store as $IMG (Container.exportImage), and into the kind cluster
# $KIND_CLUSTER if set. Needs dagger on PATH, and kind for KIND_CLUSTER.
set -euo pipefail

img=${IMG:-example.com/dagger-kubebuilder:dev}
dagger call kubebuilder image export-image --name "$img"
echo "loaded $img into the host image store"
if [ -n "${KIND_CLUSTER:-}" ]; then
  kind load docker-image "$img" --name "$KIND_CLUSTER"
fi
