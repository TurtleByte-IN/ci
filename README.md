# ci

The deploy pipeline every TurtleByte project calls from its own GitHub Actions workflow. It
builds the app's image, puts it in our registry, tells OpenRiti to run it, and waits until the
new build has rolled out.

This repository is public so that repositories of more than one GitHub organisation can call
it. It holds no secret: each calling repository passes its own.

## Calling it

In the project's repository, `.github/workflows/deploy.yml`:

```yaml
name: Deploy

on:
  push:
    branches: [main]
  workflow_dispatch:

permissions:
  contents: read

jobs:
  deploy:
    uses: TurtleByte-IN/ci/.github/workflows/deploy.yml@v1
    with:
      project: avacend
      image: sorting-360
      workload-file: deploy/sorting-360.workload.json
      environment: production
    secrets:
      registry-password: ${{ secrets.REGISTRY_PASSWORD }}
      openriti-client-secret: ${{ secrets.OPENRITI_CI_CLIENT_SECRET }}
```

| Input | What it is |
|---|---|
| `project` | The project's name in OpenRiti. Its CI signs in as `ci-<project>` |
| `image` | The image's name under the project: stored as `registry.turtlebyte.in/<project>/<image>` |
| `workload-file` | The file that says what the app runs (image, port, settings, names of secrets) |
| `environment` | Where a new release lands first: `staging`, or `production` for a project on the pipeline `production-only` |
| `context` | The folder the image is built from. `.` unless given |
| `dockerfile` | The Dockerfile, when it is not `Dockerfile` in that folder |
| `version` | The release's version, for example `v0.2.9`. Left out, it is the tag's name when the run is for a tag, and nothing otherwise. See "Releasing by tag" |
| `tag-on-main` | `true` unless given: a run for a tag is refused when the tag's commit is not on the repository's default branch. `false` deploys a tag from anywhere |
| `build-args` | Build arguments, one `NAME=value` on each line. See "Build arguments and build secrets" |
| `build-secret-github-token` | `false` unless given. `true` hands the job's own GitHub token to the build as the secret `github_token`, for a build that installs a private GitHub package. See "Build arguments and build secrets" |
| `timeout-minutes` | The job's time limit. `20` unless given. Raise it for an image whose build takes long when no layers are kept |
| `start-check-path` | A path the app answers without its secrets or its database, for example `/`. When given, the image is started the way the cluster starts it and must answer there before it is put in the registry |
| `start-check-text` | Text that answer must contain, for example `${{ github.sha }}` |
| `start-check-memory`, `start-check-cpus` | The limits for that start, as the app has them in the cluster. `256m` and `0.25` unless given |
| `check-url` | An address of the app. When given, the job also waits, after the rollout, until it answers |
| `check-text` | Text that answer must contain, for example `${{ github.sha }}` |

| Secret | What it is |
|---|---|
| `registry-password` | The project's registry password |
| `openriti-client-secret` | The secret of the project's CI sign-in in OpenRiti |
| `build-secrets` | Optional. Values the build needs and that must stay secret, one `id=value` on each line. See "Build arguments and build secrets" |

The job's output `image` is the image that was deployed, with its tag.

## Releasing by tag

A project that releases by pushing a tag, instead of on every merge to its main branch, calls
the same pipeline. Three things in the caller differ: the trigger, the `if` and the
`concurrency`.

```yaml
name: Deploy

on:
  push:
    tags: ["v*"]
  workflow_dispatch:

permissions:
  contents: read

# A release is never cancelled: a second tag waits for the first.
concurrency:
  group: deploy-${{ github.ref }}
  cancel-in-progress: false

jobs:
  deploy:
    # Only a tag deploys. Started by hand, the run must be started on a tag.
    if: startsWith(github.ref, 'refs/tags/v')
    uses: TurtleByte-IN/ci/.github/workflows/deploy.yml@v1
    with:
      project: avacend
      image: sorting-360
      workload-file: deploy/sorting-360.workload.json
      environment: production
    secrets:
      registry-password: ${{ secrets.REGISTRY_PASSWORD }}
      openriti-client-secret: ${{ secrets.OPENRITI_CI_CLIENT_SECRET }}
```

In a workflow that also runs the checks on every branch, the trigger is `tags: ["v*"]` beside
`branches`, the `if` is the same, `deploy` gets `needs:` on the check jobs, and the workflow's
`concurrency` cancels a branch's older run but never a tag's:

```yaml
concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: ${{ !startsWith(github.ref, 'refs/tags/') }}
```

What the pipeline does for a tag, with no input set:

- **The version is the tag's name**, as pushed (`v0.2.9`). The build gets it as the build
  argument `VERSION`: declare `ARG VERSION` in the Dockerfile to use it. The image does not need
  `.git` to learn its version.
- **The image gets a second name**, `registry.turtlebyte.in/<project>/<image>:v0.2.9`, beside
  the one made from its commit. The app runs under the commit's name; the version's name is for
  finding a release in the registry. A tag that is pushed again on another commit moves the
  version's name to the new image.
- **The tag must be on the default branch.** A tag on any other commit is refused before
  anything is built. `tag-on-main: false` turns this off: a tag then deploys whatever commit it
  names. The job needs `permissions: contents: read` for the question.

Pushing a tag deploys the commit it names, also an older one: tagging an earlier commit of the
main branch is how a release is taken back.

