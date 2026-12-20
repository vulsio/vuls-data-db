---
name: diff-guard-triage
description: "Triage a failed per-source guard on vulsio/vuls-data-db (a `guard <source>@main` or `guard <source>@nightly` job whose diff guard — vuls diff detection / vuls diff db — failed), or a DB workflow run from before the per-source guard whose diff-guard step failed. Classify the cause as upstream-driven, orchestration-driven, extractor-driven, vuls2-builder-driven, or threshold-only, and cite a smoking-gun raw/extracted diff. Trigger when the user pastes a failed vuls-data-db guard job, Pipelines (or, from before it, Extract All) run or DB run URL and asks why it failed or to investigate upstream/raw/extracted changes."
---

# Diff guard triage

## 0. Prerequisites

- `vuls` (vuls2), `vuls-data-update`, `gh`, `jq`, and `git` on PATH. Install them from the refs CI uses. A guard installs `vuls-data-update@nightly` and the vuls2 ref of its DB in `db-guard.json` (`.dbs["0"].vuls2`, `main`, for a `@main` guard; `.dbs.nightly.vuls2`, `nightly`, for a `@nightly` one):
  ```sh
  go install github.com/MaineK00n/vuls-data-update/cmd/vuls-data-update@nightly
  go install github.com/MaineK00n/vuls2/cmd/vuls@main                         # @nightly when triaging a @nightly guard
  ```
- Local checkouts of vuls2 / vuls-data-update are **optional**. The steps that inspect their commit history rule out via the GitHub API first, and clone on demand only when a deep dive is needed.

## 1. Identify what failed

Each DB is built from a lock in `vulsio/vuls-nightly-db` and has no DB-side diff guard: a source is diffed on its own right after its extract, by a per-source guard (`.github/workflows/guard-extracted.yml`), and the guard moves the source's row in the lock only when the diff passes.

| What failed | Lock | DB | Extracted branch |
| --- | --- | --- | --- |
| `guard <source>@main / guard 0` job, in `Pipelines` (`Extract All` before it) or a hand-dispatched extract | `db-0.lock.json` | `:0` and `:latest`, built by `db-main.yml` (workflow name **DB**) | `main` |
| `guard <source>@nightly / guard nightly` job | `db-nightly.lock.json` | `:nightly`, built by `db-nightly.yml` (workflow name **DB(Nightly)**) | `nightly` |

A failed **DB** or **DB(Nightly)** run is not a diff-guard failure: it built what its lock says and failed on that (a commit the build cannot add, a commit truncated away). Read its log; this skill does not apply.

Both DBs are published to the same OCI repository, `ghcr.io/vulsio/vuls-nightly-db`. The "nightly" in the repo name is a historical artifact.

**Runs from before the per-source guard.** Until the switch to the locks (`db-nightly.yml`: #268, 2026-12-01; `db-main.yml`: later), the DB workflows built from the branch heads and ran the diff guard over the whole DB against the previously published one. For such a run, read the workflow name from `gh run view <run-id> --repo vulsio/vuls-data-db --json workflowName`; the baseline tag is `:<schema_version>` (e.g. `:0`) for **DB** and `:nightly` for **DB(Nightly)**, and the anchors are pinned as described under "DB runs from before the per-source guard" in step 2.

## 2. Pin both anchors

**Per-source guard** (a failed `guard <source>@<branch>` job): nothing is pushed, so there are no digests. The job's `Make mini-locks` step prints the two locks it built from: the baseline (the source at the lock's commit B, with the other members of its group) and the target (the same, with the source at the extracted head H). Copy them from the job log into `base.lock.json` and `target.lock.json`, install the vuls2 the job used, and rebuild the pair. The job's summary records that vuls2 under "vuls (vuls2) driving diff checks" (`mod github.com/MaineK00n/vuls2 <version> <sum>`); install that `<version>` rather than the DB's ref (`.dbs.<db>.vuls2` in `db-guard.json`), which may have moved since the job ran:

```sh
go install github.com/MaineK00n/vuls2/cmd/vuls@<version>
vuls db build base.lock.json   --dbpath ./baseline.db
vuls db build target.lock.json --dbpath ./target.db
```

Then continue from step 3 with these two files; B and H are the extracted anchors of the source for step 4. The `plan` job of the same guard prints them as `db-<db>.lock.json: <source> <B> -> <H>`.

The rest of this section is for **DB runs from before the per-source guard**.

