# dagger-kubebuilder

A prototype of a kubebuilder controller whose lifecycle runs on [Dagger](https://dagger.io) instead of the
scaffolded Makefile, with [mise](https://mise.jdx.dev) pinning the tools.

kubebuilder stays the scaffolder: `PROJECT`, `config/` and the Makefile are unchanged and still work.
Dagger handles code and manifest generation, the drift gate, envtest and the controller image, on top of the
upstream [`dagger.io/go`](https://docs.dagger.io/reference/modules/go) module. The `Widget` API
(`demo.example.com/v1alpha1`) is the scaffold's example resource. See [PROTOTYPE.md](PROTOTYPE.md) for the
Makefile-to-Dagger mapping and the open gaps.

## Setup

### Prerequisites
- [mise](https://mise.jdx.dev/getting-started.html)
- A container runtime for the Dagger engine (Docker, OrbStack, Podman, ...)

Go, controller-gen, setup-envtest and docker are **not** needed on the host for the Dagger workflow.

### mise

[`mise.toml`](mise.toml) pins the two host tools:

| Tool | Version | Why |
|---|---|---|
| `dagger` | `v1.0.0-beta.30` | Latest beta; `dagger.io/go` needs beta.26 or later. Installed from `dl.dagger.io` with per-platform sha256 checksums |
| `kubebuilder` | `4.10.1` | Scaffolding only (`kubebuilder create api`, `create webhook`, ...) |

```sh
mise trust && mise install
mise exec -- dagger version   # or activate mise in your shell and run dagger directly
```

### Dagger

[`dagger.toml`](dagger.toml) is the Dagger workspace. It installs:

- **`go`** (`dagger.io/go`, locked in [`dagger.lock`](dagger.lock)): discovers the Go module and provides the test,
  `go generate`, stale-check and binary functions. Its settings point its `base` container at the local module
  (`dag://kubebuilder/base`) and mount `config/` and `hack/boilerplate.go.txt` alongside the Go source.
- **`kubebuilder`** ([`.dagger/modules/kubebuilder`](.dagger/modules/kubebuilder/main.dang), Dang SDK): the
  Makefile's tool downloads as one pinned container. It contains golang:1.24-alpine (by digest), controller-gen
  v0.19.0 and the envtest 1.34.1 control plane (etcd, kube-apiserver, kubectl), which is fetched from the
  controller-tools release with a sha256 checksum and exposed through `KUBEBUILDER_ASSETS`. The module also
  provides `manager` and `image`.

Generation is driven by `//go:generate controller-gen ...` directives in [`generate.go`](generate.go). They run
the same commands as `make generate` and `make manifests`.

## Development

| Task | Dagger | Makefile equivalent |
|---|---|---|
| Regenerate deepcopy, CRDs, RBAC and webhooks | `dagger generate -y` | `make generate manifests` |
| Run the envtest suite and the generated-files drift check | `dagger check` | `make test` (no drift check) |
| List every check | `dagger check -l --all` | |
| Run only the tests | `dagger check --go --check=test` | |
| Build the manager binary | `dagger call go modules packages binary --go-module=. export --path=bin/` | `make build` |
| Build the controller image | `dagger call kubebuilder image` | `make docker-build` |
| Push the controller image | `dagger call kubebuilder image publish --address=<registry>/dagger-kubebuilder:tag` | `make docker-push` |

`dagger check` fails when generated files are out of date, so a changed API type or `+kubebuilder:rbac` marker
without a `dagger generate -y` is caught. `make run` against your own kube context and debugger sessions stay on
the host by design.

## CI

[`.github/workflows/test.yml`](.github/workflows/test.yml) runs `dagger check` with the
[Dagger GitHub Action](https://github.com/dagger/dagger-for-github), pinned by commit. Its `version` must match the
`dagger` pin in `mise.toml`. The lint and e2e workflows are still the kubebuilder scaffolds and run `make`.

## Kubebuilder workflows

The sections below are kubebuilder's own and use the Makefile, which still works alongside Dagger.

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

