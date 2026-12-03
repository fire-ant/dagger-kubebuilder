#!/usr/bin/env bash
# Each toolchain's resolved version and where it came from (a setting, mise.toml or the module's default).
set -euo pipefail
cd "$(dirname "$0")/.."

for t in golang controller-gen envtest kustomize k3s gh chainsaw; do
  printf '%-15s ' "$t"
  dagger call "$t" resolved-version
done
