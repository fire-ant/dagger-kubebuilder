#!/usr/bin/env bash
# Render manifests with Dagger and apply them to (or delete them from) the cluster of your current kube context with
# kubectl: the Makefile's install, uninstall, deploy and undeploy. Needs dagger and kubectl on PATH.
#
#   scripts/kube.sh install     the CRDs                                 (make install)
#   scripts/kube.sh uninstall                                            (make uninstall)
#   scripts/kube.sh deploy      CRDs, RBAC and the manager, image $IMG   (make deploy IMG=...)
#   scripts/kube.sh undeploy                                             (make undeploy)
set -euo pipefail

case "${1:-}" in
  install) dagger call kubebuilder crds contents | kubectl apply --server-side -f - ;;
  uninstall) dagger call kubebuilder crds contents | kubectl delete --ignore-not-found -f - ;;
  deploy) dagger call kubebuilder installer --img="${IMG:-controller:latest}" contents | kubectl apply --server-side -f - ;;
  undeploy) dagger call kubebuilder installer contents | kubectl delete --ignore-not-found -f - ;;
  *)
    echo "usage: $0 install|uninstall|deploy|undeploy" >&2
    exit 2
    ;;
esac
