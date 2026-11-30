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

Go, controller-gen, setup-envtest, kustomize, kind and docker are **not** needed on the host for the Dagger
workflow.

### mise

[`mise.toml`](mise.toml) pins the two host tools:

| Tool | Version | Why |
|---|---|---|
| `dagger` | `v1.0.0-beta.30` | Latest beta; `dagger.io/go` needs beta.26 or later. Installed from `dl.dagger.io` with per-platform sha256 checksums |
| `kubebuilder` | `4.10.1` | Scaffolding only (`kubebuilder create api`, `create webhook`, ...) |

Activate mise in your shell once, so `cd`-ing into the repo puts the pinned `dagger` and `kubebuilder` on
`PATH` and you can run them directly instead of through `mise exec --`:

```sh
echo 'eval "$(mise activate zsh)"' >> ~/.zshrc   # bash: mise activate bash; fish: mise activate fish | source
exec zsh
cd dagger-kubebuilder && mise trust && mise install
dagger version                                     # v1.0.0-beta.30
```

Editors and other non-interactive tools that don't load your shell rc can use mise's shims instead
(`mise activate --shims`). `mise exec -- dagger ...` keeps working everywhere without activation.

### Dagger

[`dagger.toml`](dagger.toml) is the Dagger workspace; [`dagger.lock`](dagger.lock) pins the upstream modules. It
installs:

| Module | Source | Role |
|---|---|---|
| `go` | `dagger.io/go` | Discovers the Go module; runs `go test` (envtest), `go generate`, the generated-files `stale` check and `go build`. Its `base` is wired to `dag://kubebuilder-env/base`; `config/` and `hack/boilerplate.go.txt` are mounted with the source. |
| `golangci-lint` | `dagger.io/go/golangci-lint` | Lints with the scaffold's [`.golangci.yml`](.golangci.yml) (the module bundles its own golangci-lint version). |
| `staticcheck` | `dagger.io/go/staticcheck` | Runs Staticcheck rooted at [`staticcheck.conf`](staticcheck.conf) (Ginkgo/Gomega dot imports allowed). |
| `kubebuilder-env` | [`.dagger/modules/kubebuilder-env`](.dagger/modules/kubebuilder-env/main.dang) | The Makefile's tool downloads as one pinned Go base: golang:1.24-alpine by digest, controller-gen v0.19.0 and the envtest 1.34.1 control plane (sha256-pinned, `KUBEBUILDER_ASSETS` set). |
| `kubebuilder` | [`.dagger/modules/kubebuilder`](.dagger/modules/kubebuilder/main.dang) | The controller image, the installer YAML and the k3s e2e. Its `manager` setting is wired to `dag://go/modules/packages/binary?go-module=.&go-package=cmd`, so the image ships the binary `dagger.io/go` built. |

Generation is driven by `//go:generate controller-gen ...` directives in [`generate.go`](generate.go). They run
the same commands as `make generate` and `make manifests`.

## Development

| Task | Dagger | Makefile equivalent |
|---|---|---|
| Regenerate deepcopy, CRDs, RBAC and webhooks | `dagger generate -y` | `make generate manifests` |
| Tests, drift gate, golangci-lint and Staticcheck | `dagger check` | `make test lint` (no drift check) |
| List every check | `dagger check -l --all` | |
| Run only the tests | `dagger check --go --check=test` | |
| Run only the linters | `dagger check --check=lint` | `make lint` |
| Build the manager binary | `dagger call go modules packages binary --go-module=. export --path=bin/` | `make build` |
| Build the controller image | `dagger call kubebuilder image` | `make docker-build` |
| Push the controller image | `dagger call kubebuilder image publish --address=<registry>/dagger-kubebuilder:tag` | `make docker-push` |
| Render the installer | `dagger call kubebuilder installer --img=<registry>/dagger-kubebuilder:tag export --path=dist/install.yaml` | `make build-installer IMG=...` |
| End-to-end test on k3s | `dagger call kubebuilder e2e` | `make test-e2e` (kind) |

