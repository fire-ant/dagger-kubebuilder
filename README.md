# dagger-kubebuilder

A kubebuilder controller whose whole lifecycle (generate, lint, test, build, deploy, release) runs on
[Dagger](https://dagger.io) instead of the scaffolded Makefile. [mise](https://mise.jdx.dev) pins the tools.

kubebuilder is still the scaffolder (`PROJECT` and `config/` are its own), but its Makefile, Dockerfile and
devcontainer are gone. The Go steps use the upstream [`dagger.io/go`](https://docs.dagger.io/reference/modules/go)
modules. `Widget` (`demo.example.com/v1alpha1`) is the example API, with a deliberately minimal reconciler: it keeps
an owned ConfigMap in step with `spec.foo` and sets an `Available` condition, just enough for every test layer to
have something to check.

## Quickstart

You need [mise](https://mise.jdx.dev/getting-started.html) and a container runtime (Docker, OrbStack, Podman, ...).

```sh
# once, in your shell rc (bash: `mise activate bash`)
eval "$(mise activate zsh)"
export MISE_ENV=dev            # this repo's own Dagger engine and shell aliases (mise.dev.toml)

cd dagger-kubebuilder && mise trust && mise install
dagger check                   # lint, format, generated-file drift, and every test
scripts/cluster-up.sh          # a local k3s with the controller deployed
export KUBECONFIG=$PWD/.kube/dev.yaml
kubectl apply -k config/samples/
```

`MISE_ENV=dev` matters: a Dagger CLI starting its default engine removes engines from other Dagger versions, so
this repository runs its own (`DAGGER_ENGINE` in [`mise.dev.toml`](mise.dev.toml)). After a Dagger bump, remove the
old one with `docker rm -f dagger-kubebuilder-engine-v<old>` and `docker volume rm dagger-kubebuilder-engine-v<old>`.

## Commands

Everything that runs inside Dagger is `dagger call <verb>`: the `kubebuilder` module is the workspace's main module
(`main = true` in [`dagger.toml`](dagger.toml)), so its functions are top-level commands. The few steps that act on
your machine are short scripts in [`scripts/`](scripts), which need only `dagger` and `kubectl`.

| Task | Command | Replaces |
|---|---|---|
| Regenerate deepcopy, CRDs, RBAC, gofmt | `dagger generate -y` | `make generate manifests fmt` |
| Every check: static gates and tests | `dagger check` (list: `dagger check -l --all`) | `make lint vet test test-e2e` |
| Apply golangci-lint's fixes | `dagger call -y lint-fix` | `make lint-fix` |
| One test layer, or one test | see [Tests](#tests) | `make test` / `make test-e2e` |
| Build the controller image | `dagger call build` | `make docker-build` |
| Load it into your Docker / kind | `IMG=<name> [KIND_CLUSTER=<name>] scripts/image-load.sh` | `make docker-build` + `kind load` |
| Push it | `dagger call publish --address=<registry>/<repo>:<tag>` | `make docker-push` |
| Build / push for amd64 and arm64 | `dagger --env multiarch call images` / `... call publish ...` | `make docker-buildx` |
| Render the installer YAML | `dagger call installer --img=<ref> export --path=dist/install.yaml` | `make build-installer` |
| Local cluster with the controller | `scripts/cluster-up.sh` / `scripts/cluster-down.sh` | kind + `make install deploy` |
| CRDs into your kube context | `scripts/kube.sh install` / `uninstall` | `make install` / `uninstall` |
| Controller into your kube context | `IMG=<ref> scripts/kube.sh deploy` / `undeploy` | `make deploy` / `undeploy` |
| Run the controller on your host | `dagger generate -y && go run ./cmd/main.go` | `make run` |
| Release | push a `v<semver>` tag | |

`dagger call --help` lists every function, `mise tasks` the same scripts as mise tasks. With `MISE_ENV=dev` you
also get shorthands (`dcheck`, `dlint`, `dtest`, `de2e`, `dint`, `dgen`) and `dversions`, which prints each tool's
version.

**Image platform.** Images are built for your engine's platform (arm64 on Apple silicon, amd64 on Intel and CI).
`--env amd64`, `--env arm64` or `--env multiarch` cross-compiles instead (Go cross-compilation, no QEMU); with the
dev layer, `export KUBEBUILDER_PLATFORM=amd64` adds the flag to every `dagger` command. It is opt-in because it is a
second full build.

**kubebuilder scaffolding.** `kubebuilder create api` runs `make generate` unless you pass `--make=false`; regenerate
with `dagger generate -y` instead. `kubebuilder edit` re-scaffolds a Makefile and Dockerfile: delete them again.

## Working with a cluster

`scripts/cluster-up.sh` builds the image from your working tree and runs k3s as a Dagger service on localhost:6443
with the controller deployed. It returns once the manager is Available and writes the kubeconfig to
`.kube/dev.yaml`; your own `kubectl` talks to it like any cluster. No kind, Docker build or registry is involved.

- **After a code change**, run `scripts/cluster-down.sh` and `scripts/cluster-up.sh` again; a warm engine rebuilds
  only what changed.
- **To run the controller on your host** (debugger, fast restarts): `CRDS_ONLY=true scripts/cluster-up.sh`, then
  `go run ./cmd/main.go`.
- **Another port**: `DEV_CLUSTER_PORT=7443`. The build log is `.kube/dev-cluster.log`.
- **Without the script**: `dagger call deploy up --ports 6443:6443` in one terminal, then
  `dagger call kubeconfig export --path .kube/dev.yaml` in another.

**Your own cluster.** Get the image somewhere it can pull from, then apply to your current kube context:

```sh
export IMG=example.com/dagger-kubebuilder:dev
KIND_CLUSTER=kind scripts/image-load.sh      # a local cluster: load the image, no registry
# or: dagger call publish --address=$IMG     # a remote cluster: push it
scripts/kube.sh deploy                       # CRDs, RBAC and the manager
scripts/kube.sh undeploy
```

## Tests

Tests are checks, so `dagger check` runs them with the static gates. Each test layer is a check you can select:

| Layer | Where | Run just this | Covers |
|---|---|---|---|
| Static gates | the whole tree | `dagger check --skip dag+check://go/modules/packages/tests/test --skip dag+check://e2e --skip dag+check://integration/run` | gofmt, golangci-lint, Staticcheck, stale generated files, tool versions vs go.mod |
| Unit | `internal/**/*_test.go` | `dagger check dag+check://go/modules/packages/tests/test` | Reconcile against a real API server (envtest): owned objects, status |
| Integration | [`test/chainsaw`](test/chainsaw) | `dagger check dag+check://integration/run` | Behaviour on a real cluster, in YAML: create, update, drift repair, deletion |
| End-to-end | [`test/e2e`](test/e2e) | `dagger check dag+check://e2e` | The deployment as a whole: restricted PSS, metrics endpoint, sample resource |

The `MISE_ENV=dev` shorthands for these are `dlint`, `dtest`, `dint` and `de2e`. To pick a single test:
`dagger check --go-package internal/controller` (unit tests are one check per Go package) or
`dagger check --kubebuilder-chainsaw-test widget` (one check per directory under `test/chainsaw`).
`dagger call test` still runs every unit test in one `go test ./...`.

**Only what changed re-runs.** Each test check takes only the files it uses: the unit tests their package and its imports, e2e the
image, `config/`, the suite and `go.mod`, a Chainsaw test the image, `config/` and `test/chainsaw`. Dagger caches a
passed check until those change, so on a warm engine a docs-only edit finishes the whole test lane in seconds, and
an edit to a Chainsaw test re-runs the Chainsaw tests only. (All of `test/chainsaw` is one input, so editing one
Chainsaw test re-runs both.)

Integration and e2e each start a throwaway k3s inside Dagger, push the image to an in-graph registry and apply the
rendered installer; nothing touches your kube context. A new Chainsaw test is a new directory of YAML.

## CI and releases

[`ci.yml`](.github/workflows/ci.yml) runs four jobs on `ubuntu-latest`: the static gates (the fast lane above),
and the unit, e2e and Chainsaw tests, each selected by its check link. No Go, kind or mise setup is needed: the
Dagger toolchains read `mise.toml` from the checkout.

Each job starts from a cached Dagger engine state ([`.github/actions/dagger-engine`](.github/actions/dagger-engine/action.yml)),
which an `engine cache` job refreshes on every push to `main`. Warm jobs take about 4 minutes, most of it restoring
the cache. The action also sets the engine's disk policy, because the default one deletes the engine's work after
every call on a runner's small disk.

Next: Dagger is adding `dagger check --since=main` ([dagger/dagger#15325](https://github.com/dagger/dagger/pull/15325),
not released yet), which runs only the checks a change can affect. Because the tests are checks with narrow inputs,
the CI jobs can switch to it once it ships.

**Releasing:**

```sh
git tag v0.1.0 && git push origin v0.1.0
```

[`release.yml`](.github/workflows/release.yml) runs CI, then `dagger call release`, which:

1. publishes the image to `ghcr.io/<owner>/<repo>:<tag>` (amd64; add `--env multiarch` for arm64 too);
2. renders `install.yaml` with the image pinned to its digest;
3. creates the GitHub release with `install.yaml` attached, so users install with `kubectl apply -f <release URL>`.

To check a release before tagging, `dagger --env multiarch call images` builds what it would publish and
`dagger call installer --img=<ref>` renders the YAML.

## Tool versions

[`mise.toml`](mise.toml) is the one place to pin a tool. mise installs it on your machine, and the Dagger toolchain
modules ([`.dagger/toolchains`](.dagger/toolchains), one per tool) read the same file inside Dagger, so your laptop
and CI cannot disagree. A toolchain falls back to its own pinned default when mise.toml has no entry.
To override, from weakest to strongest: a gitignored `.env` (`KUSTOMIZE_VERSION=v5.6.0`), a `version` setting in
`dagger.toml`, or an `--env` overlay.

```sh
$ dagger call kustomize resolved-version
v5.7.1 (mise.toml)
```

- **Downloads are verified.** Defaults are pinned by digest or sha256; any other version is checked against the
  checksum file its release publishes, or built with `go install` (controller-gen) under the Go checksum database.
- **Kubernetes versions must agree.** envtest, k3s and controller-gen must target the same Kubernetes minor as the
  `k8s.io` modules in `go.mod`; `dagger check` fails with what to bump.
- **The upstream linters** (golangci-lint, Staticcheck) don't read mise.toml; set `GOLANGCI_LINT_VERSION` or
  `STATICCHECK_VERSION` in `.env` or a `dagger.toml` setting.

## How it fits together

| Module | Role |
|---|---|
| `go`, `golangci-lint`, `staticcheck` | Upstream `dagger.io/go` modules: `go generate`, the stale-files check, `go build`, the linters |
| `.dagger/toolchains/*` | One tool each (golang, controller-gen, envtest, kustomize, k3s, gh, chainsaw), versioned as above |
| `.dagger/modules/kubebuilder-env` | The Go base: Go, controller-gen and the envtest binaries in one image |
| `.dagger/modules/kubebuilder` | The main module: the verbs above |

The modules are wired together in [`dagger.toml`](dagger.toml) with `dag://` links. Shell that runs inside
containers (the k3s entrypoint, the cluster waits) is plain `.sh` files in
[`.dagger/modules/kubebuilder/scripts`](.dagger/modules/kubebuilder/scripts). Generation comes from the
`//go:generate controller-gen ...` lines in [`generate.go`](generate.go). Three things in that wiring are not obvious:

- **Dagger builds every wired input whenever a module is used**, whichever function you call. Expensive optional
  inputs, like the cross-compiled managers, therefore live in `--env` overlays rather than being wired by default.
- **`kubebuilder-env` is a separate module** because one module cannot both provide the `go` module's base image
  and use the `go` module's build; Dagger rejects that as a cycle.
- **The main module's inputs are named `kustomizeBinary`, `k3sContainer`, ...** because they also show up as
  top-level commands, and an input called `chainsaw` would hide the `chainsaw` toolchain.

## Known gaps

- **The release has not run against GitHub yet.** The GHCR push and `gh release create` run for the first time
  on the first `v*` tag.
- **No SBOM, provenance or signing.** cosign and syft would fit as two more toolchains plus a step in `release`.
- **The Helm chart is not wired in.** kubebuilder's helm plugin is alpha.
- **The dev cluster doesn't hot-reload.** Restart it after a change, or run the controller on your host.
- **The e2e suite skips cert-manager.** `config/default` has no webhooks; scaffold one and k3s needs cert-manager.
- **Each target platform is its own input.** `dagger.io/go` can't hand over several platforms through one link, so
  adding a platform means a new input, a `dagger.toml` line and an entry in `images`.
- **The in-cluster registries use crane, not Dagger's `publish`.** The engine pushes images itself, and it can't
  reach a registry running as a Dagger service (no DNS for it, and it requires HTTPS).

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
