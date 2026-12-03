setup() {
    libdirectory="${BATS_TEST_DIRNAME}/../lib"
    . "$libdirectory/tools"
    setfile "${BATS_TEST_TMPDIR}/transport.conf"
    setsection ""
    debug() { :; }
    fatal() { echo "Fatal: $*" >&2; exit 2; }
    mkdir -p "${BATS_TEST_TMPDIR}/bin"
    export PATH="${BATS_TEST_TMPDIR}/bin:$PATH"
}

write_mock_runtime() {
    cat > "${BATS_TEST_TMPDIR}/bin/$1" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >> "$TRANSPORT_LOG"
[ -z "$TRANSPORT_ARGS" ] || printf '<%s>\n' "$@" >> "$TRANSPORT_ARGS"
[ -z "$TRANSPORT_PWD" ] || printf '%s\n' "$PWD" >> "$TRANSPORT_PWD"
if { [ "$1" = compose ] && [ "$2" = config ] && [ "$3" = --services ]; } || \
   { [ "$1" = config ] && [ "$2" = --services ]; }; then
    echo database
elif [ "$1" = compose ] && [ "$2" = ps ] && [ "$3" = -q ]; then
    echo container-id
fi
EOF
    chmod +x "${BATS_TEST_TMPDIR}/bin/$1"
}

@test "local transport executes commands without a wrapper" {
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = local
EOF

    transport_init
    run runcmd printf '%s' 'value with spaces'

    [ "$status" -eq 0 ]
    [ "$output" = 'value with spaces' ]
}

@test "podman transport preserves execution options as arguments" {
    export TRANSPORT_LOG="${BATS_TEST_TMPDIR}/transport.log"
    write_mock_runtime podman
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = podman
container = database container
user = postgres
workdir = /var/lib/postgresql data
environment = MODE=backup value
EOF

    transport_init
    runcmd command 'argument with spaces'

    run grep -Fx 'database container' "$TRANSPORT_LOG"
    [ "$status" -eq 0 ]
    run grep -Fx '/var/lib/postgresql data' "$TRANSPORT_LOG"
    [ "$status" -eq 0 ]
    run grep -Fx 'MODE=backup value' "$TRANSPORT_LOG"
    [ "$status" -eq 0 ]
    run grep -Fx 'argument with spaces' "$TRANSPORT_LOG"
    [ "$status" -eq 0 ]
}

@test "transport action options override inherited values and select configured runtimes" {
    export TRANSPORT_LOG="${BATS_TEST_TMPDIR}/transport.log"
    export TRANSPORT_ARGS="${BATS_TEST_TMPDIR}/transport.args"
    export TRANSPORT_PWD="${BATS_TEST_TMPDIR}/transport.pwd"
    write_mock_runtime podman
    write_mock_runtime docker-compose
    mkdir "${BATS_TEST_TMPDIR}/action project"
    export container=inherited-container user=inherited-user workdir=/inherited-work \
        environment=INHERITED=yes projectdir="${BATS_TEST_TMPDIR}/missing-project" \
        service=inherited-service docker_compose=missing-compose podman=missing-podman \
        docker=missing-docker transport=local

    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = podman
container = action-container
user = action-user
workdir = /action-work
environment = ACTION_MODE=selected
podman = podman
EOF
    transport_init
    [ "${transport_name:-}" = podman ]
    runcmd printf result
    grep -Fxq '<action-container>' "$TRANSPORT_ARGS"
    grep -Fxq '<action-user>' "$TRANSPORT_ARGS"
    grep -Fxq '</action-work>' "$TRANSPORT_ARGS"
    grep -Fxq '<ACTION_MODE=selected>' "$TRANSPORT_ARGS"
    if grep -q inherited "$TRANSPORT_ARGS"; then false; fi

    : > "$TRANSPORT_ARGS"
    write_mock_runtime docker
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = docker
container = action-container
docker = docker
EOF
    transport_init
    runcmd printf result
    grep -Fxq '<action-container>' "$TRANSPORT_ARGS"
    if grep -q inherited "$TRANSPORT_ARGS"; then false; fi

    : > "$TRANSPORT_ARGS"
    : > "$TRANSPORT_PWD"
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = docker-compose
projectdir = ${BATS_TEST_TMPDIR}/action project
service = database
user = action-user
workdir = /action-work
environment = ACTION_MODE=selected
docker_compose = docker-compose
EOF
    transport_init
    runcmd printf result
    grep -Fxq '<database>' "$TRANSPORT_ARGS"
    grep -Fxq '<action-user>' "$TRANSPORT_ARGS"
    grep -Fxq '</action-work>' "$TRANSPORT_ARGS"
    grep -Fxq '<ACTION_MODE=selected>' "$TRANSPORT_ARGS"
    if grep -q inherited "$TRANSPORT_ARGS"; then false; fi
    grep -Fxq "${BATS_TEST_TMPDIR}/action project" "$TRANSPORT_PWD"
}