`dagger check` fails when generated files are out of date, so a changed API type or `+kubebuilder:rbac` marker
without a `dagger generate -y` is caught. The e2e pushes the image to an in-engine registry, starts k3s 1.34
as a Dagger service, applies the installer, waits for the manager and applies the sample `Widget`; nothing
touches your kube context. `make run` against your own cluster and debugger sessions stay on the host by design.

Only one Dagger CLI version can own the default engine container: starting a different version removes the
other's `dagger-engine-*` container. If another project on the same machine uses another Dagger version, run
this one against a separately named engine with `DAGGER_ENGINE=container://<name>`.

## CI

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs two jobs with the
[Dagger GitHub Action](https://github.com/dagger/dagger-for-github), pinned by commit: `dagger check` and
`dagger call kubebuilder e2e`. Its `version` must match the `dagger` pin in `mise.toml`. No Go, kind or docker
setup steps are needed on the runner.

## Kubebuilder workflows

The sections below are kubebuilder's own and use the Makefile, which still works alongside Dagger. Each has a
Dagger equivalent in the Development table above.

### Prerequisites (Makefile)
- go version v1.24.6+
- docker version 17.03+.
- kubectl version v1.11.3+.
- Access to a Kubernetes v1.11.3+ cluster.

### To Deploy on the cluster
**Build and push your image to the location specified by `IMG`:**

```sh
make docker-build docker-push IMG=<some-registry>/dagger-kubebuilder:tag
```

**NOTE:** This image ought to be published in the personal registry you specified.
And it is required to have access to pull the image from the working environment.
Make sure you have the proper permission to the registry if the above commands don’t work.

**Install the CRDs into the cluster:**

```sh
make install
```

**Deploy the Manager to the cluster with the image specified by `IMG`:**

```sh
make deploy IMG=<some-registry>/dagger-kubebuilder:tag
```

> **NOTE**: If you encounter RBAC errors, you may need to grant yourself cluster-admin
privileges or be logged in as admin.

**Create instances of your solution**
You can apply the samples (examples) from the config/sample:

```sh
kubectl apply -k config/samples/
```

>**NOTE**: Ensure that the samples has default values to test it out.

### To Uninstall
**Delete the instances (CRs) from the cluster:**

```sh
kubectl delete -k config/samples/
```

**Delete the APIs(CRDs) from the cluster:**

```sh
make uninstall
```

**UnDeploy the controller from the cluster:**

```sh
make undeploy
```

## Project Distribution

Following the options to release and provide this solution to the users.

### By providing a bundle with all YAML files

1. Build the installer for the image built and published in the registry:

```sh
make build-installer IMG=<some-registry>/dagger-kubebuilder:tag
```

**NOTE:** The makefile target mentioned above generates an 'install.yaml'
file in the dist directory. This file contains all the resources built
with Kustomize, which are necessary to install this project without its
dependencies.

2. Using the installer

Users can just run 'kubectl apply -f <URL for YAML BUNDLE>' to install
the project, i.e.:

```sh
kubectl apply -f https://raw.githubusercontent.com/<org>/dagger-kubebuilder/<tag or branch>/dist/install.yaml
```

### By providing a Helm Chart

1. Build the chart using the optional helm plugin

```sh
kubebuilder edit --plugins=helm/v2-alpha
```

2. See that a chart was generated under 'dist/chart', and users
can obtain this solution from there.

**NOTE:** If you change the project, you need to update the Helm Chart
using the same command above to sync the latest changes. Furthermore,
if you create webhooks, you need to use the above command with
the '--force' flag and manually ensure that any custom configuration
previously added to 'dist/chart/values.yaml' or 'dist/chart/manager/manager.yaml'
is manually re-applied afterwards.

## Contributing

**NOTE:** Run `make help` for more information on all potential `make` targets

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

