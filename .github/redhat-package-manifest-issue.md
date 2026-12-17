## Save the RHEL package manifest pages

Red Hat revises the RHEL package manifest at each minor release, in May and November. docs.redhat.com refuses CI, so the pages the tables are read from are saved by hand, and kept in `origin/` of the raw repository `vuls-data-raw-redhat-package-manifest`, each as saved, at the path of its URL. This issue is filed automatically in June and December. **Close it once the pages are saved again and pushed.**

### The pages

Check this list against the documentation first.
- RHEL 10 has a page for each repository, and [its Repositories page](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/plan-repositories) lists them.
- A new major release adds pages of its own.
- A release whose manifest moves to other pages leaves its old page to be deleted from `origin/`.

A page goes in `origin/` at the path of its URL after `https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/`, with `.html` added.

| Release | Page | In `origin/` |
|---|---|---|
| RHEL 8 | https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/8/html-single/package_manifest/index | `8/html-single/package_manifest/index.html` |
| RHEL 9 | https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html-single/package_manifest/index | `9/html-single/package_manifest/index.html` |
| RHEL 10 | https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/plan-baseos | `10/plan-baseos.html` |
|  | https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/plan-appstream | `10/plan-appstream.html` |
|  | https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/plan-crb | `10/plan-crb.html` |
|  | https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/plan-supplementary | `10/plan-supplementary.html` |
|  | https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/plan-extensions | `10/plan-extensions.html` |
|  | https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/plan-high_availability | `10/plan-high_availability.html` |

### Checklist

You need `vuls-data-update` from main (`go install github.com/MaineK00n/vuls-data-update/cmd/vuls-data-update@main`). You also need a GitHub token that can write the packages of vulsio, in `GITHUB_TOKEN` rather than on the command line. For example, run `gh auth refresh -s write:packages` once, then `export GITHUB_TOKEN="$(gh auth token)"`.

- [ ] Say in this issue that you are taking it, so that the other assignee does not save the pages too.
- [ ] Save each page from a browser, in a private window so that nothing of your account is saved with it, with "Save Page As": "Web Page, HTML only" (Firefox) or "Webpage, HTML Only" (Chrome).
- [ ] Note what the registry holds, then pull the raw repository, with its files on disk. The note comes first because a later step compares the registry with it: a push made after the note is caught then, even one made before your pull.

  ```sh
  vuls-data-update dotgit registry status ghcr.io/vulsio/vuls-data-db:vuls-data-raw-redhat-package-manifest > registry-at-pull.json
  vuls-data-update dotgit pull --restore --dir . --checkout main ghcr.io/vulsio/vuls-data-db:vuls-data-raw-redhat-package-manifest
  ```

- [ ] Put each saved page in `origin/` of the repository, as saved, at its path in the table, over the page there. For example:

  ```sh
  cp ~/Downloads/<the saved BaseOS page>.html ghcr.io/vulsio/vuls-data-db/vuls-data-raw-redhat-package-manifest/origin/10/plan-baseos.html
  ```

  Delete from `origin/` any page that the list no longer has. A page left behind by a manifest that moved holds the same tables as the new pages, and the next step refuses both.
- [ ] Read the tables again:

  ```sh
  vuls-data-update fetch redhat-package-manifest --dir ghcr.io/vulsio/vuls-data-db/vuls-data-raw-redhat-package-manifest
  ```

  It reads every page in `origin/` before writing anything, and never writes `origin/`. It fails on a page put at another path than its URL's, naming the path the page belongs at, and on a page that is not one of the manifest. A run that fails leaves the repository as it was.
- [ ] See what changed with `git status` and `git diff --stat -- package module` in the repository.
  - The tables are what tell whether the manifest changed.
  - A page saved again differs even where its tables do not: the site around the document changes with each build, and the pages of RHEL 8 and 9 carry ids that each build generates anew.
  - Commit the pages even when no table changed, so that `origin/` holds the latest copy of each page.
- [ ] Commit, and check that the commit was made: the last command shows your name and both trailers. Stop here if `git commit` failed, for example on a signing key it could not use.
  - The commit is made in your name, from your global git config, so that it shows who saved the pages. The repository's own config names GitHub Action, as CI commits.
  - It names the build that rebuilt the tables in the trailers `.github/actions/commit` writes for a job, which vuls-data-update's extract reads. So the trailers are read from the `vuls-data-update` that ran the fetch.

  ```sh
  b="$(command -v vuls-data-update)"
  v="$(go version -m "${b}" | awk -F '\t' '$2 == "mod" { print $4; exit }')"
  g="$(go version -m "${b}" | head -n 1)"; g="${g#"${b}: "}"
  git -C ghcr.io/vulsio/vuls-data-db/vuls-data-raw-redhat-package-manifest add -A
  git -C ghcr.io/vulsio/vuls-data-db/vuls-data-raw-redhat-package-manifest -c user.name="$(git config --global user.name)" -c user.email="$(git config --global user.email)" commit -m "save the RHEL package manifest pages" --trailer "Vuls-Data-Update: ${v}" --trailer "Go-Version: ${g}"
  git -C ghcr.io/vulsio/vuls-data-db/vuls-data-raw-redhat-package-manifest log -1 --format='%an <%ae>%n%(trailers:only)'
  ```

- [ ] Check that nothing was pushed to the registry since your note, and that no workflow that pushes this tag is running. A push replaces the tag, so yours would take back what was pushed since, such as the other assignee's pages or a commit of the fetch job. If the registry changed, pull again into a new directory and start over from there. If a workflow is running, wait for it to finish, then check again.

  ```sh
  vuls-data-update dotgit registry status ghcr.io/vulsio/vuls-data-db:vuls-data-raw-redhat-package-manifest > registry-now.json && cmp registry-at-pull.json registry-now.json && echo "nothing was pushed since the note"
  for w in pipelines.yml fetch-redhat-package-manifest.yml gc.yml archive.yml truncate.yml restore-all.yml restore.yml; do gh run list --repo vulsio/vuls-data-db --workflow "$w" --status in_progress; done
  ```

  These workflows push this tag. The fetch job (fetch-redhat-package-manifest.yml, which Pipelines runs) pushes only when it commits. The others always push, whether dispatched on their own or run by another workflow: the Git GC (gc.yml), the archive (archive.yml, which Pipelines runs after the fetch), truncate.yml, and a restore (restore.yml, which restore-all.yml runs).
- [ ] Compress, and push the repository to the registry:

  ```sh
  vuls-data-update dotgit compress ghcr.io/vulsio/vuls-data-db/vuls-data-raw-redhat-package-manifest && vuls-data-update dotgit registry push --force ghcr.io/vulsio/vuls-data-db:vuls-data-raw-redhat-package-manifest vuls-data-raw-redhat-package-manifest.tar.zst
  ```

- [ ] After the next Pipelines run of the 12 h tier, check two things: its fetch of vuls-data-raw-redhat-package-manifest passed, and the repository still holds your commit.
- [ ] Close this issue.
