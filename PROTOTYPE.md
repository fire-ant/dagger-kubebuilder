# Prototype: kubebuilder lifecycle on Dagger

kubebuilder stays the scaffolder: `PROJECT` and `config/` are its own, and the Makefile, Dockerfile and the
kind-based `test/e2e` suite are still in the tree and still work. Dagger takes over every lifecycle step the
Makefile drives except the inner loop against a live cluster, using the upstream `dagger.io/go` modules
wherever they cover a step.

## Layout

| Piece | Role |
|---|---|
| `mise.toml` | Pins kubebuilder 4.10.1 and the Dagger CLI (v1.0.0-beta.30; `dagger.io/go` needs beta.26 or later) |
| `dagger.toml` / `dagger.lock` | Installs `dagger.io/go`, `dagger.io/go/golangci-lint`, `dagger.io/go/staticcheck` (v0.5.0) and the two local modules; wires `go.base = dag://kubebuilder-env/base` and `kubebuilder.manager = dag://go/modules/packages/binary?go-module=.&go-package=cmd` |
| `.dagger/modules/kubebuilder-env` | The pinned Go base: golang:1.24-alpine (cgo off) + controller-gen v0.19.0 + envtest 1.34.1 assets (sha256-pinned) |
| `.dagger/modules/kubebuilder` | `image`, `kustomize` (v5.7.1, sha256-pinned), `installer`, `e2e` (k3s v1.34.13 + registry + crane, all by digest) |
| `generate.go` | `make generate` and `make manifests` as root `//go:generate controller-gen ... paths=./...` directives |
| `staticcheck.conf` | Roots the Staticcheck project; default checks with the Ginkgo/Gomega dot imports whitelisted |
| `.github/workflows/ci.yml` | `dagger check` and `dagger call kubebuilder e2e` through `dagger/dagger-for-github` |

`kubebuilder-env` is separate from `kubebuilder` because a module cannot both supply the go module's `base` and
consume the go module's build: Dagger rejects that wiring as a recursive call.

## Makefile → Dagger

| Make target | Dagger | Status |
|---|---|---|
| `generate`, `manifests` | `dagger generate -y` | Byte-identical to make output, verified with an API + RBAC change and with a deleted deepcopy file |
| (none: "forgot make manifests") | `dagger check` → `go/.../generate/stale` | Fails on drift, verified |
| `setup-envtest`, `test` | `dagger check` → `go/.../tests/test` | Passes; control plane is a checksum-pinned asset, no runtime download |
| `lint` (golangci-lint) | `dagger check` → `golangci-lint/projects/lint` | Passes with the scaffold's `.golangci.yml` (the module bundles its own golangci-lint, newer than the Makefile's v2.5.0) |
| (none) | `dagger check` → `staticcheck/projects/lint` | Passes |
| `fmt`, `vet` | covered by golangci-lint's `govet` linter and `gofmt`/`goimports` formatters | Passes (reports, does not rewrite) |
| `build` | `dagger call go modules packages binary --go-module=. export --path=bin/` | Works (binary named `cmd` after the package) |
| `docker-build` | `dagger call kubebuilder image` | Ships the `dagger.io/go` binary on distroless nonroot; `/manager --help` runs, so it is static |
| `docker-push` | `dagger call kubebuilder image publish --address=...` | Not exercised (no registry credentials in the prototype) |
| `build-installer` | `dagger call kubebuilder installer --img=...` | Byte-identical to `make build-installer IMG=...`; does not edit `config/manager/kustomization.yaml` |
| `test-e2e` (kind) | `dagger call kubebuilder e2e` | Passes: manager rolls out on k3s 1.34, sample `Widget` applied and read back |
| `install`, `deploy` | stays native (`make install` / `make deploy`, or `kubectl apply -f` the installer) | by design: these act on your kube context |
| `run` | stays native (`make run` / debugger against your kube context) | by design |

## Known gaps

- The image and the k3s e2e build for the engine's architecture only; multi-arch publish (`docker-buildx`) is next.
- The e2e checks rollout and that a `Widget` is accepted, not reconciliation behaviour (the scaffold controller
  does nothing yet). The kind-based Go suite in `test/e2e` (metrics endpoint, cert-manager) is not ported.
- Version coupling: controller-gen, envtest, kustomize, k3s and the Go image are pinned in the dang modules while
  `go.mod` carries controller-runtime / k8s.io/api. A `@check` comparing them is the intended guard.
- Pins live in dang constants, not `mise.lock`; moving them to a lock-driven environment (lockenv) is open.
- `sagikazarmark/daggerverse-beta/k3s` was evaluated as a replacement for the hand-written k3s service: at
  `f6a0cf2` its `kubectl` dependency does not load on beta.30 (legacy `FunctionCachePolicy.Never` spelling), and the
  repository carries no licence, so it is neither installed nor vendored.
- Generated code must not have stray Go copies inside the module: `paths=./...` loads every package under the root.
- One Dagger CLI version owns the default engine container; a different version on the same machine removes it.
  Use `DAGGER_ENGINE=container://<name>` to run side by side.
