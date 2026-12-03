# dagger-kubebuilder

A prototype of a kubebuilder controller whose lifecycle runs on [Dagger](https://dagger.io) instead of the
scaffolded Makefile, with [mise](https://mise.jdx.dev) pinning the host tools.

kubebuilder stays the scaffolder: `PROJECT` and `config/` are its own, and the Makefile still works. Dagger runs
generation, the generated-files drift gate, envtest, golangci-lint, Staticcheck, the controller image, the
installer and an end-to-end test on k3s, built on the upstream [`dagger.io/go`](https://docs.dagger.io/reference/modules/go)
modules. The `Widget` API (`demo.example.com/v1alpha1`) is the scaffold's example resource. See
[PROTOTYPE.md](PROTOTYPE.md) for the Makefile-to-Dagger mapping and the open gaps.

## Setup

### Prerequisites
- [mise](https://mise.jdx.dev/getting-started.html)
- A container runtime for the Dagger engine (Docker, OrbStack, Podman, ...)

`mise install` puts the pinned tools on the host (below). The Dagger workflow itself needs only `dagger`: there is
no Makefile, Dockerfile, kind or setup-envtest. The host-side steps are short scripts in [`scripts/`](scripts)
(mise tasks point at them: `mise tasks`).

### The verbs

The `kubebuilder` module is the workspace's main module (`main = true` in [`dagger.toml`](dagger.toml)), so its
functions are top-level commands and you never name a module:

```sh
dagger call build                      # the controller image (chain export-image --name <ref>, or use publish)
dagger call test                       # unit tests (envtest); `e2e` and `integration` run on k3s
dagger call deploy up --ports 6443:6443  # a local k3s with the controller deployed (scripts/cluster-up.sh backgrounds it)
dagger call release --version=v0.1.0 ... # publish, pin the installer to the digest, create the GitHub release
dagger check                           # the static gates: format, lint, generated-file drift, version coupling
dagger call --help                     # everything else: installer, crds, publish, images, lint-fix, ...
```

The toolchain modules stay reachable by name (`dagger call chainsaw resolved-version`). Because the main module's
settings are top-level too, they are named `<tool>Binary`/`<tool>Container` so none shadows a module.

### mise

The repository has two mise configs:

| File | Loaded | Holds |
|---|---|---|
| [`mise.toml`](mise.toml) | always | the tool pins (host and Dagger) and the Dagger version |
| [`mise.dev.toml`](mise.dev.toml) | when `MISE_ENV=dev` | local shell conveniences: this repository's own Dagger engine and `d*` aliases |

One-time setup, in your shell rc:

```sh
# ~/.zshrc  (bash: mise activate bash; fish: mise activate fish | source)
eval "$(mise activate zsh)"   # mise's standard hook: applies a directory's mise config on cd
export MISE_ENV=dev           # opt into mise.dev.toml wherever a project ships one
```

Then:

```sh
cd dagger-kubebuilder && mise trust && mise install
dagger version   # v1.0.0-beta.30, the pinned CLI, no `mise exec --` needed
dcheck           # alias for `dagger check`, on this repository's own engine
```

If mise is already activated in your shell (most mise users have done that as part of installing it), the
`MISE_ENV=dev` line is the only addition. It can't replace the hook: an environment variable can't make your
shell run anything, and mise only reads `MISE_ENV` once the hook is running. `MISE_ENV=dev` applies to every
project that has a `mise.dev.toml`; one-off, use `MISE_ENV=dev mise exec -- ...` or `mise -E dev exec -- ...`.

Entering the directory with `MISE_ENV=dev` gives you:

| | |
|---|---|
| `dagger`, `kubebuilder`, `go`, `controller-gen`, `kustomize`, `gh`, `chainsaw` | the pinned versions on `PATH` |
| `DAGGER_ENGINE` | this repository's own engine (see [Development](#development)) |
| `dcheck` | `dagger check`: gofmt, golangci-lint, Staticcheck, drift gate, version coupling |
| `dtest` | `dagger call test`: unit tests (envtest) |
| `dgen` | `dagger generate -y`: deepcopy, CRDs, RBAC, webhooks |
| `de2e` | `dagger call e2e`: the k3s end-to-end test |
| `dint` | `dagger call integration`: the Chainsaw tests |
| `dversions` | each toolchain's resolved version and its source |
| `KUBEBUILDER_PLATFORM` switch | which platforms the controller image is built and published for (below) |

**Choosing the image platform.** By default the controller image is built for your engine's platform: arm64 on
Apple silicon, amd64 on Intel and on CI runners. To build or publish for another, set one variable:

```sh
export KUBEBUILDER_PLATFORM=amd64      # or arm64, or multiarch (both, as one image index)
dagger call publish --address=<registry>/dagger-kubebuilder:dev
```

The dev layer's `dagger` alias turns it into `--env=$KUBEBUILDER_PLATFORM`, which selects the overlay of the same
name in [`dagger.toml`](dagger.toml). Keep it across sessions in a gitignored `mise.local.toml`
(`[env] KUBEBUILDER_PLATFORM = "amd64"`). Without the dev layer, pass `--env amd64` yourself. Tests and checks always
run natively. Cross-compiling is a Go build, no QEMU, but it is a second full build, which is why it is opt-in.

mise removes the variables and aliases when you leave the directory. Without activation, everything still works
through `mise exec -- dagger ...` (add `-E dev` for the engine); editors that don't load your shell rc can use
mise's shims (`mise activate --shims`).

[`mise.toml`](mise.toml) pins:

| Tool | Version | Used by |
|---|---|---|
| `dagger` | `v1.0.0-beta.30` | the host CLI; installed from `dl.dagger.io` with per-platform sha256 checksums |
| `kubebuilder` | `4.10.1` | the host only: scaffolding (`kubebuilder create api`, `create webhook`, ...) |
| `go` | `1.24` | the host and the `golang` toolchain (the Go base for build, test, generate) |
| `go:sigs.k8s.io/controller-tools/cmd/controller-gen` | `0.19.0` | the host and the `controller-gen` toolchain |
| `kustomize` | `5.7.1` | the host and the `kustomize` toolchain (the installer) |
| `gh` | `2.104.0` | the host and the `gh` toolchain (the GitHub release) |
| `aqua:kyverno/chainsaw` | `0.2.15` | the host and the `chainsaw` toolchain (integration tests) |
| `kubectl` | `1.34.13` | the host only: the dev cluster and `scripts/kube.sh` (install, deploy) |

### Tool versions

Each tool the Dagger build uses lives in its own toolchain module under [`.dagger/toolchains`](.dagger/toolchains),
with one `version` setting and a built-in default. Its version resolves, lowest precedence first:

| # | Source | Example | Notes |
|---|---|---|---|
| 1 | The toolchain's default | `defaultVersion` in `.dagger/toolchains/kustomize/main.dang` | Always present: a toolchain works with no mise and no settings. |
| 2 | [`mise.toml`](mise.toml) `[tools]` | `kustomize = "5.7.1"` | Read in-graph from the committed file, so it applies without the mise binary and CI resolves the same version as your laptop. |
| 3 | `.env` (gitignored) | `KUSTOMIZE_VERSION=v5.6.0` | `<MODULE>_VERSION`; enabled by `defaults_from_dotenv` in [`dagger.toml`](dagger.toml). For local experiments. |
| 4 | [`dagger.toml`](dagger.toml) settings | `[modules.kustomize.settings]` `version = "v5.6.0"` | Committed, explicit override. Also `dagger module settings kustomize version v5.6.0`. |
| 5 | `--env` overlays, user config | `[env.ci.modules.kustomize.settings]`, `~/.config/dagger/config.toml` | Situational or per-developer. |

`dagger call <tool> resolved-version` prints the version and which layer it came from:

```sh
$ dagger call kustomize resolved-version
v5.7.1 (mise.toml)
```

| Toolchain | Provides | mise key | `.env` key | Default |
|---|---|---|---|---|
| [`golang`](.dagger/toolchains/golang/main.dang) | Go base image | `go` | `GOLANG_VERSION` | `1.24` |
| [`controller-gen`](.dagger/toolchains/controller-gen/main.dang) | controller-gen binary | `go:sigs.k8s.io/controller-tools/cmd/controller-gen` | `CONTROLLER_GEN_VERSION` | `v0.19.0` |
| [`envtest`](.dagger/toolchains/envtest/main.dang) | etcd, kube-apiserver, kubectl | (not a mise tool) | `ENVTEST_VERSION` | `1.34.1` |
| [`kustomize`](.dagger/toolchains/kustomize/main.dang) | kustomize binary | `kustomize`, `aqua:kubernetes-sigs/kustomize` | `KUSTOMIZE_VERSION` | `v5.7.1` |
| [`k3s`](.dagger/toolchains/k3s/main.dang) | k3s server and kubectl for e2e | (not a mise tool) | `K3S_VERSION` | `v1.34.13-k3s1` |
| [`gh`](.dagger/toolchains/gh/main.dang) | GitHub CLI for the release | `gh`, `aqua:cli/cli` | `GH_VERSION` | `2.104.0` |
| [`chainsaw`](.dagger/toolchains/chainsaw/main.dang) | Chainsaw for integration tests | `aqua:kyverno/chainsaw` | `CHAINSAW_VERSION` | `0.2.15` |
| `golangci-lint` (upstream) | golangci-lint | not read | `GOLANGCI_LINT_VERSION` | the module's |
| `staticcheck` (upstream) | Staticcheck | not read | `STATICCHECK_VERSION` | the module's |

Rules worth knowing:

- **Integrity.** Each default version is pinned by digest or sha256. Any other version is checked against the
  checksum file its upstream release publishes (kustomize `checksums.txt`, envtest `.sha512`, gh
  `gh_<version>_checksums.txt`, chainsaw `checksums.txt`), and the build fails
  if that does not match or the release does not exist. controller-gen is built with `go install`, so the Go
  checksum database verifies every version. Images selected by tag (`golang`, `k3s` overrides) are pinned to a
  digest in [`dagger.lock`](dagger.lock) the first time they resolve; commit that change.
- **Kubernetes versions must agree.** envtest, k3s and controller-gen each have a `matches-go-mod` check: the
  Kubernetes minor they target (for controller-gen, read from controller-tools' own `go.mod` at the resolved tag)
  must equal that of the `k8s.io` modules in [`go.mod`](go.mod). Bumping controller-runtime without the tools,
  or one tool without the others, fails `dagger check` with what to bump.
- **mise pins Dagger cannot read raise.** A `[tools."x"]` table, an array or `latest` fails the build rather than
  silently falling back to the default, so the host and the Dagger build cannot drift apart unnoticed.
- **Only the repository's `mise.toml` is read.** `mise.local.toml`, parent-directory and global mise configs can
  change what the host runs without the Dagger build seeing it; put shared pins in `mise.toml`.
- **`.env` is strict.** `${VAR}` expands against your shell, but an unset `${VAR}` is an error for every Dagger
  command; use `${VAR:-default}`. A `dagger.toml` setting always beats `.env`.
- **`GO_VERSION` does nothing**: it is the upstream `go` module's setting, ignored because its `base` is wired
  to `kubebuilder-env`. Use `GOLANG_VERSION`.
- **The upstream linters don't read mise.toml.** Their `version` is a plain string setting, and Dagger can only
  wire object values between modules; set them in `.env` or `dagger.toml`.

### Dagger modules

[`dagger.toml`](dagger.toml) is the Dagger workspace; [`dagger.lock`](dagger.lock) pins the upstream modules and
any image resolved by tag.

| Module | Source | Role |
|---|---|---|
| `go` | `dagger.io/go` | Discovers the Go module; runs `go test` (envtest), `go generate`, the generated-files `stale` check and `go build`. `base = dag://kubebuilder-env/base`; `config/` and `hack/boilerplate.go.txt` are mounted with the source. |
| `golangci-lint` | `dagger.io/go/golangci-lint` | Lints with the scaffold's [`.golangci.yml`](.golangci.yml). |
| `staticcheck` | `dagger.io/go/staticcheck` | Staticcheck rooted at [`staticcheck.conf`](staticcheck.conf) (Ginkgo/Gomega dot imports allowed). |
| `golang`, `controller-gen`, `envtest`, `kustomize`, `k3s`, `gh`, `chainsaw` | [`.dagger/toolchains`](.dagger/toolchains) | One tool each, versioned as above. `mise-pin` is their shared mise.toml reader (a dependency, not installed). |
| `kubebuilder-env` | [`.dagger/modules/kubebuilder-env`](.dagger/modules/kubebuilder-env/main.dang) | The Go base: `golang`, `controller-gen` and `envtest` wired in as settings, cgo off, `KUBEBUILDER_ASSETS` set. Pins nothing itself. |
| `kubebuilder` | [`.dagger/modules/kubebuilder`](.dagger/modules/kubebuilder/main.dang) | The controller image (engine platform; linux/amd64 + linux/arm64 with `--env multiarch`), the installer YAML, the k3s e2e, publish and release. The managers are wired to `dagger.io/go`'s builds of `cmd` (one link per platform), the Go base from `kubebuilder-env`, and `kustomize`/`k3s`/`gh`/`chainsaw` from their toolchains (as `kustomizeBinary`, `k3sContainer`, `ghBinary`, `chainsawBinary`). The main module: its functions are the top-level verbs. |

Generation is driven by `//go:generate controller-gen ...` directives in [`generate.go`](generate.go). They run
the same commands as `make generate` and `make manifests`.

## Development

kubebuilder's Makefile and Dockerfile are gone: every target is a Dagger command or, for the few steps that act on
your host (background the dev cluster, apply to your kube context, `kind load`), a short script in
[`scripts/`](scripts) built on one. The scripts need only `dagger` and `kubectl` on `PATH`, not mise; the mise tasks
(`mise run cluster:up`, `install`, `deploy`, ...; `mise tasks` lists them) are shortcuts to the same commands. The
last column is the kubebuilder target each replaces, for readers coming from kubebuilder's docs.

| Task | Command | Replaces |
|---|---|---|
| Regenerate deepcopy, CRDs, RBAC, webhooks and gofmt | `dagger generate -y` | `make generate manifests fmt` |
| Static gates: gofmt, golangci-lint, Staticcheck, generated-file drift, version coupling | `dagger check` | `make lint` (no drift check) |
| List every check | `dagger check -l --all` | |
| Unit tests (envtest) | `dagger call test` | `make test` |
| Run only the linters | `dagger check --check=lint` | `make lint` |
| Apply golangci-lint's fixes | `dagger call -y lint-fix` | `make lint-fix` |
| Build the manager binary | `dagger call go modules packages binary --go-module=. export --path=bin/` | `make build` |
| Build the controller image | `dagger call build` | `make docker-build` |
| Push the controller image | `dagger call publish --address=<registry>/dagger-kubebuilder:tag` | `make docker-push` |
| Load it into your host's image store (and kind) | `IMG=<name> [KIND_CLUSTER=<name>] scripts/image-load.sh` | `make docker-build` + `kind load docker-image` |
| Build it for linux/amd64 and linux/arm64 | `dagger --env multiarch call builds` | `make docker-buildx` (without the push) |
| Push the multi-platform image | `dagger --env multiarch call publish --address=<registry>/dagger-kubebuilder:tag` | `make docker-buildx` |
| Render the installer | `dagger call installer --img=<registry>/dagger-kubebuilder:tag export --path=dist/install.yaml` | `make build-installer IMG=...` |
| Local cluster with the controller deployed | `scripts/cluster-up.sh` / `scripts/cluster-down.sh` | kind + `make docker-build install deploy` |
| Install the CRDs into your current kube context | `scripts/kube.sh install` / `uninstall` | `make install` / `make uninstall` |
| Deploy the controller to your current kube context | `IMG=<ref> scripts/kube.sh deploy` / `undeploy` | `make deploy` / `make undeploy` |
| Run the controller on your host | `dagger generate -y && go run ./cmd/main.go` | `make run` |
| End-to-end test on k3s | `dagger call e2e` | `make test-e2e` (kind) |
| Integration tests (Chainsaw) on k3s | `dagger call integration` | |
| Rehearse the release locally (no credentials) | `dagger call release-rehearsal` | |
| Release | push a `v<semver>` tag (see [Releasing](#releasing)) | |

`dagger check` fails when generated files are out of date, so a changed API type or `+kubebuilder:rbac` marker
without a `dagger generate -y` is caught. The e2e pushes the image to an in-engine registry, starts k3s 1.34
as a Dagger service and runs kubebuilder's own Go e2e suite ([`test/e2e`](test/e2e)) against it: the manager
runs under the restricted Pod Security profile, the metrics endpoint serves to an authorised client, and the
sample `Widget` round-trips. The suite tests a build rather than making one: it requires `E2E_IMAGE` and
`E2E_INSTALLER`, which `dagger call e2e` sets, and fails fast without them. Nothing touches your kube context.

This repository runs on its own Dagger engine. A Dagger CLI that starts the default engine removes every
other `dagger-engine-*` container, so two projects on different Dagger versions keep killing each other's engine
mid-run. With `MISE_ENV=dev`, [`mise.dev.toml`](mise.dev.toml) sets `DAGGER_ENGINE` to an engine named
`dagger-kubebuilder-engine-v<version>`, which the CLI provisions on first use and other versions never remove.
Without it (or with `DAGGER_ENGINE= dagger ...`) the CLI uses its default engine.
After a Dagger bump, remove the previous engine: `docker rm -f dagger-kubebuilder-engine-v<old>` and
`docker volume rm dagger-kubebuilder-engine-v<old>`.

### Test layers

| Layer | Where | Runs with | Tests |
|---|---|---|---|
| Static gates | the whole tree | `dagger check` | Not tests: gofmt, golangci-lint, Staticcheck, generated-file drift and version coupling, which fail fast on the code itself |
| Unit (envtest) | `internal/**/*_test.go` | `dagger call test` | Reconcile against a real API server, no kubelet: owned objects, status, ownership |
| Integration (Chainsaw) | [`test/chainsaw/<name>/chainsaw-test.yaml`](test/chainsaw) | `dagger call integration` | Black-box behaviour on a real cluster, declared in YAML: create, update, drift repair, deletion and garbage collection |
| End-to-end (Go) | [`test/e2e`](test/e2e) | `dagger call e2e` | The deployment as a whole: restricted PSS, metrics endpoint, sample resource |

`integration` and `e2e` share one cluster setup: k3s as a Dagger service, the image served from an in-graph
registry, the rendered installer. `integration` applies the installer, waits for every Deployment labelled
`control-plane: controller-manager` to be Available, then runs every Chainsaw test; Chainsaw gives each test its own
namespace and cleans it up. Adding a test is adding a directory of YAML, with no change to the Dagger module. The
Widget reconciler is deliberately minimal (an owned ConfigMap mirroring `spec.foo` and an `Available` condition),
just enough behaviour for each layer to exercise; a real controller replaces it and its tests.

## CI

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs four jobs with the
[Dagger GitHub Action](https://github.com/dagger/dagger-for-github), pinned by commit: `dagger check`, and
`dagger call kubebuilder` `test`, `e2e` and `integration`; on `main` an `engine cache` job
also refreshes the cached engine state the others start from ([CI speed](#ci-speed)). `DAGGER_VERSION` must match
the `dagger` pin in `mise.toml`. No Go, kind or mise setup steps are needed on the runner: the toolchains read
`mise.toml` from the checkout.

### CI speed

A GitHub-hosted job starts with an empty Dagger engine, so without help every job builds cold: images,
`dagger.io/go`'s per-package compiles of controller-runtime and its Kubernetes dependencies, the linters' analysis
of the same, and the downloads. Three things keep CI warm and small:

- **Cached engine state.** On every push to `main`, the `engine cache (main)` job restores the previous engine
  state, runs every Dagger call CI runs on one engine, stops it, and saves its volume (GNU tar with xattrs, zstd)
  to the GitHub Actions cache. Every CI job, pull requests included, first runs
  [`.github/actions/dagger-engine`](.github/actions/dagger-engine/action.yml): it restores the newest entry for the
  pinned Dagger version into a Docker volume and points `DAGGER_ENGINE` at an engine on it, so only what a change
  touches rebuilds. Pull requests only restore. The action also gives the engine a CI disk policy
  (`~/.config/dagger/engine.json`, which the CLI mounts into the engine it starts): by default the engine
  garbage-collects after every call until 20% of the disk is free, which a hosted runner never has, so it would
  discard its own work between calls. A miss, or a new Dagger version, means building cold. The job
  summaries report the state's size and the restore time. GitHub keeps 10 GB of cache per repository and evicts
  entries unused for 7 days.
- **Wire only what every function needs.** A module constructs, and so builds, all its wired settings for any
  call. Heavy optional inputs belong in an `--env` overlay (as the cross-compiled managers do) or a separate module.
- **Prefer published, checksum-pinned binaries to source builds** for tools (controller-gen, kustomize, gh,
  chainsaw), so a cold job compiles only the project's own code.

Dagger's own answer to shared caching is a persistent engine: Dagger Cloud (`dagger check --engine=cloud`, Cloud
Checks) or a self-hosted runner whose engine survives between jobs. See
[Share a Go build cache in CI](https://dagger.io/learn/share-go-build-cache-ci/).

## Releasing

```sh
git tag v0.1.0 && git push origin v0.1.0
```

[`.github/workflows/release.yml`](.github/workflows/release.yml) runs the whole of `ci.yml` for the tag, then
`dagger call release`, which:

1. builds the manager for the runner's platform (linux/amd64 on `ubuntu-latest`) and publishes the image as
   `ghcr.io/<owner>/<repo>:<tag>` with the built-in `GITHUB_TOKEN`;
2. renders `install.yaml` with the image pinned to the pushed digest (`...:<tag>@sha256:...`), so the YAML you ship
   cannot drift from the image you pushed;
3. creates the GitHub release for the tag with generated notes and `install.yaml` attached.

Users then install with `kubectl apply -f https://github.com/<owner>/<repo>/releases/download/<tag>/install.yaml`.
The release runs only on a tag; pull requests do not rehearse it. To try steps 1 and 2 without credentials,
`dagger call release-rehearsal` pushes the image to an in-graph registry with crane and renders the
digest-pinned installer. In a private repository the GHCR package is private too.

**Multi-arch.** `--env multiarch` (or `--env amd64` / `--env arm64`, env overlays in [`dagger.toml`](dagger.toml);
`KUBEBUILDER_PLATFORM` with the mise dev layer) cross-compiles the manager with `dagger.io/go`, with no QEMU or
buildx, and `images`, `publish`, `release` and `release-rehearsal` build or push those platforms, several as one
image index. It is opt-in because a Dagger module builds every wired setting whenever it is constructed, whichever
function is called; wired by default, the two cross builds were added to every e2e and integration run. To release multi-arch by hand:
`dagger --env multiarch call release --version=v0.1.0 --password=env://GHCR_TOKEN --github-token=env://GH_TOKEN`.
To make CI release multi-arch, add `--env multiarch` to the release step's `dagger` flags (it costs two
cross-compiles on that job only), or add an arm64 runner job.

## Working with a cluster

kubebuilder's own docs deploy with kind and the Makefile. Here a cluster is a Dagger service: k3s, exposed on
localhost, with the controller built from your working tree already deployed. Your pinned `kubectl` (mise) talks to
it like any cluster; no kind, docker build or image push is involved.

```sh
scripts/cluster-up.sh                      # builds the image, starts k3s in the background, waits for the manager
export KUBECONFIG=$PWD/.kube/dev.yaml
kubectl apply -k config/samples/           # create instances of your API
kubectl get widgets,configmaps
kubectl delete -k config/samples/
scripts/cluster-down.sh
```

- **Iterate.** The cluster runs the image built when it started: after a code change, `scripts/cluster-down.sh` and
  `scripts/cluster-up.sh` again (a warm engine rebuilds only what changed).
- **Run the controller on your host instead**, for a debugger or fast restarts: `CRDS_ONLY=true scripts/cluster-up.sh`
  installs only the CRDs, then `go run ./cmd/main.go` (with `KUBECONFIG` as above) runs the manager against it.
- **Another port**: `DEV_CLUSTER_PORT=7443 scripts/cluster-up.sh`. The build and service output goes to
  `.kube/dev-cluster.log`.
- **How it works.** The readiness logic is in Dagger: `dagger call deploy` is the k3s service, and it publishes
  its kubeconfig only once its node is Ready and (when deployed) the manager is Available. The script only keeps
  `dagger call deploy up --ports 6443:6443` running in the background and polls
  `dagger call kubeconfig` until that kubeconfig reaches the API server.

**Your own cluster** works through your current kube context. The cluster has to be able to pull the image:

```sh
# A local cluster (kind, Docker Desktop, OrbStack): load the image into the host's image store, no registry.
# image-load.sh runs `dagger call build export-image --name $IMG`, then `kind load` if KIND_CLUSTER is set.
export IMG=example.com/dagger-kubebuilder:dev
KIND_CLUSTER=kind scripts/image-load.sh

# A remote cluster: push to a registry it can pull from instead.
dagger call publish --address=<registry>/dagger-kubebuilder:tag && export IMG=<registry>/dagger-kubebuilder:tag

scripts/kube.sh install              # CRDs only: `dagger call crds contents | kubectl apply ...`
scripts/kube.sh deploy               # CRDs, RBAC and the manager, with $IMG
scripts/kube.sh undeploy && scripts/kube.sh uninstall
```

> **NOTE**: If you encounter RBAC errors, you may need to grant yourself cluster-admin privileges or be logged in
> as admin.

**kubebuilder's scaffolding commands** run `make generate` by default. Pass `--make=false` and regenerate with
Dagger instead: `kubebuilder create api --group demo --version v1alpha1 --kind Gadget --make=false && dagger generate -y`.
`kubebuilder edit`/`alpha generate` re-scaffold a Makefile and Dockerfile; delete them again.

## Project distribution

- **A YAML bundle.** `dagger call installer --img=<registry>/dagger-kubebuilder:tag export
  --path=dist/install.yaml`, or tag a release and let [Releasing](#releasing) attach a digest-pinned `install.yaml`
  to the GitHub release; users run `kubectl apply -f <URL>`.
- **A Helm chart.** `kubebuilder edit --plugins=helm/v2-alpha` generates `dist/chart` (alpha; re-run with `--force`
  after API changes and re-apply any custom values). Not wired into Dagger yet.

## Contributing

`mise tasks` lists the host-side tasks, `dagger call --help` the Dagger functions, and `dagger check -l` the
checks.

More information can be found via the [Kubebuilder Documentation](https://book.kubebuilder.io/introduction.html)

## License

Copyright 2026.

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.

