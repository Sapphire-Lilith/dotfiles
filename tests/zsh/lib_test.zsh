# Tests for the bounded-wait helpers in lib.zsh. Run: zsh -f tests/zsh/lib_test.zsh

source ${0:A:h}/lib.zsh
R=$$

# outcome <command>...: runs a helper, then reports its status and the failures it recorded, and
# takes those failures back out of the count so they do not fail this file.
outcome() {
	local before=$T_FAILED st
	"$@" 2>$T_ROOT/helper.err
	st=$?
	REPLY="status=$st recorded=$(( T_FAILED - before ))"
	T_FAILED=$before
}

script() {
	print -r -- "#!/bin/sh" >$1
	print -r -- $2 >>$1
	chmod 755 $1
}

mkdir -p $T_ROOT/bin
script $T_ROOT/bin/sleeper-bounded-$R "touch $T_ROOT/sleeper-started; while :; do sleep 1; done"
script $T_ROOT/bin/parent-bounded-$R "$T_ROOT/bin/sleeper-bounded-$R; echo done"

# --- L1: t_bounded passes through a command's own status ------------------------------------------
t_case L1
outcome t_bounded 5 "a quick command" true
assert_eq "$REPLY" "status=0 recorded=0" "true"
outcome t_bounded 5 "a quick failing command" false
assert_eq "$REPLY" "status=1 recorded=0" "false"

# --- L2: t_bounded stops a command that outlives the limit, descendants included --------------------
t_case L2
zmodload zsh/datetime
start=$EPOCHREALTIME
outcome t_bounded 2 "the hanging parent" $T_ROOT/bin/parent-bounded-$R
elapsed=$(( EPOCHREALTIME - start ))
assert_eq "$REPLY" "status=124 recorded=1" "timed out and recorded once"
assert_contains "$(<$T_ROOT/helper.err)" "the hanging parent did not finish within 2 s" "failure names what hung"
assert_lt $elapsed 5 "returned soon after the limit"
assert_true "precondition: the grandchild had started" test -e $T_ROOT/sleeper-started
sleep 0.5
assert_eq "$(pgrep -f bounded-$R >/dev/null; print $?)" 1 "nothing survives (pgrep status 1 = none found)"

# --- L3: t_await returns a finished child's status --------------------------------------------------
t_case L3
( exit 7 ) &
child=$!
outcome t_await 5 "a child exiting 7" $child
assert_eq "$REPLY" "status=7 recorded=0" "status of the child"

# --- L3b: also when the shell reaped the child before t_await looked ---------------------------------
t_case L3b
( exit 5 ) &
child=$!
sleep 0.5
outcome t_await 5 "a child already reaped" $child
assert_eq "$REPLY" "status=5 recorded=0" "status of the reaped child"

# --- L4: t_await stops a child that outlives the limit ------------------------------------------------
t_case L4
rm -f $T_ROOT/sleeper-started
$T_ROOT/bin/parent-bounded-$R &
child=$!
start=$EPOCHREALTIME
outcome t_await 2 "a hanging child" $child
elapsed=$(( EPOCHREALTIME - start ))
assert_eq "$REPLY" "status=124 recorded=1" "timed out and recorded once"
assert_lt $elapsed 5 "returned soon after the limit"
assert_true "precondition: the grandchild had started" test -e $T_ROOT/sleeper-started
sleep 0.5
assert_eq "$(pgrep -f bounded-$R >/dev/null; print $?)" 1 "nothing survives (pgrep status 1 = none found)"

# --- L5: the H3 shape: a function whose pipeline feeds a consumer that never ends ---------------------
# history.zsh's H3 runs `input | ... script ... zsh -i` in a function; if the shell never reads its
# "exit", script waits forever after its input ends.
t_case L5
rm -f $T_ROOT/sleeper-started
feeder() { print -r -- "one line"; sleep 1 }
pipeline() { feeder | $T_ROOT/bin/parent-bounded-$R }
start=$EPOCHREALTIME
outcome t_bounded 3 "the pipeline" pipeline
elapsed=$(( EPOCHREALTIME - start ))
assert_eq "$REPLY" "status=124 recorded=1" "timed out and recorded once"
assert_lt $elapsed 6 "returned soon after the limit"
assert_true "precondition: the consumer's child had started" test -e $T_ROOT/sleeper-started
sleep 0.5
assert_eq "$(pgrep -f bounded-$R >/dev/null; print $?)" 1 "nothing survives (pgrep status 1 = none found)"

pkill -f bounded-$R 2>/dev/null
t_finish
