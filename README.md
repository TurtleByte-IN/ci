# ci

The deploy pipeline every TurtleByte project calls from its own GitHub Actions workflow. There
are two versions, because the products move one by one from the cluster to Just Dashboard:

| Version | For a product that runs | Guide |
|---|---|---|
| `@v1` | in the cluster | [README of v1](https://github.com/TurtleByte-IN/ci/blob/v1/README.md) |
| `@v2` | under Just Dashboard | this page |

Both are tags; nothing on the main branch changes them. A product changes to `@v2` in the same step
in which its name is handed over. With the wrong version the new build reaches a copy that nobody
visits: `@v2` is red then, **`@v1` can be green**.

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
    permissions:
      contents: read
      packages: write
    uses: TurtleByte-IN/ci/.github/workflows/deploy.yml@v2
    with:
      project: gommit
      image: site
      stack: gommit-site
      dockerfile: services/site/Dockerfile
      start-check-path: /
      start-check-port: 8080
      check-url: https://gommit.app/
      check-text: ${{ github.sha }}
    secrets:
      deploy-key: ${{ secrets.DEPLOY_KEY_SITE }}
      deploy-access-id: ${{ secrets.DEPLOY_ACCESS_ID }}
      deploy-access-secret: ${{ secrets.DEPLOY_ACCESS_SECRET }}
```

| Input | What it is |
|---|---|
| `project` | The product's name on the server (`dashboard/products.txt` in the infrastructure repository) |
| `image` | The image's name under the project: stored as `ghcr.io/turtlebyte-in/<project>/<image>` |
| `stack` | The stack that runs it. The deploy key works for this stack only |
| `check-url` | An address of the app as visitors ask it, answered by this stack. Needed unless `no-visitors` is `true` |
| `check-text` | Text that answer must contain, best `${{ github.sha }}`. See "When is it green" |
| `no-visitors` | `false` unless given. `true` for a stack nobody can ask from outside, such as a worker |
| `registry`, `registry-user` | Another image store than GitHub's, and its sign-in. See "Another image store" |
| `context` | The folder the image is built from. `.` unless given |
| `dockerfile` | The Dockerfile, when it is not `Dockerfile` in that folder |
| `version` | The release's version. Left out, it is the tag's name when the run is for a tag. See "Releasing by tag" |
| `tag-on-main` | `true` unless given: a tag whose commit is not on the default branch is refused |
| `build-args` | Build arguments, one `NAME=value` on each line. They are public |
| `build-secret-github-token` | `false` unless given. `true` hands the job's own GitHub token to the build as the secret `github_token` |
| `timeout-minutes` | The job's time limit. `30` unless given |
| `start-check-path`, `start-check-port` | A path the app answers without its secrets or its database, and the port it listens on. When given, the image is started as on the server and must answer before it is stored |
| `start-check-text` | Text that answer must contain |
| `start-check-memory`, `start-check-cpus` | The limits for that start. `256m` and `0.25` unless given |
| `delete-old-images` | `false` unless given. `true` keeps the newest ten images, those with a version and those still on the server, and deletes the others. Not tried yet |

| Secret | What it is |
|---|---|
| `deploy-key` | The private SSH key that may deploy this one stack |
| `deploy-access-id`, `deploy-access-secret` | The program sign-in at Cloudflare that opens the way to the server |
| `registry-password` | Only for another image store than GitHub's |
| `build-secrets` | Optional. Values the build needs and that must stay secret, one `id=value` on each line |

The job's output `image` is the image that was deployed, with its fingerprint.

The pipeline states no permissions of its own: its token has exactly what the calling job grants.
`packages: write` stores the image; with another store `contents: read` is enough.

## When is it green

Only when visitors get the new version. All of this must be true:

- **The server** says that this image, and no other, answers for the service. It is asked before
  and after the visits.
- **Ten visits in a row** to `check-url`, each over a new connection, are answered by Just
  Dashboard's site of this product. Its web entry writes `X-Served-By` into every answer; the
  cluster's old copy does not.
- **Each answer contains `check-text`**, when it is given.

The address is asked exactly as visitors ask it, so a page that Cloudflare keeps is seen as they see
it. A kept page may be the old one. It counts only when `check-text` names the commit (its first 12
characters or more) or the version; otherwise the job waits for a fresh answer and ends red after
some minutes.

Without `check-url` and without `no-visitors: true` the job stops before it builds.

## When a deploy fails

| The log says | What is the case |
|---|---|
| `The server cannot be reached, or refuses this key` | Nothing was deployed |
| `The server did not deploy` | On the server, `/opt/dashboard/deploy.sh <stack> releases` lists what can be gone back to |
| `ANSWERS FROM ANOTHER PLACE` | The new version runs, but the name does not lead to Just Dashboard |
| `is answered from Cloudflare's memory` | The new version runs; visitors may still get the old page |

A failed check does not take the new version back by itself.

## Another image store

Avacend's images stay on our own server. Such a job passes the store's address and its sign-in, and
the image is stored as `<registry>/<project>/<image>`:

```yaml
    with:
      registry: registry.turtlebyte.in
      registry-user: ci-avacend
    secrets:
      registry-password: ${{ secrets.REGISTRY_PASSWORD }}
```

GitHub's store takes images only from repositories of `TurtleByte-IN`.

## Releasing by tag

With the trigger `tags: ["v*"]` and `if: startsWith(github.ref, 'refs/tags/v')` on the job:

- The version is the tag's name. The build gets it as the build argument `VERSION`, and the image is
  also stored as `<image>:<version>`.
- A tag on a commit that is not on the default branch is refused before anything is built.
- The tag deploys the commit it names, also an older one.

## Build arguments and build secrets

```yaml
    with:
      build-args: |
        PUBLIC_SITE_URL=https://example.com
    secrets:
      build-secrets: |
        npm_token=${{ secrets.NPM_TOKEN }}
```

- **A build argument is public:** the build log and the image's history show it. `BUILD` (the commit)
  and `VERSION` are set by the pipeline and refused here.
- **A build secret reaches neither a layer nor the log.** The Dockerfile reads it with
  `RUN --mount=type=secret,id=npm_token`. An empty one stops the job. A value of several lines must be
  stored encoded in one line.
- **A private GitHub package** needs `build-secret-github-token: true`; the secret's id is
  `github_token`. A package of another repository must let this repository in ("Manage Actions access").
- A changed build argument is built, also for the same commit. A changed build secret is not noticed.

## What it does

1. Builds the image for the server's processor (Arm) and reuses the last build's layers, kept beside
   the image as `build-cache`. The name is made from the commit, the version and the build arguments;
   if that image is already stored, it is not built again. Base images of Docker Hub come from Google's
   copy (`mirror.gcr.io`) first, because Docker Hub limits the downloads of our server's address.
2. Refuses an image whose `USER` is not a number other than 0, and one that fails the start check.
3. Stores the image. From here on only its fingerprint counts.
4. Tells the server, through Cloudflare's tunnel, to run exactly that fingerprint.
5. Proves that visitors get it ("When is it green").

One deploy of a stack runs at a time; a second one waits. It runs on the runner on our server,
`[self-hosted, linux, x64, turtlebyte]`; `x64` is only the label's old name.

Scheduled tasks are not covered: v2 deploys stacks that stay up.

What a stack needs on the server is described in the infrastructure repository, `dashboard/README.md`.
`tests/last-check.sh` tries the last check against a made-up site.
