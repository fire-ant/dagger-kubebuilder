// Package daggerkubebuilder holds the repository-wide generators: `make generate` and `make manifests`
// as go:generate directives, so dagger.io/go's generate/stale gate covers the CRDs, RBAC and webhook manifests.
package daggerkubebuilder

//go:generate controller-gen object:headerFile="hack/boilerplate.go.txt" paths=./...
//go:generate controller-gen rbac:roleName=manager-role crd webhook paths=./... output:crd:artifacts:config=config/crd/bases
