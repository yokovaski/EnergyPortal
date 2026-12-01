# Cluster images (arm64)

A bleeding-edge copy of EnergyPortal runs on a Turing Pi 2 cluster at home, at
https://energyportal.erwinlenting.nl (LAN only; repo `yokovaski/turing-pi-2-argo-cd`,
see `cluster/docs/energyportal.md` there). It is a test environment only.
**Production does not use anything in this folder.**

## Flow

1. A push to `master` runs "Build and test" (`.github/workflows/build-and-test.yml`).
2. If that passes, "Cluster images (arm64)" (`.github/workflows/k8s-images.yml`)
   builds the commit with the Dockerfiles here and pushes
   `ghcr.io/yokovaski/energyportal-k8s-portal:sha-<commit>` and
   `ghcr.io/yokovaski/energyportal-k8s-worker:sha-<commit>`.
3. Argo CD Image Updater in the cluster notices the new tag within 2 minutes,
   commits it to the GitOps repo, and Argo CD rolls the cluster forward.

This repo holds no credentials for the cluster or the GitOps repo.

Every hour at :45 the cluster's database is replaced with production's latest
backup, so the test copy always shows real data and each restore exercises the
migrations production will run at its next release.

## Why production is not affected

| | Production | Cluster |
|---|---|---|
| Workflow | `docker-images.yml` | `k8s-images.yml` |
| Dockerfiles | `EnergyPortal/Dockerfile`, `EnergyWorker/Dockerfile` | `deploy/k8s/*.arm64.Dockerfile` |
| Packages | `energyportal-portal`, `energyportal-worker` | `energyportal-k8s-portal`, `energyportal-k8s-worker` |
| Tags | `latest`, `sha-<commit>` | `sha-<commit>` only |
| Architecture | amd64 | arm64 |

The workflows share nothing but the source. The production Dockerfiles and
`docker-images.yml` are unchanged, and production still deploys only by hand.

The cluster copy sends no e-mail (no SMTP settings) and has no KNMI key, so the
production users in its restored database are never contacted from it.

## Why separate Dockerfiles

The cluster nodes are arm64 and GitHub's runners are amd64. Emulating the .NET
SDK under QEMU turns a minute-long build into about twenty. Instead, every stage
that runs code is pinned to `$BUILDPLATFORM` and cross-compiles
(`dotnet publish -r linux-arm64`, ReadyToRun included; the Vite build is plain JS).
The arm64 runtime stage only COPYs, which needs no emulation.

**Keep them in step** with the production Dockerfiles: a new build step or a new
project copied there must be added here too. Pull requests that touch this folder
or the workflow build the images without pushing, as a check.

## Redeploy or roll back

- Redeploy the current `master` without a code change: run "Cluster images
  (arm64)" from the Actions tab on `master`.
- Roll back: in the GitOps repo, `git revert` the Image Updater commit (see
  `cluster/docs/energyportal.md` there for holding a version).
