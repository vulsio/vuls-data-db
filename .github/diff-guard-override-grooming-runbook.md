# diff-guard override grooming — runbook

Executable procedure for the periodic re-triage of the diff-guard per-target
threshold overrides. It is triggered by the auto-filed `diff-guard-grooming`
issue (see `.github/workflows/diff-guard-override-grooming.yml`); hand this
runbook to whoever works that issue — human or LLM. The issue body carries the
*policy* (the summary); this file is the *procedure*.

Repo: `vulsio/vuls-data-db`. The `gh` commands below omit
`--repo vulsio/vuls-data-db` for brevity — add it, or run from a clone.

## What you are grooming

The diff guard runs per source, right after each extract
(`.github/workflows/guard-extracted.yml`). Neither DB workflow has a DB-side
guard: `db-main.yml` (workflow name `DB`, published as `:0` and `:latest`)
builds from `db-0.lock.json` and `db-nightly.yml` (`DB(Nightly)`, `:nightly`)
from `db-nightly.lock.json`, both in `vulsio/vuls-nightly-db`, and a lock's
rows are moved by the guard of the branch they name. A guard that fails shows
up as a `guard <source>@main` or `guard <source>@nightly` job in
`Pipelines` (or in a hand-dispatched extract run), and its row stays where it was
until a later extract passes or an operator moves it with `approve.yml`.

Each guard builds two small DBs that hold only the source under test (or its
group in `db-guard.json`, e.g. the five Microsoft sources): one at the lock's
commit B, one at the extracted head H. It installs the vuls2 ref of the DB
(`.dbs.<db>.vuls2` in `db-guard.json`: `main` for DB `0`, `nightly` for
`nightly`) and runs only the fixtures the source lists there.

The guard judges every target on separate change axes — **added**, **changed**
(`vuls diff db` only; `vuls diff detection` compares CVE ID sets and has no
content to call changed) and **removed** — each against its own threshold.
Additions are the routine pattern of vulnerability data and get a generous
default; removals and changes stay tight. The defaults and the two override
lists are in `.thresholds` of `db-guard.json`, one set for the guards of every
DB:

- `vuls diff db` — defaults in `.thresholds.db.defaults` (`added:30`,
  `changed:10`, `removed:10`); overrides in `.thresholds.db.overrides`.
  Keys are `<ecosystem>` (all data sources in that ecosystem) or
  `<ecosystem>/<source>` (a single source, e.g. `cpe/cisco-json` — wins over
  the ecosystem key).
- `vuls diff detection` — defaults in `.thresholds.detection.defaults`
  (`added:30`, `removed:5`); overrides in `.thresholds.detection.overrides`.
  Keys are `<scan-result-file>` (all data sources detected in that file) or
  `<scan-result-file>/<source>` (a single source, e.g. `cpe_jvn/jvn-feed-rss`
  — wins over the file key).

A default entry is `<axis>:<rate>`; an override entry is the same with a
target key in front, `<key>=<axis>:<rate>` (e.g. `ubuntu_2604=added:50`,
`cpe/cisco-json=removed:25`), and relaxes **only the axis it names**; the same
key may appear on several entries, one per axis. Precedence is resolved per
axis: `<key>/<source>` beats `<key>` beats the axis default.

The guard judges pass/fail per (ecosystem, source) / (file, source) — "target"
below means that pair, and the report prints one row per pair. Both key
vocabularies use the vuls2 source IDs (e.g. `cisco-json`, `jvn-feed-rss`).

Goal: re-derive both lists from the last ~2 months of data so they neither go
stale (overrides for targets that have calmed down) nor miss newly-recurring
churn. The whole list is re-derived, not just appended to. Each (target, axis)
is judged on its own distribution: a target may keep an `added` override and
lose its `removed` one.

## Step 1 — Collect the guard jobs

Window: the trailing ~2 months from today. Metadata only (cheap). The guards
run inside the extract workflows; almost all of them in `Pipelines`, a few
in extracts dispatched by hand. `Pipelines` runs 18 times a day, so two months
take over 1,000 runs, and the API returns at most 1,000 runs for a `created`
filter: query one month at a time. Until the window starts after `Pipelines`
replaced `Extract All`, the guards before the switch are in `extract-all.yml`
and `extract-nvd-cve.yml` runs:

