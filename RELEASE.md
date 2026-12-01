# Releasing this fork

Ubuntu 22.04 (jammy) and 24.04 (noble) use the packaging in `debian/` on
`master`. It is based on Ubuntu's `backupninja 1.2.2-1` source package; it is
not the upstream `debian` branch. The packages use the same name as Ubuntu's
official package and install the package-managed hourly cron job.

## Prepare a release

1. Update `configure.ac`, `CHANGELOG.md` and the top entry in
   `debian/changelog`. Give the fork a distinct upstream version, for example
   `1.2.2+koichirok.2`, and a Debian revision, for example
   `1.2.2+koichirok.2-1`. Increase the fork version for each release so that
   the Git tag is unique. Check version ordering with `dpkg --compare-versions`.
2. Update the packaging and its examples when the source changes. Review build
   dependencies, runtime dependencies and the package's configuration files.
3. Run the full suite with `bash test/docker.sh`. To build and test either
   package locally with Docker, run one or both of:

   ```sh
   docker build --build-arg UBUNTU_VERSION=22.04 \
     --file test/package/Dockerfile --output type=local,dest=packages/jammy .
   docker build --build-arg UBUNTU_VERSION=24.04 \
     --file test/package/Dockerfile --output type=local,dest=packages/noble .
   ```

   These builds use disposable containers, upgrade from the corresponding
   Ubuntu package, check configuration preservation, and test a fresh install
   with a smoke test. These installations run only in the build container.
   The build produces an unsigned binary package; the tag's source archive is
   available from the GitHub release. The suffixes `+ubuntu22.04.1` and
   `+ubuntu24.04.1` distinguish the packages built for each Ubuntu release.
4. Commit and push the changes, then create and push a tag matching the
   upstream part of `debian/changelog`, prefixed with `v`, for example
   `v1.2.2+koichirok.1`. Do not reuse a published version or tag.

## Publication

The Ubuntu packages workflow builds and tests both packages on pull requests
and `master` pushes. A matching tag push additionally runs the full integration
suite and publishes a GitHub Release only when all jobs succeed. The release
contains both `.deb` files and `SHA256SUMS`. Checksums detect accidental
corruption; they are not an independent signature or proof of provenance.

The workflow first creates a draft release and then publishes it. If publication
fails after the draft is created, inspect the draft and assets before deleting
or completing it manually; rerunning the release job cannot create a second
release for the same tag. GitHub Releases is not an APT repository, so consumers
must explicitly download and install updates.

For the original upstream release process, see the `RELEASE.md` file in the
upstream `backupninja-1.2.2` tag.
