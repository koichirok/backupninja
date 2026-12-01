Installation
============

On Debian, Ubuntu and derivatives
---------------------------------

Run `apt-get install backupninja`.

The fork's Ubuntu 22.04 and 24.04 packages are published as `.deb` files in
[GitHub Releases](https://github.com/koichirok/backupninja/releases). Download
the package for the target Ubuntu version and verify it against the release's
`SHA256SUMS`, then install it with `sudo apt install ./backupninja_..._all.deb`.
This is not an APT repository; updates must be downloaded and installed
separately. The package installs an hourly cron job. See
`/usr/share/doc/backupninja/README.Debian` for how to disable it.

By hand
-------

Requirements:

        bash gawk

Recommended:

        borgbackup cryptsetup duplicity flashrom gzip hwinfo rdiff-backup restic rsync sfdisk

To install backupninja, simply do the following:

        $ ./autogen.sh
        $ ./configure
        $ make
        $ make install

You may wish to change the install locations, or other options. To find
the available possibilities, run `./configure --help`.
