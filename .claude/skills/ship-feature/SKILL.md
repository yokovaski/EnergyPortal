---
name: ship-feature
description: The workflow for every feature, fix or change in the EnergyPortal repo, from branch to PR, to merging when CI is green, to checking it runs on the Turing Pi test cluster (https://energyportal.erwinlenting.nl). Use it whenever you start work on a feature, bug fix or other code change in this repo, and when asked to open a PR, merge, or check a deploy to the cluster or test site. Production is never deployed by this workflow.
---

# Ship a feature: branch → PR → green CI → merge → running on the cluster

The user has standing approval for this whole flow, merging included: once CI is green, merge without
asking again. Still stop and ask whenever a step below says so.

## The pipeline you are driving

```
branch from origin/master → PR into master → "Build and test" green → merge (merge commit)
  → push to master runs "Build and test" again
    → "Cluster images (arm64)" (k8s-images.yml) pushes ghcr.io/yokovaski/energyportal-k8s-{portal,worker}:sha-<7>
      → Argo CD Image Updater (every 2 min) commits that tag to yokovaski/turing-pi-2-argo-cd main
        → Argo CD (≤ 3 min) rolls the cluster → https://energyportal.erwinlenting.nl
```

From merge to running takes about 10 to 15 minutes. Details: `deploy/k8s/README.md` here, and
`cluster/docs/energyportal.md` in `~/projects/turing-pi-2-argo-cd`.

**Production is out of scope.** It is deployed only by hand by the user (README "Deploy"). Never
deploy it, pull there or change `IMAGE_TAG`. A merge to `master` does rebuild production's `latest`
image (`docker-images.yml`); that is expected and deploys nothing.

## 1. Start

```bash
git fetch origin
git switch -c <type>/<short-name> origin/master   # type: feat, fix, perf, chore, ci, docs
git branch --unset-upstream                       # otherwise a bare `git push` goes to master
```

Never commit on `master` directly.

## 2. Build it, with config before code

If the change adds or renames configuration (an env var, a `Configuration["..."]` key, a volume, a
new secret), the cluster must get it first, or the new image crash-loops after the merge:

- Add it to `~/projects/turing-pi-2-argo-cd/workloads/energyportal/` (`portal.yaml`, `worker.yaml`).
  Secrets go through a bootstrap script, never into git.
- Commit that to the turing-pi repo's `main` and push it before merging the app PR. That repo takes
  direct commits on `main`.
- Mirror it in `docker-compose.yml` and `.env.example` for production, but leave production itself to
  the user. Say so in the PR body.

Never give the cluster SMTP settings or anything else that reaches real users: its database is a copy
of production's, users included.

If a Dockerfile changes (a new build step or copied project), make the same change in
`deploy/k8s/*.arm64.Dockerfile`, keeping their `$BUILDPLATFORM` / `-r linux-arm64` pattern.

## 3. Check locally what this machine can

This Pi is a production host (see `~/.claude/CLAUDE.md`): no installs, no Docker-based test runs.
It has Node 22 but no .NET SDK, so .NET build and tests are left to CI.

```bash
(cd EnergyPortal && npm ci && npm test)   # when EnergyPortal/frontend changed
```

`npm run build` needs `dotnet` (vite.config.ts exports a dev certificate), so it only runs in CI.

## 4. Commit and open the PR

- Commit messages in English. Say why, not only what. End with the attribution line from the
  session's instructions.
- Push the branch: `git push -u origin <branch>`.
- Open the PR into `master`, in English, with the attribution line at the end:

```bash
gh pr create --base master --title "<summary>" --body "<what and why; config changes; how it was checked>"
```

## 5. Watch CI until it is green

```bash
# Right after a push GitHub may not have registered the checks yet, and `--watch` then exits at once
# with "no checks reported". Wait for them to appear first.
until gh pr checks <n> 2>/dev/null | grep -q .; do sleep 10; done
gh pr checks <n> --watch --interval 30
```

Run this in the background and wait for it to finish; don't poll. On a failure:

```bash
gh run view <run-id> --log-failed | tail -100
```

Fix the cause, commit and push to the same branch, then watch again. Never weaken or skip a test
to get to green. If the failure is unrelated to the change (flaky, infrastructure) or you can't fix
it after two real attempts, stop and tell the user. Don't merge on red or with checks missing.

## 6. Merge

Only when every check passed and the PR is clean:

```bash
gh pr view <n> --json mergeStateStatus,mergeable,statusCheckRollup --jq '{mergeStateStatus, mergeable,
  pending: [.statusCheckRollup[] | select(.status != "COMPLETED") | .name],
  failed:  [.statusCheckRollup[] | select(.status == "COMPLETED" and .conclusion != "SUCCESS" and .conclusion != "SKIPPED") | .name]}'
# need: mergeStateStatus CLEAN, mergeable MERGEABLE, pending [], failed []
# (UNSTABLE with pending checks means "not finished yet": go back to step 5, it is not a failure)
gh pr merge <n> -R yokovaski/EnergyPortal --merge   # merge commits, like every earlier PR here
```

Write the merge exactly like that, with a bare PR number. It is the only form the user's permission
rule allows (`Bash(gh pr merge * -R yokovaski/EnergyPortal --merge)` in `~/.claude/settings.json`);
other forms get blocked.

If it is not CLEAN (conflicts, out of date), update the branch from `origin/master`, push, and go
back to step 5. Never force-push to `master` or bypass protections.

## 7. Follow it onto the cluster

The merge commit is `M=$(gh pr view <n> --json mergeCommit --jq .mergeCommit.oid)`, tag `sha-${M::7}`.

1. CI on `master`, then the image build:
   ```bash
   gh run list --branch master --limit 6 --json workflowName,headSha,status,conclusion
   ```
   "Build and test" and then "Cluster images (arm64)" must both succeed for `$M`.
2. Image Updater's commit, within about 2 minutes of the images being pushed:
   ```bash
   git -C ~/projects/turing-pi-2-argo-cd fetch -q && \
   git -C ~/projects/turing-pi-2-argo-cd log origin/main --oneline -3 --author=argocd-image-updater
   kubectl -n argocd logs deploy/argocd-image-updater-controller --since=10m | grep -iE "error|Setting new image"
   ```
3. The rollout:
   ```bash
   kubectl -n energyportal get deploy -o jsonpath='{range .items[*]}{.metadata.name} {.spec.template.spec.containers[0].image}{"\n"}{end}'
   kubectl -n energyportal rollout status deploy/portal --timeout=300s
   kubectl -n energyportal rollout status deploy/worker --timeout=300s
   kubectl -n argocd get application energyportal   # Synced Healthy
   ```
4. The site itself:
   ```bash
   curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' https://energyportal.erwinlenting.nl/
   curl -s -o /dev/null -w '%{http_code}\n' https://energyportal.erwinlenting.nl/Identity/Account/Login
   # expect a 200 or a 302 to the login page, and 200 for the login page
   ```
   Then check the feature itself where curl can (an API response, a page's HTML).

   A 503 or 404 right after the rollout, with Argo CD still `Progressing`, is usually Traefik catching
   up with the new pods, not a failure. Wait a minute and check again. Only treat it as a problem if it
   persists after about two minutes, or if the pods are not `1/1 Running`.

Mind the clock: at :45 every hour the cluster's database is replaced with production's and both
apps restart (`cluster/ops/restore-energyportal-from-backup.sh`, log
`~/backup/restore-energyportal.log`). A restart around then is the restore, not your change. Data you
create on the test site is gone after the next restore.

If a pod crash-loops: read `kubectl -n energyportal logs deploy/<app> --previous`, tell the user, and
offer the fix (a follow-up PR through this same flow) or a rollback. A rollback is `git revert` of
Image Updater's commit in the turing-pi repo, plus pausing it (see `cluster/docs/energyportal.md`).
Ask before rolling back.

## 8. Report

Tell the user: the PR link, that it merged, which `sha-` tag runs on the cluster, what you checked
on https://energyportal.erwinlenting.nl, and anything left for production (config, `.env`, a manual
deploy), which is theirs to do.