**Target** (the failed candidate, untagged):
- Read the run summary's "Pushed candidate image" section, or scrape `digest=` from the `Push vuls.db to GHCR (tagless, digest-only)` step's log. `<digest>` below always means the full `sha256:<64hex>` string exactly as it appears there.
- Form the ref: `ghcr.io/vulsio/vuls-nightly-db@<digest>`.
- The image is intentionally untagged on failure — promotion to `:<schema_version>` / `:nightly` is gated on diff-guard passing.

**Baseline** (what `:<tag>` was pointing to at the moment diff-guard ran):
- Tag promotions happen via two paths, and the baseline is the digest from whichever promotion completed most recently **before the failed run's diff-guard step executed** (a tag can be moved by another run while the failed run is in progress) — check both:
  - Automatic: a **successful** DB / DB(Nightly) run's own `Promote digest to :latest and :<schema_version>` (or `:nightly`) step. The failed run's own step is **skipped**, but an earlier successful run of the same workflow may have moved the tag this way. Find it and read the promoted digest from its "Pushed candidate image" summary / promote step log:
    ```sh
    gh run list --repo vulsio/vuls-data-db --workflow db-main.yml --status success --limit 5 --json createdAt,databaseId,displayTitle
    ```
    (use `--workflow db-nightly.yml` when triaging a DB(Nightly) run)
  - Manual: the `DB(Promote Digest)` workflow (`.github/workflows/promote-digest.yml`), invoked via `workflow_dispatch`, with target tag matching the workflow (e.g., `:0` for db-main, `:nightly` for db-nightly):
    ```sh
    gh run list --repo vulsio/vuls-data-db --workflow promote-digest.yml --limit 20 --json createdAt,displayTitle,conclusion
    ```
    The `displayTitle` is `Promote :<tag> <- <digest> by @<actor>` (see `run-name` in `promote-digest.yml`).
- The most recent of the two is the baseline. Form the ref the same way: `ghcr.io/vulsio/vuls-nightly-db@<digest>`.
- Note the registry API (`gh api /orgs/vulsio/packages/container/vuls-nightly-db/versions`) only reflects **current** tag→digest associations — use it to sanity-check the present state, not to reconstruct where a tag pointed in the past. Historical baselines must come from the Actions promotion history above.

## 3. Extract anchors from each DB

For a per-source guard, skip the `mkdir` and the two `vuls db fetch` lines: `baseline.db` and `target.db` are the files rebuilt in step 2, so run the searches in the directory that holds them. The fetches are for DB runs from before the per-source guard, whose two DBs are on GHCR.

```sh
# DB runs from before the per-source guard only:
mkdir -p /tmp/db-investigation && cd /tmp/db-investigation
vuls db fetch --dbpath ./baseline.db --repository <baseline ref> --no-progress
vuls db fetch --dbpath ./target.db   --repository <target   ref> --no-progress

# Builder version (vuls2). If different between b and t, builder is in scope.
vuls db search metadata --dbpath ./baseline.db | jq '{schema_version, last_modified, created_by}'
vuls db search metadata --dbpath ./target.db   | jq '{schema_version, last_modified, created_by}'

# Per-source raw and extracted commits.
vuls db search datasources --dbpath ./baseline.db | jq '.[] | select(.id=="<source>")'
vuls db search datasources --dbpath ./target.db   | jq '.[] | select(.id=="<source>")'
```

The `<source>` is the datasource id of a source in the lock (`db-0.lock.json` / `db-nightly.lock.json` in `vulsio/vuls-nightly-db`) — e.g. `ubuntu-cve-tracker`, `redhat-vex`, `debian-security-tracker-salsa`. The id can differ from the name in the lock (`redhat-vex-v1-rhel` adds the `redhat-vex` id).

For ubuntu specifically, only one source is enabled (`ubuntu-cve-tracker`). For other OS families, multiple sources may need to be checked.

## 4. Diff in the right order (rule out builder → extractor → orchestration → upstream)

### a. vuls2 builder

Compare `created_by` strings. If identical, builder is ruled out. If they differ, list vuls2's commits in the date range between the two strings' embedded timestamps before drawing conclusions:

```sh
gh api --paginate "repos/MaineK00n/vuls2/commits?per_page=100&since=<baseline_ts>&until=<target_ts>" \
  --jq '.[] | .sha[0:7] + " " + .commit.committer.date + " " + (.commit.message | split("\n")[0])'
```

### b. vuls-data-update extractor

The extractor binary that produced the extracted dotgit isn't recorded in the DB metadata. Approximate: look for commits touching `pkg/extract/<source>/` and `pkg/fetch/<source>/`, scoped to the date range between the two extracted commits' timestamps (from step 3).

**Rule-out first** — no checkout needed:

