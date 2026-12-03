# Prototype: kubebuilder lifecycle on Dagger

kubebuilder stays the scaffolder: `PROJECT` and `config/` are its own. Its Makefile, Dockerfile and devcontainer
are removed: every Makefile target is a Dagger function, check or generator, or, where it acts on your own kube
context or source tree, a mise task built on one. A local cluster is a Dagger service too. Dagger also adds a
release the Makefile never had. It uses the upstream `dagger.io/go` modules wherever they cover a step.

## Layout

| Piece | Role |
|---|---|
| `mise.toml` | Pins the Dagger CLI (v1.0.0-beta.30), kubebuilder, Go, controller-gen and kustomize for the host; the Dagger toolchains read the same pins in-graph |
| `dagger.toml` / `dagger.lock` | Installs the upstream Go modules (v0.5.0), the toolchains and the two composition modules, and wires them together (`go.base`, `kubebuilder-env.*`, `kubebuilder.*`); `defaults_from_dotenv` enables `.env` overrides |
| `.dagger/toolchains/{golang,controller-gen,envtest,kustomize,k3s,gh,chainsaw}` | One tool each: a `version` setting resolved setting > mise.toml > default, defaults pinned by digest/sha256, other versions checked against the publisher's checksum file. envtest, k3s and controller-gen each check their Kubernetes minor against go.mod |
| `.dagger/toolchains/mise-pin` | The shared in-graph mise.toml and go.mod reader (a dependency of the toolchains); raises on pins it cannot read |
| `.dagger/modules/kubebuilder-env` | The Go base, composed from the wired `golang`, `controller-gen` and `envtest` toolchains; pins nothing |
| `.dagger/modules/kubebuilder` | `image`, `images`, `installer`, `publish`, `e2e`, `release-rehearsal`, `release`, with the managers (engine platform; linux/amd64 and linux/arm64 under `--env multiarch`), Go base, kustomize, k3s and gh wired in; the runtime, registry and crane images by digest |
| `generate.go` | `make generate` and `make manifests` as root `//go:generate controller-gen ... paths=./...` directives |
| `staticcheck.conf` | Roots the Staticcheck project; default checks with the Ginkgo/Gomega dot imports whitelisted |
| `.github/workflows/ci.yml` | `dagger check` and `dagger call kubebuilder` `test`, `e2e`, `integration` through `dagger/dagger-for-github`, each on the cached engine state; on main, `engine cache` refreshes that state |
| `.github/workflows/release.yml` | On a `v*` tag: all of ci.yml, then `dagger call kubebuilder release` (GHCR + GitHub release) |
| `test/chainsaw` | Chainsaw integration tests: the manager is available; a Widget's create, update, drift repair and deletion |
| `internal/controller` | A deliberately minimal reconciler (owned ConfigMap mirroring `spec.foo`, `Available` condition) so every test layer has behaviour to check; not a goal in itself |
| `test/e2e` | kubebuilder's scaffolded Go e2e suite, made to test a prebuilt image and installer (`E2E_IMAGE`, `E2E_INSTALLER`, both required; the kind/make path is removed) |

`kubebuilder-env` is separate from `kubebuilder` because a module cannot both supply the go module's `base` and
consume the go module's build: Dagger rejects that wiring as a recursive call.

## Makefile → Dagger