```
for w in pipelines.yml extract-main.yml extract-redhat.yml extract-redhat-rhel-csaf-or-vex.yml extract-all.yml extract-nvd-cve.yml; do
  for m in '<YYYY-MM-DD>..<YYYY-MM-DD>' '<YYYY-MM-DD>..<YYYY-MM-DD>'; do
    gh run list --workflow "$w" --created "$m" --limit 1000 \
      --json databaseId,conclusion,createdAt,workflowName
  done
done
gh api --paginate "repos/vulsio/vuls-data-db/actions/runs/<run-id>/jobs?per_page=100" \
  --jq '.jobs[] | select(.name | test("guard .*@(main|nightly) / guard ")) | {name, conclusion, id}'
```

(`gh run view <run-id> --json jobs` works for a small run; a `Pipelines`
run has a few hundred jobs and needs the paginated API.) A source whose
extracted head is already the lock's commit ("already at" in `plan`), a held
row, and a source that is in no lock get a `plan` job only: their `guard` job
is skipped and there is nothing to read. An extract that made no commit
still runs the guard when the lock is behind its head, e.g. after a failed
guard left the row at B; such a job judges the same B..H again and belongs
in the window like any other.

## Step 2 — Decide which job logs to read

Each guard job that ran judged one source from the lock's commit B to the
extracted head H; the `plan` job next to it prints `db-<db>.lock.json:
<source> <B> -> <H> (diff: true)`. Group the jobs by (lock, source, B, H):

- **FAIL jobs** — a failed guard leaves the row at B, so every later extract
  judges the same change again (with a newer H once the source moves on)
  until it passes or an operator approves it. A streak of failures of one
  source is one *event*; read 1–2 representative logs per event.
- **PASS jobs** — every one of them carries signal: `plan` skips a source
  whose head is already in the lock, so a guard that ran compared two
  different commits. Jobs with the same (lock, source, B, H) are a re-run of
  the same comparison; read one.
- A source marked `"diff": false` in `db-guard.json` is built but not
  diffed; its jobs have no report.

The two branches of a source have independent commit histories and are
judged by different vuls2 refs, so keep `@main` and `@nightly` jobs apart
when tabulating — but they feed one override list (Step 6).

Fetching logs is the expensive part — fan the reads out in parallel (jobs are
independent; e.g. several parallel workers/agents).

