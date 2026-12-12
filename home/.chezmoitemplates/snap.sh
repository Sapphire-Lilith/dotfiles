# The snap store answers with transient errors (an HTTP 408 while fetching an assertion has stopped
# a whole install), so each install is bounded and retried. Installing a snap that is already there
# succeeds, so retrying after a partial success is harmless. A client that timed out leaves its
# change running in snapd, so the last install change is waited for before the next attempt;
# `install?` makes that wait a no-op when there is none, as after a 408. If even the wait times
# out, the remaining attempts may fail fast on the change still in progress: the install then
# stops, as it did without retries. The bound is about five times a normal snap install.
readonly SNAP_ATTEMPTS=3
readonly SNAP_TIMEOUT_SECONDS=300

snap_install() {
    local attempt
    for attempt in $(seq "$SNAP_ATTEMPTS"); do
        if sudo timeout "$SNAP_TIMEOUT_SECONDS" snap install "$@"; then
            return 0
        fi
        echo "snap install $* failed (attempt $attempt of $SNAP_ATTEMPTS)" >&2
        if [ "$attempt" -lt "$SNAP_ATTEMPTS" ]; then
            sudo timeout "$SNAP_TIMEOUT_SECONDS" snap watch --last='install?' >/dev/null 2>&1 ||
                echo "snap watch --last='install?' did not finish cleanly; retrying anyway" >&2
        fi
    done
    return 1
}