```sh
for p in pkg/extract/<source> pkg/fetch/<source>; do
  gh api --paginate "repos/MaineK00n/vuls-data-update/commits?per_page=100&path=$p&since=<baseline_ext_date>&until=<target_ext_date>" \
    --jq '.[] | .sha[0:7] + " " + .commit.committer.date + " " + (.commit.message | split("\n")[0])'
done
```

No commits → extractor is ruled out; move on to c. Commits found → they are candidates, and need a deep dive: the commits API truncates large patches and can't grep the tree, so use a real checkout. Prefer an existing local clone if the user has one; otherwise blobless-clone on demand:

```sh
[ -d /tmp/db-investigation/vuls-data-update ] || \
  git clone --filter=blob:none https://github.com/MaineK00n/vuls-data-update /tmp/db-investigation/vuls-data-update
git -C /tmp/db-investigation/vuls-data-update log -p \
  --since=<baseline_ext_date> --until=<target_ext_date> -- pkg/extract/<source> pkg/fetch/<source>
```

Read each candidate commit's diff and the surrounding extraction logic (the current `pkg/extract/<source>/` tree) before drawing conclusions — a commit touching the path is a candidate, not a verdict.

### c. extracted dotgit

```sh
vuls-data-update dotgit pull --dir /tmp/ex --checkout <main|nightly> --restore ghcr.io/vulsio/vuls-data-db:vuls-data-extracted-<source>
EX=/tmp/ex/ghcr.io/vulsio/vuls-data-db/vuls-data-extracted-<source>
git -C "$EX" log --format='%h %ci' <baseline_ext>..<target_ext>
git -C "$EX" diff --shortstat <baseline_ext>..<target_ext>
```