| Make target | Dagger | Status |
|---|---|---|
| `generate`, `manifests` | `dagger generate -y` | Byte-identical to make output, verified with an API + RBAC change and with a deleted deepcopy file |
| (none: "forgot make manifests") | `dagger check` → `go/.../generate/stale` | Fails on drift, verified |
| `setup-envtest`, `test` | `dagger call kubebuilder test` (`go test ./...` in the kubebuilder Go base) | Passes; control plane is a checksum-pinned asset, no runtime download. Not a check: `dagger.io/go`'s test check is skipped (`check.skip` in dagger.toml) so `dagger check` holds only static gates |
| `lint` (golangci-lint) | `dagger check` → `golangci-lint/projects/lint` | Passes with the scaffold's `.golangci.yml` (the module bundles its own golangci-lint, newer than the Makefile's v2.5.0) |
| (none) | `dagger check` → `staticcheck/projects/lint` | Passes |
| `fmt` | `dagger generate -y` → `kubebuilder/fmt`; `dagger check` → `kubebuilder/fmt/stale` | gofmt as a generator: rewrites on generate, fails the check while a file is unformatted (verified both ways) |
| `vet` | covered by golangci-lint's `govet` linter | Passes |
| `lint-fix` | `dagger call -y kubebuilder lint-fix` (golangci-lint `--fix` in its pinned image, returned as a changeset the CLI applies) | Verified: a misspelling and a gofmt issue fixed in the working tree; no host golangci-lint |
| `build` | `dagger call go modules packages binary --go-module=. export --path=bin/` | Works (binary named `cmd` after the package) |
| `docker-build` | `dagger call kubebuilder image` | Ships the `dagger.io/go` binary on distroless nonroot; `/manager --help` runs, so it is static |
| `docker-buildx` | `dagger --env multiarch call kubebuilder images` / `publish --address=...` | linux/amd64 + linux/arm64 cross-compiled by `dagger.io/go` (`platforms` collection, one `dag://` link per platform), each on that platform's distroless base; no QEMU or buildx. Opt-in: CI builds and publishes the runner's platform only. Verified by the rehearsal: one index, each platform's image config has its architecture |
| `docker-push` | `dagger call kubebuilder publish --address=...` | `Container.publish` with the platform variants; returns `ref@digest`. Exercised against GHCR only by a real release |
| `build-installer` | `dagger call kubebuilder installer --img=...` | Byte-identical to `make build-installer IMG=...`; accepts `repo:tag@sha256:...`; does not edit `config/manager/kustomization.yaml` |
| `test-e2e` | `dagger call kubebuilder e2e` | Runs the scaffolded Go suite on k3s 1.34: 3/3 specs (manager running under restricted PSS, metrics endpoint serving to an authorised client, sample `Widget` round-trip) |
| (none) | `dagger call kubebuilder integration` | Passes: 2 Chainsaw tests on k3s (manager available; Widget create, update, drift repair, delete + GC). Verified to fail on a wrong assertion |
| (none) | `dagger call kubebuilder release-rehearsal` | Passes: the release's publish and installer steps against an in-graph registry. Local only: CI no longer runs it; the real release runs on a `v*` tag |
| (none) | `release.yml` → `dagger call kubebuilder release` | Publish to GHCR, installer pinned to the pushed digest, GitHub release with `install.yaml` (via the `gh` toolchain). Version guard verified; not yet run against GitHub (no tag pushed) |
| (none: version drift) | `dagger check` → `{envtest,k3s,controller-gen}/matches-go-mod` | Fails when a tool's Kubernetes minor differs from go.mod's `k8s.io` modules; verified with 1.33 overrides of all three |
| `install` / `uninstall` | `scripts/kube.sh install` / `uninstall`: `kubebuilder crds`, applied with the pinned kubectl | Verified on a throwaway kind cluster |
| `deploy` / `undeploy` | `IMG=... scripts/kube.sh deploy` / `undeploy`: `kubebuilder installer`, applied with the pinned kubectl | Verified on kind: manager rolled out, sample reconciled |
| `docker-build` + `kind load` | `IMG=... KIND_CLUSTER=... scripts/image-load.sh`: `Container.exportImage` into the host image store, then `kind load` | Verified on kind: loaded, deployed, rolled out; no registry |
| `run` | `dagger generate -y && go run ./cmd/main.go` against your kube context | Verified against the dev cluster with `DEPLOY=false` |
| kind + `docker-build`/`install`/`deploy` for local work | `scripts/cluster-up.sh` → `kubebuilder dev-cluster` (k3s service, `up --ports 6443:6443`; publishes its kubeconfig once node and manager are ready) + `dev-kubeconfig` | Verified: host kubectl 1.34.13 against k3s 1.34.13, `kubectl apply -k config/samples` reconciled by the deployed controller |