`version` can be set by hand, in any run: it is then used instead of the tag's name. It may
hold letters, digits, `_`, `.` and `-`. A tag whose name holds anything else (`release/1.2`)
needs the input.

`check-text: ${{ github.ref_name }}` proves from outside that the release is live, for an app
that names its version on a public page. An app that does not has nothing to compare with: give
it a fixed text or none.

## Build arguments and build secrets

```yaml
    with:
      build-args: |
        PUBLIC_SITE_URL=https://example.com
        GUIDE_REF=${{ vars.GUIDE_REF }}
    secrets:
      build-secrets: |
        npm_token=${{ secrets.NPM_TOKEN }}
```

**A build argument is public.** The build log and the image's history show its value. The
Dockerfile declares it with `ARG NAME`. `BUILD` and `VERSION` are set by the pipeline and are
refused here.

**A build secret reaches neither a layer nor the log.** The Dockerfile reads it in the one step
that needs it, as a file:

```dockerfile
RUN --mount=type=secret,id=npm_token NPM_TOKEN=$(cat /run/secrets/npm_token) npm ci
```

One secret is one line, `id=value`; a value of several lines (a key file) must be stored encoded
in one line. A secret that is empty stops the job before the build.

**A private GitHub package** needs a token that reads packages. The job has one of its own, so
none has to be stored. Grant it on the calling job and ask for it:

```yaml
jobs:
  deploy:
    permissions:
      contents: read
      packages: read
    uses: TurtleByte-IN/ci/.github/workflows/deploy.yml@v1
    with:
      build-secret-github-token: true
```

```dockerfile
RUN --mount=type=secret,id=github_token \
    NODE_AUTH_TOKEN=$(cat /run/secrets/github_token) npm ci
```

The pipeline states no permissions of its own: its token has exactly what the calling job
grants. A package that belongs to another repository must let this repository in, in the
package's settings under "Manage Actions access", or the token is refused whatever the job
grants.

What a changed value does:

- **A changed build argument is built**, also when the commit is the same: the version and the
  build arguments are part of the image's name (see "What it does"), and a Dockerfile step that
  uses the argument is not taken from the kept layers.
- **A changed build secret is not noticed.** Its value is in no name and no layer, so the same
  commit is not built again and a kept layer is reused. To make a new secret count, change a
  build argument that the step using the secret also uses.

A value that changes without a commit (a variable of the repository) reaches the app on the next
run of the workflow, not by itself.

## A scheduled task

A task that runs on a schedule and answers nothing (an app of kind `cronjob/scheduled-task`) is
deployed with the same call. Leave out `start-check-path` and `check-url`: there is nothing to
ask. The pipeline sees from OpenRiti's picture that the app is a `CronJob` and not a
`Deployment`, and is done when the `CronJob` names the new image. The task's next run uses it; a
run that is already going finishes on the old image.

A task that runs the same image as another app is a second job with the same `project` and
`image` and its own `workload-file`. Give it `needs:` on the first job: the image is then
already in the registry, and the second job skips the build.

```yaml
  deploy-backup:
    needs: deploy
    uses: TurtleByte-IN/ci/.github/workflows/deploy.yml@v1
    with:
      project: avacend
      image: sorting-360
      workload-file: deploy/sorting-360-backup.workload.json
      environment: production
    secrets:
      registry-password: ${{ secrets.REGISTRY_PASSWORD }}
      openriti-client-secret: ${{ secrets.OPENRITI_CI_CLIENT_SECRET }}
```

## What it does

1. **Builds the image** for the server's processor (Arm). The build is given `BUILD=<commit>`
   as a build argument, `VERSION=<version>` when there is a version, and the caller's own.
   The image is named `<image>:<first twelve characters of the commit>`. With a version or
   build arguments, eight characters made from them follow (`:1a2b3c4d5e6f-9f8e7d6c`): the same
   commit built with other values is another image. With a version it is also stored as
   `<image>:<version>`.
2. **Reuses the last build's layers.** A runner starts with an empty Docker, so the layers are
   kept in the registry beside the image, under the tag `build-cache`. Only what changed is built
   again. Put the lines that change least first in the Dockerfile: dependencies before source,
   and an `ARG` just before the first step that uses it.
3. **Refuses an image the cluster would refuse.** The image's `USER` must be a number other than
   0: the cluster runs nothing as root, and cannot tell that a name is not root. With
   `start-check-path`, the image is also started without any extra right and within its limits,
   and must answer. A binary that carries a file capability does not start that way. An image
   that fails here never reaches the registry.
4. **Skips the build on a re-run** of a commit whose image, built with the same version and
   build arguments, is already in the registry, and in a second job that deploys the same image.
5. **Tells OpenRiti** to run that image, with the workload file as it is in the commit.
6. **Waits for the rollout:** every copy on the new image and ready, no old copy left. For a
   scheduled task: its `CronJob` names the new image.

One deploy of an app runs at a time; the app is the one its workload file names. A second
waits and is not cancelled, so the newest commit always ends up live.

It runs on the runner on our server, `[self-hosted, linux, x64, turtlebyte]`, and takes one job:
a second job would wait for a second runner.

## Versions

Call it at `@v1`. A change that a caller would notice gets a new number; `v1` moves only for
changes that keep every caller working, and only after the change ran in a real project.

The infrastructure repository's `docs/moving-a-project.md` describes the whole shape of a
project's CI: which jobs, on which runners, and the rules they keep.