@test "docker compose validates the service and wraps commands" {
    export TRANSPORT_LOG="${BATS_TEST_TMPDIR}/transport.log"
    write_mock_runtime docker
    mkdir "${BATS_TEST_TMPDIR}/compose project"
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = docker-compose
projectdir = ${BATS_TEST_TMPDIR}/compose project
service = database
EOF

    transport_init
    runcmd command argument

    grep -Fxq compose "$TRANSPORT_LOG"
    grep -Fxq exec "$TRANSPORT_LOG"
    grep -Fxq -- -T "$TRANSPORT_LOG"
    grep -Fxq database "$TRANSPORT_LOG"
}

@test "docker compose service validation uses exact names" {
    export TRANSPORT_LOG="${BATS_TEST_TMPDIR}/transport.log"
    write_mock_runtime docker
    mkdir "${BATS_TEST_TMPDIR}/compose"
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = docker-compose
projectdir = ${BATS_TEST_TMPDIR}/compose
service = data.*
EOF

    run transport_init

    [ "$status" -eq 2 ]
    [[ "$output" = *"Service 'data.*' does not exist"* ]]
}

@test "docker compose rejects failed validation even when stdout contains the service" {
    export TRANSPORT_LOG="${BATS_TEST_TMPDIR}/transport.log"
    write_mock_runtime docker
    printf 'echo database\nexit 1\n' >> "${BATS_TEST_TMPDIR}/bin/docker"
    mkdir "${BATS_TEST_TMPDIR}/compose"
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = docker-compose
docker_compose = docker
projectdir = ${BATS_TEST_TMPDIR}/compose
service = database
EOF
    run transport_init
    [ "$status" -eq 2 ]
    [[ "$output" = *"Cannot list services"* ]]
}

