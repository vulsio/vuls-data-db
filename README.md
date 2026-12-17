# vuls-data-db
### Ubuntu kernel package Kbuild

The `Fetch Ubuntu Kernel Package Kbuild` workflow archives the pinned Jammy
package inputs under `origin/` and publishes their package evidence under
`raw/` in `ghcr.io/vulsio/vuls-data-db:vuls-data-raw-ubuntu-kbuild-package`.
It checks that `raw/` can be regenerated from the saved origin before publishing.
The `kernel-reachability compare --package-kbuild` argument is the restored
dataset's `raw/` directory.

Before enabling the scheduled run, deploy the fetcher to vuls-data-update
`main` and run the `Initialize` workflow with kind `raw` and target
`ubuntu-kbuild-package` to create the empty dotgit image.
