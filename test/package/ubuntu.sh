#!/bin/bash
set -euo pipefail
trap 'echo "Package validation failed at line $LINENO: $BASH_COMMAND" >&2' ERR

release=${1:?Ubuntu version is required}
. /etc/os-release
if [[ "$ID" != ubuntu || "$VERSION_ID" != "$release" ]]; then
    echo "Expected Ubuntu $release, found $PRETTY_NAME" >&2
    exit 1
fi

base_version=$(dpkg-parsechangelog -SVersion)
version="${base_version}+ubuntu${release}.1"
export DEBFULLNAME="Koichirok"
export DEBEMAIL="koichirok@users.noreply.github.com"
dch --newversion "$version" --distribution "$VERSION_CODENAME" \
    "Build for Ubuntu $release."
dpkg-buildpackage -us -uc -b

deb="../backupninja_${version}_all.deb"
test -f "$deb"
test "$(dpkg-deb -f "$deb" Version)" = "$version"
test "$(dpkg-deb -f "$deb" Architecture)" = all

# The Ubuntu container image excludes documentation by default.
rm /etc/dpkg/dpkg.cfg.d/excludes
apt-get install -y --no-install-recommends backupninja
printf '\n# package-upgrade-test\n' >> /etc/backupninja.conf
apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confold "$deb"
test "$(dpkg-query -W -f='${Version}' backupninja)" = "$version"
grep -Fxq '# package-upgrade-test' /etc/backupninja.conf

apt-get purge -y backupninja
apt-get install -y --no-install-recommends "$deb"
test "$(dpkg-query -W -f='${Version}' backupninja)" = "$version"
test "$(stat -c '%a' /etc/backup.d)" = 2770
test -f /etc/cron.d/backupninja
test -f /usr/share/backupninja/gitlab
test -f /usr/share/doc/backupninja/examples/example.gitlab
grep -Fxq "version=\"${base_version%-*}\"" /usr/sbin/backupninja

mkdir -p /tmp/package-smoke/backup.d /tmp/package-smoke/log
chmod 0750 /tmp/package-smoke/backup.d
cat > /tmp/package-smoke/backupninja.conf <<'EOF'
when = manual
loglevel = 5
reportemail = root
reportsuccess = no
reportinfo = no
reportwarning = yes
reportspace = no
logfile = /tmp/package-smoke/log/backupninja.log
configdirectory = /tmp/package-smoke/backup.d
scriptdirectory = /usr/share/backupninja
libdirectory = /usr/lib/backupninja
usecolors = no
EOF
cat > /tmp/package-smoke/backup.d/test.sh <<'EOF'
printf 'package-smoke-test\n' > /tmp/package-smoke/result
EOF
chmod 0640 /tmp/package-smoke/backup.d/test.sh
backupninja -f /tmp/package-smoke/backupninja.conf --run /tmp/package-smoke/backup.d/test.sh
grep -Fxq package-smoke-test /tmp/package-smoke/result

mkdir -p /output
cp "$deb" /output/