write_tar_runtime() {
    # exec runs tar locally; FAIL_TAR makes the transfer fail midway
    cat > "${BATS_TEST_TMPDIR}/bin/$1" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$TRANSPORT_LOG"
if [ "$1" = cp ]; then
    [ "$#" -eq 3 ] && [ "$3" = - ] || exit 90
    source=${2#*:}
    if [ "$FAIL_COPY" = truncated ]; then
        tar -cf - -C "$source" . | head -c 1600
        exit 0
    fi
    tar -cf - -C "$source" . || exit
    if [ -n "$FAIL_COPY" ]; then
        echo 'copy interrupted' >&2
        exit 1
    fi
    exit 0
fi
[ "$1" = exec ] || exit 0
shift
while [[ "$1" == -* ]]; do shift; done
shift
if [ -n "$FAIL_TAR" ]; then
    printf 'garbage'
    exit 1
fi
exec "$@"
EOF
    chmod +x "${BATS_TEST_TMPDIR}/bin/$1"
}

@test "container transport fetches into an explicit host directory" {
    export TRANSPORT_LOG="${BATS_TEST_TMPDIR}/transport.log"
    write_tar_runtime docker
    mkdir -p "${BATS_TEST_TMPDIR}/remote/sub"
    echo new > "${BATS_TEST_TMPDIR}/remote/db.sql"
    echo nested > "${BATS_TEST_TMPDIR}/remote/sub/x.sql"
    ln -s /etc/passwd "${BATS_TEST_TMPDIR}/remote/link"
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = docker
container = database
hostbackupdir = ${BATS_TEST_TMPDIR}/host backup
EOF

    transport_init
    warning() { echo "Warning: $*" >> "${BATS_TEST_TMPDIR}/warnings"; }
    transport_finalize "${BATS_TEST_TMPDIR}/remote"

    grep -Fxq "exec -i database tar -cf - -C ${BATS_TEST_TMPDIR}/remote ." "$TRANSPORT_LOG"
    [ "$(cat "${BATS_TEST_TMPDIR}/host backup/db.sql")" = new ]
    [ "$(cat "${BATS_TEST_TMPDIR}/host backup/sub/x.sql")" = nested ]
    [ ! -e "${BATS_TEST_TMPDIR}/host backup/link" ]
    grep -q "Not installing 'link'" "${BATS_TEST_TMPDIR}/warnings"
    [ -z "$(find "${BATS_TEST_TMPDIR}/host backup" -mindepth 1 -maxdepth 1 -name '*backupninja-fetch*' -print -quit)" ]
}

@test "failed fetch keeps previous host backups" {
    export TRANSPORT_LOG="${BATS_TEST_TMPDIR}/transport.log" FAIL_TAR=1
    write_tar_runtime docker
    mkdir -p "${BATS_TEST_TMPDIR}/remote" "${BATS_TEST_TMPDIR}/host"
    echo new > "${BATS_TEST_TMPDIR}/remote/db.sql"
    echo previous > "${BATS_TEST_TMPDIR}/host/db.sql"
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = docker
container = database
hostbackupdir = ${BATS_TEST_TMPDIR}/host
EOF

    transport_init
    run transport_finalize "${BATS_TEST_TMPDIR}/remote"

    [ "$status" -eq 2 ]
    [[ "$output" = *"previous backups were left unchanged"* ]]
    [ "$(cat "${BATS_TEST_TMPDIR}/host/db.sql")" = previous ]
    [ "$(ls -A "${BATS_TEST_TMPDIR}/host")" = db.sql ]
}

@test "Podman fetch uses configured cp instead of a broken exec stream" {
    export TRANSPORT_LOG="${BATS_TEST_TMPDIR}/transport.log" FAIL_TAR=1
    write_tar_runtime "podman's runtime"
    mkdir -p "${BATS_TEST_TMPDIR}/remote dir/sub" "${BATS_TEST_TMPDIR}/host backup"
    dd if=/dev/urandom of="${BATS_TEST_TMPDIR}/remote dir/db.sql" bs=1024 count=1024 status=none
    echo nested > "${BATS_TEST_TMPDIR}/remote dir/sub/x.sql"
    echo hidden > "${BATS_TEST_TMPDIR}/remote dir/.hidden"
    echo previous > "${BATS_TEST_TMPDIR}/host backup/db.sql"
    ln -s /etc/passwd "${BATS_TEST_TMPDIR}/remote dir/link"
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = podman
podman = ${BATS_TEST_TMPDIR}/bin/podman's runtime
container = database
user = postgres
workdir = /tmp
environment = MODE=backup
hostbackupdir = ${BATS_TEST_TMPDIR}/host backup
EOF

    transport_init
    warning() { echo "Warning: $*" >> "${BATS_TEST_TMPDIR}/warnings"; }
    umask 077
    transport_finalize "${BATS_TEST_TMPDIR}/remote dir/"

    grep -Fxq "cp database:${BATS_TEST_TMPDIR}/remote dir/. -" "$TRANSPORT_LOG"
    [ "$(wc -l < "$TRANSPORT_LOG")" -eq 1 ]
    cmp "${BATS_TEST_TMPDIR}/remote dir/db.sql" "${BATS_TEST_TMPDIR}/host backup/db.sql"
    [ "$(stat -c %a "${BATS_TEST_TMPDIR}/host backup/db.sql")" = 600 ]
    [ "$(cat "${BATS_TEST_TMPDIR}/host backup/sub/x.sql")" = nested ]
    [ "$(cat "${BATS_TEST_TMPDIR}/host backup/.hidden")" = hidden ]
    [ ! -e "${BATS_TEST_TMPDIR}/host backup/link" ]
    grep -q "Not installing 'link'" "${BATS_TEST_TMPDIR}/warnings"
    [ -z "$(find "${BATS_TEST_TMPDIR}/host backup" -name '.backupninja-fetch.*' -print)" ]
}

@test "failed Podman cp discards partial files and keeps previous host backups" {
    export TRANSPORT_LOG="${BATS_TEST_TMPDIR}/transport.log"
    write_tar_runtime podman
    mkdir -p "${BATS_TEST_TMPDIR}/remote" "${BATS_TEST_TMPDIR}/host"
    dd if=/dev/zero of="${BATS_TEST_TMPDIR}/remote/db.sql" bs=1024 count=4 status=none
    echo previous > "${BATS_TEST_TMPDIR}/host/db.sql"
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = podman
container = database
hostbackupdir = ${BATS_TEST_TMPDIR}/host
EOF

    transport_init
    for failure in interrupted truncated; do
        export FAIL_COPY="$failure"
        run transport_finalize "${BATS_TEST_TMPDIR}/remote"

        [ "$status" -eq 2 ]
        if [ "$failure" = interrupted ]; then
            [[ "$output" = *"copy interrupted"* ]]
        else
            [[ "$output" = *"Unexpected EOF"* ]]
        fi
        [[ "$output" = *"previous backups were left unchanged"* ]]
        [ "$(cat "${BATS_TEST_TMPDIR}/host/db.sql")" = previous ]
        [ "$(ls -A "${BATS_TEST_TMPDIR}/host")" = db.sql ]
    done
}

@test "fetch is skipped in test mode" {
    export TRANSPORT_LOG="${BATS_TEST_TMPDIR}/transport.log"
    for transport in docker podman; do
        write_tar_runtime "$transport"
        cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = $transport
container = database
hostbackupdir = ${BATS_TEST_TMPDIR}/host
EOF

        transport_init
        test=1 transport_finalize /nonexistent

        [ ! -e "${BATS_TEST_TMPDIR}/host" ]
        [ ! -e "$TRANSPORT_LOG" ]
    done
}

@test "shellquote protects shell metacharacters" {
    value="it's \$(echo bad); \`x\` \"q\""
    [ "$(sh -c "printf '%s' $(shellquote "$value")")" = "$value" ]
}

@test "POSIX dump script handles quoted paths and replaces output on success" {
    target="${BATS_TEST_TMPDIR}/it's a backup.sql"
    script=$(transport_dump_command "printf '%s' complete" "$target" no)
    run sh -c "$script"
    [ "$status" -eq 0 ]
    [ "$(cat "$target")" = complete ]
}

@test "POSIX compressed dump detects producer failure and preserves output" {
    target="${BATS_TEST_TMPDIR}/db.sql.gz"
    echo previous > "$target"
    export GZIP=gzip GZIP_OPTS=""
    script=$(transport_dump_command "( printf partial; exit 1 )" "$target" yes)
    run sh -c "$script"
    [ "$status" -ne 0 ]
    [ "$(cat "$target")" = previous ]
    [ -z "$(find "$BATS_TEST_TMPDIR" -name '*.partial*' -print)" ]
}

@test "POSIX compressed dump detects compressor failure and preserves output" {
    target="${BATS_TEST_TMPDIR}/db.sql.gz"
    echo previous > "$target"
    export GZIP=false GZIP_OPTS=""
    script=$(transport_dump_command "printf complete" "$target" yes)
    run sh -c "$script"
    [ "$status" -ne 0 ]
    [ "$(cat "$target")" = previous ]
    [ -z "$(find "$BATS_TEST_TMPDIR" -name '*.partial*' -print)" ]
}

@test "POSIX dump propagates an early failure in a multi-part producer" {
    target="${BATS_TEST_TMPDIR}/db.sql"
    echo previous > "$target"
    script=$(transport_dump_command "( false && printf structure )" "$target" no)
    run sh -c "$script"
    [ "$status" -ne 0 ]
    [ "$(cat "$target")" = previous ]
}

@test "unsupported transports fail during initialization" {
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = teleport
EOF

    run transport_init

    [ "$status" -eq 2 ]
    [[ "$output" = *"Unsupported transport 'teleport'"* ]]
}

@test "dump uses a private unique temporary file and ignores an old partial symlink" {
    target="${BATS_TEST_TMPDIR}/db.sql"
    echo untouched > "${BATS_TEST_TMPDIR}/unrelated"
    ln -s "${BATS_TEST_TMPDIR}/unrelated" "${BATS_TEST_TMPDIR}/.db.sql.partial"
    script=$(transport_dump_command "printf complete" "$target" no)
    run sh -c "$script"
    [ "$status" -eq 0 ]
    [ "$(cat "$target")" = complete ]
    [ "$(stat -c %a "$target")" = 600 ]
    [ "$(cat "${BATS_TEST_TMPDIR}/unrelated")" = untouched ]
    [ -L "${BATS_TEST_TMPDIR}/.db.sql.partial" ]
    [ -z "$(find "$BATS_TEST_TMPDIR" -name '*.partial.*' -print)" ]
}

@test "dump handles a relative filename and a quoted compressor executable" {
    mkdir "${BATS_TEST_TMPDIR}/bin dir"
    ln -s "$(command -v gzip)" "${BATS_TEST_TMPDIR}/bin dir/gzip's"
    GZIP="${BATS_TEST_TMPDIR}/bin dir/gzip's"
    GZIP_OPTS=-n
    script=$(transport_dump_command "printf complete" db.sql.gz yes)
    cd "$BATS_TEST_TMPDIR" || return
    run sh -c "$script"
    [ "$status" -eq 0 ]
    [ "$(gzip -dc db.sql.gz)" = complete ]
}

@test "failed dump installation is reported and removes the unique partial file" {
    mkdir "${BATS_TEST_TMPDIR}/db.sql"
    script=$(transport_dump_command "printf complete" "${BATS_TEST_TMPDIR}/db.sql" no)
    run sh -c "$script"
    [ "$status" -ne 0 ]
    [ -d "${BATS_TEST_TMPDIR}/db.sql" ]
    [ -z "$(find "$BATS_TEST_TMPDIR" -name '*.partial*' -print)" ]
}

@test "fetch rejects host parent symlinks and directory collisions before replacing backups" {
    export TRANSPORT_LOG="${BATS_TEST_TMPDIR}/transport.log"
    write_tar_runtime docker
    mkdir -p "${BATS_TEST_TMPDIR}/remote/sub" "${BATS_TEST_TMPDIR}/host" "${BATS_TEST_TMPDIR}/outside"
    echo new > "${BATS_TEST_TMPDIR}/remote/a.sql"
    echo new > "${BATS_TEST_TMPDIR}/remote/sub/db.sql"
    echo previous > "${BATS_TEST_TMPDIR}/host/a.sql"
    cat > "${BATS_TEST_TMPDIR}/transport.conf" <<EOF
[transport]
transport = docker
container = database
hostbackupdir = ${BATS_TEST_TMPDIR}/host
EOF
    transport_init
    ln -s "${BATS_TEST_TMPDIR}/outside" "${BATS_TEST_TMPDIR}/host/sub"
    run transport_finalize "${BATS_TEST_TMPDIR}/remote"
    [ "$status" -eq 2 ]
    [ "$(cat "${BATS_TEST_TMPDIR}/host/a.sql")" = previous ]
    [ ! -e "${BATS_TEST_TMPDIR}/outside/db.sql" ]
    rm "${BATS_TEST_TMPDIR}/host/sub"
    mkdir -p "${BATS_TEST_TMPDIR}/host/sub/db.sql"
    run transport_finalize "${BATS_TEST_TMPDIR}/remote"
    [ "$status" -eq 2 ]
    [ "$(cat "${BATS_TEST_TMPDIR}/host/a.sql")" = previous ]
    [ -z "$(find "${BATS_TEST_TMPDIR}/host" -name '.backupninja-fetch.*' -print)" ]
}
