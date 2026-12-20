# Konnektr Helm Charts Repository

This repository hosts the Konnektr Helm charts: `graph` — the Konnektr Graph API,
Events and Apache AGE database on CloudNativePG — plus the supporting charts
`ktrlplane`, `db-query-operator` and `porkbun-webhook`.

> **`agedigitaltwins` is retired.** The chart that used to be published under that
> name (last release `0.29.1`) was replaced by **`graph`**, which is the chart to
> install today. The historical `agedigitaltwins` versions are still resolvable from
> the repository index for existing consumers, but they are no longer maintained and
> receive no fixes.

## Repository URLs

### Traditional HTTP Repository

The public address for this Helm repository is:

```
https://charts.konnektr.io
```

### OCI Registry

Charts are also available as OCI artifacts in the GitHub Container Registry, under
the `charts` package path:

```
oci://ghcr.io/konnektr-io/charts
```

## Installation Methods

### Method 1: Traditional HTTP Repository

Add the repository to your Helm client:

```bash
helm repo add konnektr https://charts.konnektr.io
helm repo update
```

Install a chart:

```bash
helm install my-graph konnektr/graph --values my-values.yaml
```

### Method 2: OCI Registry (Recommended)

Install directly from the OCI registry without adding a repository:

```bash
# The Konnektr Graph
helm install my-graph oci://ghcr.io/konnektr-io/charts/graph

# The other charts
helm install my-ktrlplane oci://ghcr.io/konnektr-io/charts/ktrlplane
helm install my-db-operator oci://ghcr.io/konnektr-io/charts/db-query-operator
helm install my-webhook oci://ghcr.io/konnektr-io/charts/porkbun-webhook
```

Pin a specific version with `--version`, e.g. `helm install my-graph
oci://ghcr.io/konnektr-io/charts/graph --version 0.16.10`.

### Benefits of OCI Method

- **No repository management**: Install directly without adding repositories
- **Better security**: Leverage GitHub's authentication and package permissions
- **Unified storage**: Charts and container images in the same registry
- **Improved caching**: Better performance and reliability

## Available Charts

| Chart               | Directory                       | Description                                                         |
| ------------------- | ------------------------------- | ------------------------------------------------------------------- |
| `graph`             | `graph/`                        | Konnektr Graph API, Events and Apache AGE database (CloudNativePG)  |
| `ktrlplane`         | `ktrlplane/`                    | Control plane solution (backend, frontend, PostgreSQL)              |
| `db-query-operator` | `db-query-operator/`            | Database Query Kubernetes operator                                  |
| `porkbun-webhook`   | `cert-manager-porkbun-webhook/` | Porkbun DNS-01 solver for cert-manager                              |

The chart **name** is what you install (`konnektr/porkbun-webhook`,
`oci://ghcr.io/konnektr-io/charts/porkbun-webhook`); the directory of the Porkbun
webhook chart still carries its older `cert-manager-porkbun-webhook` name.

Chart `version` (packaging revision) and `appVersion` (the deployed application
version, which drives the image tag for `graph`, `ktrlplane` and
`db-query-operator`) bump independently — read `Chart.yaml` or
`helm search repo konnektr --versions` rather than trusting a table snapshot.

`http-query-operator` entries in the index are historical: that chart is no longer
maintained in this repository.

## Chart Values

Each chart ships a `values.yaml` with documented defaults, and the charts that need
more prose carry their own README:

- [`graph/README.md`](graph/README.md) — the image catalog and AGE variants, the
  bootstrap SQL, connection strings, and moving an existing cluster to a newer AGE
  release
- [`ktrlplane/README.md`](ktrlplane/README.md)
- [`cert-manager-porkbun-webhook/README.md`](cert-manager-porkbun-webhook/README.md)
- `db-query-operator/values.yaml` — the operator's values, documented inline

Override the defaults by providing your own values file during installation.

## Contributing

We welcome contributions to this repository. If you have a new chart to add or
improvements to suggest, feel free to open a pull request.

Chart changes are published automatically: a push to `main` runs the
`Publish Helm Charts` workflow, which lints and renders every chart, runs the
`scripts/verify-*` assertions, and publishes to both `charts.konnektr.io` and
`ghcr.io/konnektr-io/charts`. That post-merge run is the CI gate — there is no
`pull_request` workflow, so a chart PR shows no checks.

## License

This repository is licensed under the terms of the LICENSE file included in the root directory.
