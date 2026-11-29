# Komodor KAOP Helm charts

This repository holds the source of the Helm charts for self-hosted agents of the Komodor Agentic Operation Platform (KAOP). It is for teams that keep every part of their infrastructure in their own Git repository, for example with Argo CD.

## Charts

| Chart | Folder | OCI chart |
|---|---|---|
| `agentops-agent-base` | `charts/agentops-agent-base` | `oci://ghcr.io/komodorio/charts/agentops-agent-base` |
| `koperator` | `charts/koperator` | `oci://ghcr.io/komodorio/charts/koperator` |

If you do not need the source, install from the OCI chart:

```bash
helm install my-agent oci://ghcr.io/komodorio/charts/agentops-agent-base --version <version> -f my-values.yaml
```

## How this repository is updated

- A Komodor CI job writes every commit. Nobody edits the charts here by hand. Changes to the charts are made in Komodor's own repository.
- Once a week, on Sunday, the job copies the newest released version of each chart from the OCI registry. Komodor can also run it on another day for an important version. The files are the same as the OCI chart of that version.
- Versions released between two runs are not copied. The newest version always contains all earlier changes.
- Each copy is one commit with the message `<chart> <version>`, and a tag `<chart>-<version>`, for example `agentops-agent-base-0.1.3350`.
- Each tag has a GitHub Release with the changes since the previous copy: changed default values, changed chart files, and product changes. For `agentops-agent-base` it also lists third-party package updates in the image.
- History is never rewritten, so a fork can always sync.

## Use a fork

1. Fork this repository.
2. Do not edit the files under `charts/`. Put your settings in your own values file, outside `charts/`, and pass it to Helm or Argo CD. Then a sync never conflicts with your changes.
3. Pin a version: use the commit of that version as the Git revision, or follow the default branch to get each new copy. To find the commit, look up its tag here, for example `agentops-agent-base-0.1.3350`. The sync workflow below updates the branch only, so your fork does not get the tags.

To sync your fork on a schedule, add this workflow to your fork as `.github/workflows/sync-upstream.yml`:

```yaml
name: Sync from upstream
on:
  schedule:
    - cron: "0 6 * * *"
  workflow_dispatch:
permissions:
  contents: write
jobs:
  sync:
    runs-on: ubuntu-latest
    steps:
      - run: gh repo sync "$GITHUB_REPOSITORY" --source komodorio/agentops-helm-charts --branch master
        env:
          GH_TOKEN: ${{ github.token }}
```

## Questions and issues

Contact your Komodor account team or Komodor support. Do not open pull requests here: CI overwrites the charts on its next run.

## License

The Komodor license in [LICENSE](LICENSE), the same as for the Komodor agent chart.

`charts/koperator/charts/keda` is the KEDA Helm chart, which koperator bundles. It keeps its own license, [Apache 2.0](https://github.com/kedacore/charts/blob/main/LICENSE).