## Known gaps

Closed in this round: multi-arch publish (`docker-buildx`), a release, the kind-based Go suite (now run on k3s),
and the Kubernetes version coupling between go.mod, envtest, k3s and controller-gen.

Added since: Chainsaw integration tests (`kubebuilder integration`), sharing the e2e's cluster setup; the Makefile,
Dockerfile and devcontainer removed, with a Dagger dev cluster and short scripts in `scripts/` for the host-side
targets (no logic in mise tasks, which only point at the scripts; readiness waits and lint-fix live in Dagger).

Remaining, by design or by a Dagger limitation:

- **Wired settings are built eagerly.** Constructing a module builds every wired setting, whichever function runs,
  so heavy optional inputs (the cross-compiled managers) live in the `multiarch` env overlay. Measured cold: wiring
  them by default added about 80s locally to every kubebuilder call, more on a 2-core runner.
- **CI builds cold.** GitHub-hosted runners start with an empty engine; caching across jobs needs Dagger Cloud or a
  persistent engine (README, "CI speed").
- **The release has not run against GitHub yet.** CI does not rehearse it; `release` rejects a non-semver version
  before pushing, but the GHCR push with `GITHUB_TOKEN` and `gh release create` run only when the first `v*` tag is
  pushed. `release-rehearsal` covers the image push and digest-pinned installer locally.
- **No SBOM, provenance or signing.** cosign keyless signing (GitHub OIDC) and a syft SBOM fit as two more mise-pinned
  toolchains plus a step in `release`. A Helm chart is left out while kubebuilder's helm plugin is alpha.
- **The in-graph registries use crane, not `Container.publish`.** The engine performs `publish` itself: it cannot
  resolve a Dagger service's hostname and requires HTTPS (verified: `lookup <service>: no such host`). The e2e and
  the rehearsal therefore push an OCI tarball with crane from inside a container; `publish` and `release` use
  `Container.publish`. The index the rehearsal pushes has the digest of the index Dagger built, but the
  `withRegistryAuth` + `publish` path itself is exercised only by a real release.
- **kubebuilder re-scaffolds what was removed.** `kubebuilder create api` runs `make generate` unless given
  `--make=false`; `kubebuilder edit` / `alpha generate` write a Makefile and Dockerfile again.
- **The dev cluster restarts to pick up changes.** `cluster-up.sh` deploys the image built at start; there is no
  watch-and-redeploy loop. `DEPLOY=false` + `go run ./cmd/main.go` is the fast inner loop.
- **The e2e suite still installs nothing from cert-manager.** `CERT_MANAGER_INSTALL_SKIP=true` is set because
  `config/default` has no webhooks or certificates. Scaffold a webhook and the e2e needs cert-manager in k3s.
- **`dagger.io/go` cannot hand over several platforms through one link.** `platforms/binary` with two `go-platform`
  keys is ambiguous ("matches 2 artifacts"), so each release platform is its own setting. Adding a platform means
  a setting, a `dagger.toml` line and an entry in `images`.
- **mise.lock is not read.** The repository has no lock, and one would cover only kustomize and gh (not the `go:`
  backend or image-based tools). Versions other than a toolchain's default are verified against the publisher's
  checksum file instead.
- **The upstream linters take versions from `.env` / `dagger.toml` only.** Their `version` is a string setting and
  Dagger wires only object values between modules.
- `sagikazarmark/daggerverse-beta/k3s` was evaluated as a replacement for the hand-written k3s service: at
  `f6a0cf2` its `kubectl` dependency does not load on beta.30 (legacy `FunctionCachePolicy.Never` spelling), and the
  repository carries no licence, so it is neither installed nor vendored.
- Generated code must not have stray Go copies inside the module: `paths=./...` loads every package under the root.
- One Dagger CLI version owns the default engine container; a different version on the same machine removes it.
  `MISE_ENV=dev` gives this repository its own engine (`DAGGER_ENGINE=image://...` in `mise.dev.toml`).
