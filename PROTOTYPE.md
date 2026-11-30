# Prototype: kubebuilder lifecycle on Dagger

kubebuilder stays the scaffolder: `PROJECT` and `config/` are its own, and the Makefile, Dockerfile and the
kind-based `test/e2e` suite are still in the tree and still work. Dagger takes over every lifecycle step the
Makefile drives except the inner loop against a live cluster, using the upstream `dagger.io/go` modules
wherever they cover a step.

## Layout

| Piece | Role |
|---|---|
| `mise.toml` | Pins the Dagger CLI (v1.0.0-beta.30), kubebuilder, Go, controller-gen and kustomize for the host; the Dagger toolchains read the same pins in-graph |
| `dagger.toml` / `dagger.lock` | Installs the upstream Go modules (v0.5.0), the toolchains and the two composition modules, and wires them together (`go.base`, `kubebuilder-env.*`, `kubebuilder.*`); `defaults_from_dotenv` enables `.env` overrides |
| `.dagger/toolchains/{golang,controller-gen,envtest,kustomize,k3s}` | One tool each: a `version` setting resolved setting > mise.toml > default, defaults pinned by digest/sha256, other versions checked against the publisher's checksum file |
| `.dagger/toolchains/mise-pin` | The shared in-graph mise.toml reader (a dependency of the toolchains); raises on pins it cannot read |
| `.dagger/modules/kubebuilder-env` | The Go base, composed from the wired `golang`, `controller-gen` and `envtest` toolchains; pins nothing |
| `.dagger/modules/kubebuilder` | `image`, `installer`, `e2e`, with the manager, kustomize and k3s wired in; the runtime, registry and crane images by digest |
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
- Version coupling: envtest and k3s track the Kubernetes minor of `k8s.io/api` in `go.mod`, and controller-gen tracks
  controller-runtime, but nothing checks that. A `@check` comparing them is the intended guard.
- mise.toml is read for versions only; `mise.lock` checksums are not used, so a mise-pinned version other than a
  toolchain default is verified against the publisher's checksum file rather than the lock.
- The upstream linters (golangci-lint, Staticcheck) take versions from `.env` / `dagger.toml` only: their `version` is
  a string setting and Dagger wires only object values between modules.
- `sagikazarmark/daggerverse-beta/k3s` was evaluated as a replacement for the hand-written k3s service: at
  `f6a0cf2` its `kubectl` dependency does not load on beta.30 (legacy `FunctionCachePolicy.Never` spelling), and the
  repository carries no licence, so it is neither installed nor vendored.
- Generated code must not have stray Go copies inside the module: `paths=./...` loads every package under the root.
- One Dagger CLI version owns the default engine container; a different version on the same machine removes it.
  Use `DAGGER_ENGINE=container://<name>` to run side by side.