`--checkout` must match the branch of the triaged guard — `main` for a `@main` guard, `nightly` for a `@nightly` one (each source of a lock names its branch in `dotgit.branch`, and the guard of that branch's extract judges it). For a DB run from before the per-source guard, `main` for **DB**, `nightly` for **DB(Nightly)**. The default is `main`, and the anchor commits from step 3 may only exist on the matching branch. This is for the extracted dotgit only: the raw dotgit pull below stays at `--checkout main` for either branch, since the extract workflows read raw from `main` for `nightly` extracts too.

The range may span multiple commits. If it does, examine **each step**, not just the cumulative diff — different commits often represent different upstream activities (schema expansion vs. bulk triage, etc.).

### d. raw dotgit

```sh
vuls-data-update dotgit pull --dir /tmp/raw --checkout main --restore ghcr.io/vulsio/vuls-data-db:vuls-data-raw-<source>
RAW=/tmp/raw/ghcr.io/vulsio/vuls-data-db/vuls-data-raw-<source>
git -C "$RAW" log --format='%h %ci' <baseline_raw>..<target_raw>
git -C "$RAW" diff --shortstat <baseline_raw>..<target_raw>
```

If raw is unchanged but extracted moved → extractor is the source. If raw also changed → check step 4e before concluding "upstream": the raw repo records what the fetch *config* asked for, and that config lives in vuls-data-db itself.

### e. vuls-data-db fetch orchestration

Raw movement is only "upstream" if nobody changed what we fetch — and fetch scope lives in vuls-data-db itself: seed lists (`.github/workflows/*-targets.json`, e.g. `msuc-targets.json`), inline seed derivation in fetch workflow shell steps (e.g. the RSS pipeline and exclusion regex in `fetch-fortinet-cvrf.yml`), fetch schedules, and source enablement in the locks (`vulsio/vuls-nightly-db`; before the switch, the root `db-*.mk` files). List **all** merged commits in the **raw** anchor window — no path filter; the repo's merge volume is low enough that this is one API call and a handful of rows:

```sh
gh api --paginate "repos/vulsio/vuls-data-db/commits?per_page=100&since=<baseline_raw_date>&until=<target_raw_date>" \
  --jq '.[] | .sha[0:7] + " " + .commit.committer.date + " " + (.commit.message | split("\n")[0])'
```

`<baseline_raw_date>` / `<target_raw_date>` are the raw anchor commits' timestamps — already shown in the step 3 datasource records, or recoverable with `git -C "$RAW" show -s --format=%cI <baseline_raw|target_raw>`. The query reads vuls-data-db's default branch (`main`), which is correct for both branches — the `main|nightly` split applies to the dotgit repos and builder refs, not to this repo; every extract, guard and DB workflow runs from `main`.

Drill into hits in priority order: seed/target `.json` → `fetch-*.yml` → anything else; anything touching the failed source's fetch path is a candidate. Verify by intersecting the seed IDs a PR added (from `gh pr diff <n>`) with the basenames — path and extension stripped — of files added in the extracted diff (`git -C "$EX" diff --diff-filter=A --name-only <baseline_ext>..<target_ext>`): `comm -12` on the two sorted lists. A high overlap is the verdict.

## 5. Classify and cite

A guard that failed on a change judged correct is let through with `approve.yml`, from B to H, for that source and DB only; the failed job's summary prints the command under "Approve by hand". An override is for churn that recurs; a one-off change is approved.

Output the verdict as one of:

- **upstream-driven** — raw moved, no vuls-data-update extractor/fetch code changes in the window (step 4b), no fetch-orchestration changes in vuls-data-db (step 4e), builder unchanged. Show the smoking-gun raw status flip (e.g., `needs-triage → needed`) on a representative file. Usually legitimate: approve the change, and consider a per-target threshold override (see below) only if it recurs.
- **orchestration-driven** — raw moved because vuls-data-db changed what gets fetched (step 4e: seed/target registration, fetch workflow scope). Cite the vuls-data-db PR(s) and the seed↔added-ID overlap count. Usually an intentional one-time expansion: approve after inspection rather than adjusting thresholds.
- **extractor-driven** — raw unchanged but extracted moved. Show a same-file diff between `<baseline_ext>` and `<target_ext>` and link to the offending commit in `pkg/extract/<source>/`.
- **vuls2-builder-driven** — anchors unchanged but `created_by` differs. Link to the vuls2 commit in the date range.
- **threshold-only** — small baseline (e.g. `ubuntu_2604` with baseline ~200 detections) tripping the global threshold on routine noise. Recommend a per-file or per-ecosystem override on the axis that tripped:
  - Detection: `.thresholds.detection.overrides` in `db-guard.json` (entries like `ubuntu_2604=added:50`).
  - DB: `.thresholds.db.overrides` (entries like `ubuntu:26.04=added:80`).
  The list is read by the guards of every DB. For a run from before the per-source guard, the lists were the `env:` blocks of `db-main.yml` / `db-nightly.yml`.

The guard judges each target on separate axes — `added`, `changed` (db only) and `removed` — and the report's Summary row bolds the cell that tripped while the `## Details` headline names it: a db row reads `cpe / cisco-json (detection removed 12.3% > 10.0%)`, where `detection` / `kb` is the db sub-bucket that tripped and 10% is the db removed default; a detection row reads `ubuntu_2204 / ubuntu-oval (removed 12.3% > 5.0%)` against the detection removed default of 5%. Read the axis before classifying: an `added` trip is usually backfill and a candidate for an override; a `removed` or `changed` trip means detections disappeared or moved, so even an upstream-driven verdict should say *why* the loss is legitimate (upstream withdrawal, supersedence cycle, re-shard) before recommending an override on that axis.

Always cite at least one concrete CVE file diff (raw or extracted) as evidence — never just summarize "looks upstream".

**Write the final triage report to the user in Japanese** (日本語), regardless of the language used during investigation. Keep identifiers verbatim — commit hashes, digests, CVE IDs, tags, file paths, workflow/source names, and metric tables stay as-is; only the prose (verdict, reasoning, recommendations) is in Japanese.

## 6. Don't do this

- **NEVER run `gh workflow run` against this repo (vulsio/vuls-data-db) — under any circumstances.** This includes `approve.yml` and `promote-digest.yml`. `workflow_dispatch` here moves lock rows and production tags (`:0` / `:latest` / `:nightly`) and cannot be undone. If triage concludes a change should be approved (or, for a run from before the per-source guard, a candidate promoted), **present the exact command and stop** — a human runs it. This holds even if the user says "go ahead": your role ends at showing the command. Read-only `gh` (`gh run view` / `gh run list` / `gh api ...`) is fine.
- **Don't** diff `HEAD vs HEAD~1` of the dotgit and call it the answer. The two anchors may span multiple commits, and you'll miss the earlier ones.
- **Don't** treat the lock's row *now* as the baseline of a failed guard: a later guard or `approve.yml` may have moved it. The baseline is the B the failed job printed. (For a DB run from before the per-source guard, likewise, the baseline is what `:0` / `:latest` / `:nightly` pointed to **when the failed run executed**; use the promote-digest history.)
- **Don't** assume all-zero KB rates (`0.0% / 0.0% / 0.0%`) mean "nothing changed". The metric measures one specific aspect of the bolt buckets and can show 0% even when many CVE entries had their `Vulnerable` flag flipped. Cross-check with raw status histograms (`grep -E '"status":' | sort | uniq -c`).
- **Don't** auto-commit conclusions to memory. Each diff-guard failure has its own root cause; the procedure here is what should be remembered, not the verdict.