**Runs from before the per-source guard.** Until #268 (2026-12-01) for
nightly, and until the main DB moved to its lock, `db-nightly.yml` and
`db-main.yml` ran a DB-side guard over the whole DB against the previously
published one. While such runs are still inside the window, read them as
before (`gh run list --workflow db-main.yml ...`, FAIL runs grouped into
events, PASS runs sampled), but do not carry their rates over unchecked: the
whole-DB reports have other denominators than a one-source DB. A CPE source
that vuls0 suppresses behind NVD has a far smaller baseline in the full DB
(#289: `cpe_nvd` / `vulncheck-nist-nvd2` at 22–56 CVEs there, 569 in the
guard's own DB), and a baseline that waited days for a promotion shows the
sum of those days. Prefer the per-source reports wherever the window has
them.

## Step 3 — Extract the change-rate rows

```
gh run view --job <job-id> --log
```

(While the run is still in progress, or when `gh` refuses a run with too many
jobs, fetch the job's log from the API instead:
`gh api --allow-escape-sequences repos/vulsio/vuls-data-db/actions/jobs/<job-id>/logs > job.log`.
Since gh 2.97.0, `gh api` refuses a response with terminal escape sequences
unless given `--allow-escape-sequences`, and job logs can carry ANSI colour
codes; strip them before reading, e.g. `sed 's/\x1b\[[0-9;]*[A-Za-z]//g' job.log`.)

The diff guard is a composite action; in these workflows its sub-steps may
appear as `UNKNOWN STEP` in the log — **do not grep on the step name.** Grep on
the report-table rows instead.

The `Run diff guard` step prints a markdown report per diff. Column layouts vary
slightly by `vuls` version, so read the header row to map columns. Typical:

- **`vuls diff detection`** — `| Name | Source | Baseline | Target | Added | Removed | Rate (added / removed) | Threshold (added / removed) | Result |`
- **`vuls diff db`** — `| Ecosystem | Source | Detection (added / changed / removed) | KB (added / changed / removed) | Threshold (added / changed / removed) | Result |`

Rate cells hold one value per axis in the order the header gives; a value
above its threshold is wrapped in `**bold**`, and the `## Details` headline of
a FAIL row names the tripped (bucket, axis) with rate and threshold.

(Reports from vuls2 builds predating the axis split carry a single combined
`Change Rate` column — `added + removed` for detection, and for db
`added + removed + 2 × changed` per bucket. For detection the per-axis rates
can be recomputed exactly from the `Added` / `Removed` / `Baseline` columns;
for db the `## KB` table carries `Added` / `Removed` / `Changed` counts, so
its per-axis rates are exact over `Baseline KB Keys`, while the `## Detection`
table only gives upper bounds from its criterion counts — `removed ≤ (Baseline
− Matched Criterions) / Baseline × 100`, `added ≤ (Target − Matched) /
Baseline × 100`, `changed ≤ min(Baseline − Matched, Target − Matched) /
Baseline × 100` — all in percent like the report's rate cells. A zero
baseline follows the report's own convention: the rate is 100% when the axis
count is non-zero and 0% otherwise. Reports predating the per-source split
additionally lack the `Source` column and carry one row per ecosystem/file —
map columns from the header row and treat those rows as the
ecosystem-/file-wide aggregate.)

For each job read, record per target: name, the rate of every axis, and
Result (PASS / FAIL). The report lists every target of the DB the guard
built, i.e. of the one source (or its group) under test, so a target's
distribution over the window comes from the jobs of the source that feeds it.

## Step 4 — Per-entry decision: drop / narrow / keep

For **each entry currently in the override lists** — one entry is one
(target, axis) — build that axis' rate distribution for the target over the
window from the jobs read, then:

| observed over the window | action |
|---|---|
| max rate on that axis ≤ the axis' **default** threshold (added 30% / db changed 10% / db removed 10% / detection removed 5%) | **drop** the override |
| max rate ≤ a value lower than the current override | **narrow** to `(observed peak) + headroom` |
| still needs the current value | **keep** |

- **Headroom** — roughly 1.3–2× the observed peak. Exception: a *fast-growing
  new distro* (a just-released stable still backfilling CVEs, etc.) warrants
  forward-looking headroom beyond today's peak, since its rate will keep
  climbing — re-loosening every cycle is worse than one wider band. Record the
  reasoning in the PR.
- **Stuck-batch caveat** — a target showing a *flat or slowly growing rate
  across a streak of failed guards of one source* is one upstream batch
  judged again at every extract while its row waits at B; count it as **one
  event**, not N. Recurrence is judged by distinct events, not job count.

## Step 5 — Additive pass: new overrides

From the FAIL events, find (target, axis) pairs *not* currently overridden
that tripped the guard. Add an override only for **recurring upstream-driven
churn that is not a regression**, and only on the axis that tripped — a
`removed` override says "this source routinely loses this share of its
detections", which deserves a sentence of evidence in the PR (e.g. a monthly
supersedence cycle), not just a FAIL count:

- ✅ new distro generations, recent releases, rolling releases, periodic
  vendor-data cycles — recurring across **multiple distinct events**;
- ❌ one-off spikes; a single stuck batch; EOL-distro anomalies; a brand-new
  ecosystem with an empty baseline (100% — gone once the row has moved, by a
  pass or by `approve.yml`).

Same criteria as #152 / #153 — see those PRs for worked FAIL tables and
include/exclude rationale.

## Step 6 — Apply

Edit `.thresholds` in `db-guard.json`. It is the only place the thresholds
live, and the guards of every DB read it:

- `.thresholds.db.overrides` / `.thresholds.detection.overrides`.
- One `"<key>=<axis>:<rate>"` string per entry. JSON has no comments, and
  vuls2's override parser would reject one inside an entry: per-entry
  rationale goes in the PR description.
- Prefer the **narrowest key and axis that cover the churn**: if only one
  source in an ecosystem (or in a file) is churning, use the slash-qualified
  key (`cpe/jvn-feed-rss=added:…`, `cpe_jvn/jvn-feed-rss=added:…`) instead of
  loosening the whole ecosystem/file — a wide key re-masks the other sources
  sharing it — and name only the axis that tripped, so the other axes keep
  their default.
- The list is shared: an entry applies to the `@main` and the `@nightly`
  guard of a source alike. The two see the same upstream on different
  extractor and vuls2 versions, so size an entry for the larger of the two
  distributions, and say in the PR which branch needed it.

## Step 7 — Ship

- Commit on a topic branch off the latest `main`; open a PR.
- Put the FAIL/PASS evidence and the per-entry drop / narrow / keep / add
  rationale in the PR description (mirror the format of #152 / #153).
- Link the PR back to the `diff-guard-grooming` issue, then **close that
  issue** — its checklist's last item.
