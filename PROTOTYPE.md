# Prototype: kubebuilder lifecycle on Dagger

kubebuilder stays the scaffolder: `PROJECT`, `config/` and the Makefile are unchanged, and `make generate manifests test lint`
still pass with the Dagger pieces in place.
Dagger takes over the lifecycle the Makefile drives, on top of the upstream `dagger.io/go` module.

## Layout

| Piece | Role |
|---|---|
| `mise.toml` | Pins kubebuilder 4.10.1 and the Dagger CLI (v1.0.0-beta.30; `dagger.io/go` needs beta.26 or later) |
| `dagger.toml` | Installs `dagger.io/go` (v0.5.0, locked in `dagger.lock`) and the local `kubebuilder` module; wires `go.base = dag://kubebuilder/base` |
| `.dagger/modules/kubebuilder` | One pinned Go base: golang:1.24-alpine + controller-gen v0.19.0 + envtest 1.34.1 assets (sha256-pinned), plus `manager` / `image` |
| `generate.go` | `make generate` and `make manifests` as root `//go:generate controller-gen ... paths=./...` directives, so new API groups are covered |

## Makefile → Dagger

| Make target | Dagger | Status |
|---|---|---|
| `generate`, `manifests` | `dagger generate -y` (go: per-package generators) | Byte-identical to make output, verified with an API + RBAC change and with a deleted deepcopy file |
| (none: "forgot make manifests") | `dagger check` → `go/.../generate/stale` | Fails on drift, verified |
| `setup-envtest`, `test` | `dagger check` → `go/.../tests/test` | envtest suite passes; control plane is a checksum-pinned asset, no runtime download |
| `build` | `dagger call go modules packages binary --go-module=. entries` | Works (binary named `cmd` after the package) |
| `docker-build` | `dagger call kubebuilder image` | Works without `docker build`/buildx (the engine itself still runs in a container); distroless nonroot like the Dockerfile |
| `fmt`, `vet`, `lint` | not yet (`dagger.io/go/golangci-lint` exists per `dagger module search`) | TODO |
| `build-installer`, `install`, `deploy` | not yet (kustomize in the base; installer as a package output) | TODO |
| `test-e2e` (kind) | not yet (k3s service + registry, as in daggerverse `toolchains/kubernetes`) | TODO |
| `run` | stays native (`make run` / debugger against your kube context) | by design |

## Known gaps

- `image` builds the manager itself instead of reusing `dagger.io/go`'s `binary`; switching needs the module
  to depend on `dagger.io/go` (or a wired setting) rather than a second build path.
- The image builds only for the engine's architecture; multi-arch publish (`docker-buildx`) is next.
- Version coupling: controller-gen, envtest and the Go image are pinned in `kubebuilder/main.dang` while
  `go.mod` carries controller-runtime / k8s.io/api. A `@check` comparing them is the intended guard.
- Pins live in dang constants, not `mise.lock`; moving them to a lock-driven environment (lockenv) is open.
- The scaffolded `.github/workflows` (lint, test, test-e2e) still call make; generating them for `dagger check` is open.
- Generated code must not have stray Go copies inside the module: `paths=./...` loads every package under the root.
