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
| `start-check-path` | A path the app answers without its secrets or its database, for example `/`. When given, the image is started the way the cluster starts it and must answer there before it is put in the registry |
| `start-check-text` | Text that answer must contain, for example `${{ github.sha }}` |
| `start-check-memory`, `start-check-cpus` | The limits for that start, as the app has them in the cluster. `256m` and `0.25` unless given |
| `check-url` | An address of the app. When given, the job also waits, after the rollout, until it answers |
| `check-text` | Text that answer must contain, for example `${{ github.sha }}` |

The job's output `image` is the image that was deployed, with its tag.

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

1. **Builds the image** for the server's processor (Arm), tagged with the first twelve
   characters of the commit. The build is given `BUILD=<commit>` as a build argument.
2. **Reuses the last build's layers.** A runner starts with an empty Docker, so the layers are
   kept in the registry beside the image, under the tag `build-cache`. Only what changed is built
   again. Put the lines that change least first in the Dockerfile: dependencies before source.
3. **Refuses an image the cluster would refuse.** The image's `USER` must be a number other than
   0: the cluster runs nothing as root, and cannot tell that a name is not root. With
   `start-check-path`, the image is also started without any extra right and within its limits,
   and must answer. A binary that carries a file capability does not start that way. An image
   that fails here never reaches the registry.
4. **Skips the build on a re-run** of a commit whose image is already in the registry, and in a
   second job that deploys the same image.
5. **Tells OpenRiti** to run that image, with the workload file as it is in the commit.
6. **Waits for the rollout:** every copy on the new image and ready, no old copy left. For a
   scheduled task: its `CronJob` names the new image.

One deploy of an app runs at a time; the app is the one its workload file names. A second
waits and is not cancelled, so the newest commit always ends up live.

It runs on the runner on our server, `[self-hosted, linux, x64, turtlebyte]`, and takes one job:
a second job would wait for a second runner.

## Versions

Call it at `@v1`. A change that a caller would notice gets a new number; `v1` moves only for
changes that keep every caller working.

The infrastructure repository's `docs/moving-a-project.md` describes the whole shape of a
project's CI: which jobs, on which runners, and the rules they keep.
