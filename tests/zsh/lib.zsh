# Assertion helpers for the zsh tests. Each test file is run with `zsh -f <file>` and exits
# non-zero when any assertion failed, so CI needs no test runner.

typeset -gi T_FAILED=0 T_PASSED=0
typeset -g T_CASE=
# Background jobs are started here and by the tests; renicing them prints an error where raising
# the nice value is denied.
unsetopt bg_nice

# Announces each case, so a run that hangs shows in its log which case it was in.
t_case() {
	T_CASE=$1
	print -r -- "-- $1"
}

t_fail() {
	T_FAILED+=1
	print -u2 -r -- "FAIL $T_CASE: $*"
}

t_pass() {
	T_PASSED+=1
}

# assert_eq <actual> <expected> <what>
assert_eq() {
	if [[ $1 == "$2" ]]; then
		t_pass
	else
		t_fail "$3: expected ${(q+)2}, got ${(q+)1}"
	fi
}

# [[ and (( are reserved words and cannot be passed as a command, so conditions get their own helpers.

# assert_ne <actual> <unexpected> <what>
assert_ne() {
	if [[ $1 != "$2" ]]; then
		t_pass
	else
		t_fail "$3: did not expect ${(q+)2}"
	fi
}

# assert_prefix <actual> <literal prefix> <what>
assert_prefix() {
	if [[ $1 == "$2"* ]]; then
		t_pass
	else
		t_fail "$3: ${(q+)1} does not start with ${(q+)2}"
	fi
}

# assert_contains <actual> <literal> <what>
assert_contains() {
	if [[ $1 == *"$2"* ]]; then
		t_pass
	else
		t_fail "$3: ${(q+)1} does not contain ${(q+)2}"
	fi
}

# assert_lacks <actual> <literal> <what>
assert_lacks() {
	if [[ $1 != *"$2"* ]]; then
		t_pass
	else
		t_fail "$3: ${(q+)1} contains ${(q+)2}"
	fi
}

# assert_lt <number> <limit> <what>
assert_lt() {
	if (( $1 < $2 )); then
		t_pass
	else
		t_fail "$3: $1 is not below $2"
	fi
}

# assert_absent <path> <what>
assert_absent() {
	if [[ ! -e $1 && ! -L $1 ]]; then
		t_pass
	else
		t_fail "$2: $1 exists"
	fi
}

# assert_true <what> <command>...
assert_true() {
	local what=$1
	shift
	if "$@"; then
		t_pass
	else
		t_fail "$what"
	fi
}

# Stops a process and every descendant; each generation is stopped before the next is listed, so
# none can fork away. Kept separate from generate.zsh's copy so the tests do not lean on the code
# under test.
t_kill_tree() {
	local -a tree=($1) found fields
	local line listing
	kill -STOP $1 2>/dev/null
	while true; do
		found=()
		if ! listing=$(ps -A -o pid= -o ppid= 2>/dev/null); then
			t_fail "cannot list processes; only process $1 was killed, its children may survive"
			break
		fi
		for line in ${(f)listing}; do
			fields=(${=line})
			if (( ${tree[(Ie)$fields[2]]} && ! ${tree[(Ie)$fields[1]]} )); then
				found+=$fields[1]
			fi
		done
		(( $#found )) || break
		kill -STOP $found 2>/dev/null
		tree+=($found)
	done
	kill -KILL $tree 2>/dev/null
}

# t_await <seconds> <what> <pid>
# Waits for a child of this shell and returns its status. One that outlives the limit is recorded
# as a failure naming <what>, killed with its descendants, and 124 is returned, so a hang shows up
# as a failed case instead of a run that never ends. The limit may be fractional. The pid must not
# have been waited for already: `wait` then no longer knows it and reports 127.
t_await() {
	local limit=$1 what=$2 pid=$3 i
	for (( i = 0; i < limit * 10; i++ )); do
		if ! kill -0 $pid 2>/dev/null; then
			wait $pid
			return
		fi
		sleep 0.1
	done
	t_fail "$what did not finish within $limit s"
	t_kill_tree $pid
	wait $pid 2>/dev/null
	return 124
}

# t_bounded <seconds> <what> <command>...
# Runs the command under t_await's limit. It runs in a subshell, so a function given here may write
# files but its assertions and variables do not reach this shell; assert afterwards.
t_bounded() {
	local limit=$1 what=$2
	shift 2
	"$@" &
	t_await $limit $what $!
}

t_finish() {
	print -r -- "${ZSH_ARGZERO:t}: passed=$T_PASSED failed=$T_FAILED"
	(( T_FAILED == 0 ))
}

# File metadata through the external stat, so the tests do not share the code under test's zstat.
if [[ $OSTYPE == darwin* ]]; then
	file_ctime() { command stat -f %c -- "$1" }
	file_mtime() { command stat -f %m -- "$1" }
	file_inode() { command stat -f %i -- "$1" }
	file_mode() { command stat -f %Lp -- "$1" }
else
	file_ctime() { command stat -c %Z -- "$1" }
	file_mtime() { command stat -c %Y -- "$1" }
	file_inode() { command stat -c %i -- "$1" }
	file_mode() { command stat -c %a -- "$1" }
fi

# Fresh scratch directory per test file, removed on exit.
T_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/zsh-tests.XXXXXX") || exit 2
trap 'chmod -R u+w "$T_ROOT" 2>/dev/null; rm -rf "$T_ROOT"' EXIT
