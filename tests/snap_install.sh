#!/bin/bash
# Tests for snap_install in home/.chezmoitemplates/snap.sh, with fake sudo, timeout and snap on PATH.
# Bash only, so it runs on every runner. Run: bash tests/snap_install.sh
set -uo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
root=$(mktemp -d "${TMPDIR:-/tmp}/snap-tests.XXXXXX") || exit 2
trap 'rm -rf "$root"' EXIT

failed=0
passed=0
fail() {
    echo "FAIL $case: $1" >&2
    failed=$((failed + 1))
}
check_eq() {
    if [ "$1" = "$2" ]; then passed=$((passed + 1)); else fail "$3: expected [$2], got [$1]"; fi
}
check_contains() {
    case "$1" in *"$2"*) passed=$((passed + 1)) ;; *) fail "$3: [$1] lacks [$2]" ;; esac
}

# new_case <name> <install failures before success, or "always"> <watch exit status>
# Every fake logs its own call, so the log shows which commands ran, through what, and in order.
new_case() {
    case=$1
    dir=$root/$1
    mkdir -p "$dir/bin"
    : >"$dir/calls"
    echo 0 >"$dir/attempts"
    printf '%s\n' "$2" >"$dir/failures"
    printf '%s\n' "$3" >"$dir/watch-status"
    cat >"$dir/bin/sudo" <<'EOF'
#!/bin/sh
echo "sudo $*" >>"$CALLS"
exec "$@"
EOF
    cat >"$dir/bin/timeout" <<'EOF'
#!/bin/sh
echo "timeout $*" >>"$CALLS"
shift
exec "$@"
EOF
    cat >"$dir/bin/snap" <<'EOF'
#!/bin/sh
echo "snap $*" >>"$CALLS"
if [ "$1" = watch ]; then
    # snap(8): without the ? suffix, --last fails when no change of that type exists.
    status=$(cat "$WATCH_STATUS")
    [ "$status" = 0 ] || echo 'error: no changes of type "install" found' >&2
    exit "$status"
fi
[ "$1" = install ] || exit 0
n=$(($(cat "$ATTEMPTS") + 1))
echo "$n" >"$ATTEMPTS"
failures=$(cat "$FAILURES")
if [ "$failures" = always ] || [ "$n" -le "$failures" ]; then
    echo 'error: cannot perform the following tasks: (got unexpected HTTP status code 408)' >&2
    exit 1
fi
echo "$2 installed"
EOF
    chmod 755 "$dir/bin/sudo" "$dir/bin/timeout" "$dir/bin/snap"
}

# run_install <snap>: snap_install under set -euo pipefail, as in the install scripts, with the
# fakes first on PATH.
run_install() {
    CALLS=$dir/calls ATTEMPTS=$dir/attempts FAILURES=$dir/failures WATCH_STATUS=$dir/watch-status \
        PATH="$dir/bin:$PATH" \
        bash -c 'set -euo pipefail; source "$1"; shift; snap_install "$@"' _ \
        "$repo/home/.chezmoitemplates/snap.sh" "$@" >"$dir/out" 2>"$dir/err"
    status=$?
}

# The calls one attempt makes: sudo, then timeout, then snap, each logging the full command.
install_calls() {
    printf 'sudo timeout 300 snap install %s\ntimeout 300 snap install %s\nsnap install %s\n' "$1" "$1" "$1"
}
watch_calls() {
    printf "sudo timeout 300 snap watch --last=install?\ntimeout 300 snap watch --last=install?\nsnap watch --last=install?\n"
}

new_case first-try 0 0
run_install discord
check_eq "$status" 0 "status"
check_eq "$(cat "$dir/calls")" "$(install_calls discord)" "calls"

new_case transient-failure 1 0
run_install slack
check_eq "$status" 0 "status after one failure"
check_eq "$(cat "$dir/calls")" "$(install_calls slack; watch_calls; install_calls slack)" "calls"
check_contains "$(cat "$dir/err")" "snap install slack failed (attempt 1 of 3)" "the failed attempt is reported"

# A 408 usually fails before snapd records a change; the wait must not stop the retry then.
new_case transient-failure-watch-fails 1 1
run_install slack
check_eq "$status" 0 "status after one failure and a failing wait"
check_eq "$(cat "$dir/calls")" "$(install_calls slack; watch_calls; install_calls slack)" "calls"

new_case always-fails always 0
run_install vlc
check_eq "$status" 1 "status"
check_eq "$(cat "$dir/calls")" \
    "$(install_calls vlc; watch_calls; install_calls vlc; watch_calls; install_calls vlc)" "calls"
check_contains "$(cat "$dir/err")" "snap install vlc failed (attempt 3 of 3)" "the last attempt is reported"

echo "snap_install.sh: passed=$passed failed=$failed"
[ "$failed" = 0 ]
