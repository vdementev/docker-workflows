# docker-workflows

Reusable GitHub Actions workflows for the [`lotuswebagency/*`](https://hub.docker.com/u/lotuswebagency) and [`dementev/*`](https://hub.docker.com/u/dementev) Docker Hub images — the single source of truth for how every image is built, tested, scanned, published, and signed.

Used by the `lotuswebagency/` images [angie](https://github.com/LotusWebAgency/docker-images-angie) · [nginx](https://github.com/LotusWebAgency/docker-images-nginx) · [adminer](https://github.com/LotusWebAgency/docker-images-adminer) · [deploy](https://github.com/LotusWebAgency/docker-images-deploy) · [postgres](https://github.com/LotusWebAgency/docker-images-postgres) · [nginx-nodejs](https://github.com/LotusWebAgency/docker-images-nginx-nodejs), and by the deprecated `dementev/` images [angie](https://github.com/vdementev/angie-docker) · [nginx](https://github.com/vdementev/nginx-docker) · [adminer](https://github.com/vdementev/adminer-docker) · [mysql-percona](https://github.com/vdementev/mysql-percona-docker). [`lotuswebagency/php`](https://github.com/LotusWebAgency/docker-images-php) and [`lotuswebagency/mysql-percona`](https://github.com/LotusWebAgency/docker-images-mysql-percona) have their own pipelines.

## Workflows

### `build-image.yml`

Build → optional test → Trivy vulnerability gate → multi-arch publish → Cosign keyless signing.

The publish job runs QEMU's binfmt, BuildKit and the SBOM generator from digest-pinned images. The publish build is a second build that reuses the tested layers from the builder's cache; when the pushed `linux/amd64` layers differ from the tested image's, the job fails after the push and does not sign.

```yaml
jobs:
  build:
    uses: vdementev/docker-workflows/.github/workflows/build-image.yml@v1
    permissions:
      contents: read
      id-token: write
    with:
      image: angie            # Docker Hub repo, namespace comes from DOCKERHUB_USERNAME
      push: true              # false on pull_request = build/test/scan only
      tags: |
        type=raw,value=latest
    secrets: inherit
```

Key inputs (see the workflow file for the full list): `namespace` (defaults to the `DOCKERHUB_USERNAME` secret), `dockerfile`, `context`, `target` (Dockerfile stage), `platforms`, `build-args`, `labels` (metadata-action spec), `cache-scope` (set per matrix entry; the GHA cache scope rotates daily so package layers cannot go stale; only pull-request (not fork) and push runs use the cache, scheduled and manual runs build cold), `test-command` (runs with `$IMAGE` pointing at the locally built amd64 image), `version-command` / `version-tag-suffix` / `version-tag-levels`, `docs-paths`, `trivy-severity` / `trivy-ignore-unfixed`, `kev-gate`, `license-gate`, `cosign`, `timeout-minutes`.

Opt-in inputs for images built from the family kit (all default to today's behavior):

- `uarch` — `baseline` or `v3`. Passes the build-arg `UARCH` and adds the level to the cache scope. `v3` also appends `-v3` to every tag, after `version-tag-suffix` (`1.2.3-nginx-v3`, `latest-v3`), including the entries of `tags`; `baseline` and empty leave the tags as they are.
- `uarch-command` — shell command run after the test with `$IMAGE` (the amd64 test image) and `$UARCH` set, e.g. `kit/uarch.sh "$IMAGE" "$UARCH" /usr/sbin/nginx -v`. Installs `qemu-user` (without recommends, so `setup-qemu-action` keeps the arm64 binfmt handler) on the runner.
- `elf-audit` — `true` runs `kit/elf-audit.sh` on the amd64 test image, and on the arm64 image when `arm64-smoke` is set (with `binutils-aarch64-linux-gnu`). `elf-audit-paths` lists image paths, space-separated; empty uses the script's defaults.
- `arm64-smoke` — shell command run against a `linux/arm64` build of the image under QEMU, with `$IMAGE` set to it. The arm64 image is built with `--load` and reads the job's cache. The step runs with `DOCKER_DEFAULT_PLATFORM=linux/arm64`, so `docker build`, `run` and `create` in the command pick the arm64 image.
- `kit-repo` — repository the kit check clones (default `vdementev/docker-workflows`).

The workflow exposes the published tag names as the output `tags`, one per line, without the image repository (`latest`, `1.2.3-nginx-v3`): a full reference embeds the `DOCKERHUB_USERNAME` secret, and the runner drops job outputs that contain a secret. `selftest-build.yml` calls the workflow on the kit fixture and asserts the baseline and v3 tag sets.

### Vendoring the kit

An image repo copies the kit with `kit/sync.sh <repo>` from a clean docker-workflows checkout whose `HEAD` is on `main`; it writes `kit/KIT_REF`, the kit commit. A first job, `kit`, runs for every caller: without `kit/` it skips with a notice; with `kit/KIT_REF` it clones `kit-repo` and runs the `check.sh` from `v1` (never the vendored copy) against the caller; `kit/` without `kit/KIT_REF` fails (the kit repo itself is exempt). `build` needs `kit` and fails when it did not succeed, also on a docs-only change, so an edited, extra or missing vendored file, or a `KIT_REF` that is not a commit on the kit repo's `main`, fails the required `… / build` check instead of skipping it. A `KIT_REF` behind `v1` only warns. `elf-audit: true` needs `kit/elf-audit.sh` and a `uarch-command` that runs `kit/uarch.sh` needs that file, and either needs `kit/KIT_REF`; when one is missing the build fails with `kit/<file> missing: vendor the kit (kit/sync.sh)`. When `kit/KIT_REF` exists, `build-image.yml` also passes it to every build as the build-arg `KIT_REF=<sha>` and labels the published image `com.lotuswebagency.kit-ref=<sha>`, so a Dockerfile declares `ARG KIT_REF` instead of hard-coding the sha; without the file nothing is added. The checker is always the one at `v1` of `kit-repo`: when that has no `kit/check.sh` the job fails with `kit check unavailable: <kit-repo> v1 has no kit/check.sh (kit not released yet)`, and a vendoring caller passes only after the kit is released and `v1` re-pointed. `kit-check.yml` runs the same check as a standalone workflow:

```yaml
jobs:
  kit:
    uses: vdementev/docker-workflows/.github/workflows/kit-check.yml@v1
    permissions:
      contents: read
```

`environment` (a caller-repo environment holding `DOCKERHUB_USERNAME`/`DOCKERHUB_TOKEN`, e.g. `release` restricted to `main`): `build-image.yml` enters it only when `push` is true, so pull-request runs never see the credentials. `sync-description.yml` takes the same input. The caller must still pass `secrets: inherit`: a called workflow resolves environment secrets only through inherited secrets ([actions/runner#4453](https://github.com/actions/runner/issues/4453)).

`secrets: inherit` only reaches workflows owned by the same account or organization. That is why this repo is mirrored to [LotusWebAgency/docker-images-workflows](https://github.com/LotusWebAgency/docker-images-workflows) (named `docker-workflows` until 2026-12-21), with identical commits and tags: `LotusWebAgency/*` images call the mirror. Both remotes are pushed together; never change one alone.

### Skipping docs-only changes

A first job, `changes`, decides whether the build job runs. On `pull_request` it compares the PR's base with its head. On `push` it compares the head of the last successful `push` run of the caller's workflow on the branch with the pushed SHA, so a docs-only merge cannot hide a failed or cancelled run of the code before it. Both use the GitHub API, no checkout. A public caller needs no extra permission for the run lookup; on a private repository the token cannot list runs and every push builds. If every changed file matches `docs-paths`, the build job is skipped: nothing is built, scanned or published. A job skipped by `if` counts as passing for a required check, so branch protection on `build / build` stays satisfiable, which a `paths-ignore` on the caller would not do. The caller's `needs: build` jobs still run, so a merged `DOCKERHUB.md` edit reaches Docker Hub through `sync-description.yml` without a rebuild.

`docs-paths` is a newline-separated list of bash `case` patterns (`*` also matches `/`); the default is:

```
*.md                          # any depth: README, DOCKERHUB, SECURITY, SUPPORT
LICENSE
docs/*
.gitignore
renovate.json
.github/ISSUE_TEMPLATE/*
```

One changed file outside the list builds, and so does anything the job cannot prove: a rename counts both names, and no successful push run to compare with, rewritten history, a failed lookup or compare or a file list that may be truncated (300 files or more) builds. The build job is skipped only on an explicit verdict: a failed `changes` job builds. `schedule`, `workflow_dispatch` and every other event always build, so the weekly rebuild stays and a rebuild-only release is `gh workflow run ci.yml --ref main`. The job summary states the outcome: `Build skipped (docs-only: ...)` or `Build required (<file> is not a docs path)`. Tests, Dockerfiles, configs and workflows are never docs.

### Version tags

`version-command` runs against the image that has just been built, tested and
scanned, and prints the upstream version on stdout. The workflow turns that into
two extra tags — `<version>` and `<major.minor>` — plus
`org.opencontainers.image.version`. Deriving the tag from the artifact rather
than from the Dockerfile means a published tag can never claim a version the
image does not contain, which matters most for the repos whose package is
deliberately unpinned.

```yaml
    with:
      version-command: docker run --rm "$IMAGE" nginx -v 2>&1 | sed -n 's|.*nginx/\([0-9][0-9.]*\).*|\1|p'
```

`version-tag-suffix` appends to both derived tags, for repos that publish one
image per flavor (`-nginx` → `6.0.2-nginx`, `6.0-nginx`). The step fails the
build if the command prints something that is not a version, so a broken
extraction cannot publish a garbage tag.

`version-tag-levels` picks the second tag: `major-minor` (default, `29.10.2` and
`29.10`) or `major` (`29.10.2` and `29`), for images that publish only the full
version and the major (`19.0` and `19`). Any other value fails the build.

The Trivy gate fails the build on fixable CRITICAL/HIGH findings. Accepted risks go in a `.trivyignore` file in the caller repo root — it is picked up automatically.

### Optional gates

Both are off by default, so existing callers are unchanged. They run right after the Trivy vulnerability gate, against the same locally built image.

- `kev-gate: true` — fails the build when the image has any finding listed in CISA's [Known Exploited Vulnerabilities](https://www.cisa.gov/known-exploited-vulnerabilities-catalog) catalog, at any severity and whether or not a fix exists. The catalog is downloaded fresh on each run; a malformed catalog or Trivy report fails the gate rather than passing it. `.trivyignore` entries still apply.
- `license-gate: true` — runs Trivy's license scanner and fails on AGPL packages (AGPL-1.0, AGPL-3.0, `-only`, `-or-later`) and nothing else; GPL and LGPL stay allowed.

```yaml
    with:
      kev-gate: true
      license-gate: true
```

### `sync-description.yml`

Pushes the caller's `DOCKERHUB.md` to the image's Docker Hub description. Run it `needs:`-after the build job on publish; it also runs after a docs-only push whose build was skipped.

```yaml
  sync-description:
    needs: build
    uses: vdementev/docker-workflows/.github/workflows/sync-description.yml@v1
    with:
      image: angie
      short-description: "Debian-slim Angie reverse proxy…"
    secrets: inherit
```

### `cache-cleanup.yml`

Housekeeping for the caller's GitHub Actions cache. Call it from a daily `schedule` (plus `workflow_dispatch` with a dry-run input); the job needs `actions: write`, `contents: read` and `pull-requests: read`. It deletes caches of closed pull requests and deleted branches, BuildKit indexes whose date scope is older than yesterday, caches idle for `max-idle-days` (default 7; this is how the scope-less BuildKit blobs leave) and all but the newest cache per ref for each `keep-newest-prefixes` key family (default `cache-trivy-`). `dry-run` prints the plan only.

```yaml
  cleanup:
    uses: vdementev/docker-workflows/.github/workflows/cache-cleanup.yml@v1
    permissions:
      actions: write
      contents: read
      pull-requests: read
```

## Caller pattern

Each image repo carries one thin `ci.yml` triggered by `pull_request`, `push` to `main`, `workflow_dispatch` and a weekly `schedule`, with a computed publish flag:

```yaml
    with:
      push: ${{ github.event_name != 'pull_request' }}
```

Pull requests build, test, and scan without publishing; pushes to `main`, the weekly schedule and manual dispatches publish, sign, and sync the description. Docs-only pull requests and pushes skip the build and, on `main`, only sync the description.

## Versioning

Semver git tags (`v1.0.0`) plus a floating major tag (`v1`) that always points at the latest release in that major. Callers reference `@v1`; breaking interface changes bump the major. Never reference `@main`.

## Action pinning policy

Every third-party action in these workflows is pinned to a full commit SHA with the version in a trailing comment. This is a hard rule: in March 2026 `aquasecurity/trivy-action` had 75 of 76 version tags force-pushed with credential-stealing code (GHSA-69fq-xp46-6x23) — mutable tags are an attack surface. Bump a pin by changing the SHA and the comment together.

## Verifying published images

Images are signed with Cosign (keyless, GitHub OIDC). Verify:

```sh
cosign verify \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  --certificate-identity-regexp '^https://github\.com/vdementev/docker-workflows/\.github/workflows/build-image\.yml@' \
  --certificate-github-workflow-repository vdementev/<image>-docker \
  --certificate-github-workflow-ref refs/heads/main \
  dementev/<image>@<digest>
```

The certificate identity is the called `build-image.yml`, not the caller's workflow; pin the caller repo and branch as shown, or a signature from a run on another ref passes. For `LotusWebAgency/*` callers, which use the mirror, match the mirror's workflow instead (images built before 2026-12-21 carry `LotusWebAgency/docker-workflows` and the caller's old repository name, e.g. `LotusWebAgency/nginx-nodejs`):

```sh
cosign verify \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  --certificate-identity-regexp '^https://github\.com/LotusWebAgency/docker-images-workflows/\.github/workflows/build-image\.yml@' \
  --certificate-github-workflow-repository LotusWebAgency/docker-images-nginx-nodejs \
  --certificate-github-workflow-ref refs/heads/main \
  lotuswebagency/nginx-nodejs@<digest>
```

SBOM and SLSA provenance (`mode=max`) attestations are pushed alongside every image; inspect with `docker buildx imagetools inspect dementev/<image> --format '{{ json .SBOM }}'`.

## The images

These workflows build and publish:

| Image | What it does |
|---|---|
| [`lotuswebagency/nginx-nodejs`](https://hub.docker.com/r/lotuswebagency/nginx-nodejs) — [source](https://github.com/LotusWebAgency/docker-images-nginx-nodejs) | Rootless Node.js runtime behind Nginx, with sanitized logs and optional Loki delivery |
| [`lotuswebagency/angie`](https://hub.docker.com/r/lotuswebagency/angie) — [source](https://github.com/LotusWebAgency/docker-images-angie) | Public-facing reverse proxy and TLS terminator: Angie, the nginx fork, with brotli, zstd and cache-purge |
| [`lotuswebagency/nginx`](https://hub.docker.com/r/lotuswebagency/nginx) — [source](https://github.com/LotusWebAgency/docker-images-nginx) | nginx mainline for static sites and SPAs behind that proxy |
| [`lotuswebagency/adminer`](https://hub.docker.com/r/lotuswebagency/adminer) — [source](https://github.com/LotusWebAgency/docker-images-adminer) | Adminer 6 with ten database drivers and native dumps and restores, for reaching the databases above |
| [`lotuswebagency/deploy`](https://hub.docker.com/r/lotuswebagency/deploy) — [source](https://github.com/LotusWebAgency/docker-images-deploy) | Docker CLI, buildx, compose, ssh, rsync and friends for CI and deploy jobs, with an sshd sidecar mode |
| [`lotuswebagency/postgres`](https://hub.docker.com/r/lotuswebagency/postgres) — [source](https://github.com/LotusWebAgency/docker-images-postgres) | Percona Server for PostgreSQL 19 compiled from source on Wolfi, with pgvector, pg_cron and pg_tde, a drop-in for the official image |

Deprecated, final builds December 2026: [`dementev/angie`](https://hub.docker.com/r/dementev/angie), [`dementev/nginx`](https://hub.docker.com/r/dementev/nginx), [`dementev/adminer`](https://hub.docker.com/r/dementev/adminer) and [`dementev/mysql-percona`](https://hub.docker.com/r/dementev/mysql-percona), replaced by the `lotuswebagency/` images of the same name.

## Maintainer

Built and maintained by [Vasilii Dementev](https://vasiliidementev.com) at
[Lotus Web Agency](https://lotuswebagency.com). These images are not a side
project — they are the base layer under the client and product systems we run,
which is why they are gated, tested and signed rather than pushed by hand.

Issues and pull requests:
[github.com/vdementev/docker-workflows](https://github.com/vdementev/docker-workflows).
Need this kind of infrastructure built or maintained for your own stack?
[lotuswebagency.com](https://lotuswebagency.com).

MIT licensed — see [LICENSE](LICENSE). Security policy and reporting channel:
[SECURITY.md](SECURITY.md).
