# Function-level tests for completion_refresh and completion_copy_from_install in
# home/dot_config/sheldon/completions/executable_generate.zsh. Run: zsh -f tests/zsh/completion_refresh.zsh

source ${0:A:h}/lib.zsh
REPO=${0:A:h:h:h}
setopt extended_glob

R=$$
BASE_PATH=/usr/bin:/bin:/usr/sbin:/sbin
export ZDOTDIR=$T_ROOT/zdot MISE_DATA_DIR=$T_ROOT/mise
mkdir -p $ZDOTDIR $MISE_DATA_DIR/shims

source $REPO/home/dot_config/sheldon/completions/executable_generate.zsh

BODY=$'#compdef foo\n_foo() {\n\t_arguments \'--flag[a flag]\'\n}\n'

# new_case <name>: a fresh completion dir D, a fake `foo` whose every call is logged, and PATH
# reset to it. The fake prints BODY, so the expected published file is BODY with a key on line 2.
# It also warns on stderr, which a successful refresh must not let through.
new_case() {
	t_case $1
	T=$T_ROOT/$1
	D=$T/comp
	mkdir -p $D $T/bin
	export T_LOG=$T/log T_BODY=$T/body
	print -rn -- $BODY >$T_BODY
	: >$T_LOG
	cat >$T/bin/foo <<-'EOF'
	#!/bin/sh
	printf '%s\n' "$*" >>"$T_LOG"
	echo "foo: a warning on success" >&2
	cat "$T_BODY"
	EOF
	chmod 755 $T/bin/foo
	path=($T/bin ${(s.:.)BASE_PATH})
	rehash
}

# script <path> <body>: an executable sh script.
script() {
	print -r -- "#!/bin/sh" >$1
	print -r -- $2 >>$1
	chmod 755 $1
}

# refresh <args>...: runs completion_refresh, leaving status in ST and output in $T/out, $T/err.
refresh() {
	completion_refresh "$@" >$T/out 2>$T/err
	ST=$?
}

# bounded_refresh <args>...: refresh under this test's own limit, for cases that feed a hanging
# command; if the code's timeout regresses, the case fails instead of hanging the run. ST is 124
# when the test's limit was hit.
refresh_to_files() {
	completion_refresh "$@" >$T/out 2>$T/err
	print -r -- $? >$T/status
}
bounded_refresh() {
	rm -f $T/status
	t_bounded 30 "completion_refresh $*" refresh_to_files "$@"
	ST=$(<$T/status 2>/dev/null) || ST=124
}

key_words() {
	local line
	line=$(sed -n 2p $1)
	reply=(${(Q)${(z)line}})
}

no_tmp_files() {
	[[ -z $(print -l $D/.tmp.*(DN)) ]]
}

log_lines() {
	wc -l <$T_LOG | tr -d ' '
}

# --- C1: first publish -----------------------------------------------------------------------
new_case C1
refresh $D foo foo completion zsh
assert_eq $ST 0 "status"
assert_eq "$(<$T/out)" "" "stdout"
assert_eq "$(<$T/err)" "" "stderr"
assert_eq "$(sed -n 1p $D/_foo 2>/dev/null)" "#compdef foo" "line 1"
assert_prefix "$(sed -n 2p $D/_foo 2>/dev/null)" "#completion-key v1 " "line 2 starts with the literal key tag"
key_words $D/_foo
assert_eq "${reply[2]}" v1 "key version"
assert_eq "${reply[3]}" "$(file_ctime ${commands[foo]:A})" "key ctime"
assert_eq "${reply[4]}" "${commands[foo]:A}" "key path"
assert_eq "${reply[5,-1]}" "foo completion zsh" "key generator words"
assert_eq "$(sed 2d $D/_foo 2>/dev/null; print x)" "$(print -rn -- $BODY; print x)" "body after removing the key"

# --- C2: nothing changed, nothing runs or is written --------------------------------------------
new_case C2
refresh $D foo foo completion zsh
ino=$(file_inode $D/_foo 2>/dev/null) mt=$(file_mtime $D/_foo 2>/dev/null)
sleep 1.1
refresh $D foo foo completion zsh
assert_eq $ST 0 "status"
assert_eq "$(log_lines)" 1 "generator runs"
assert_eq "$(file_inode $D/_foo 2>/dev/null)" "$ino" "inode"
assert_eq "$(file_mtime $D/_foo 2>/dev/null)" "$mt" "mtime"

# --- C2b: the up-to-date path starts no process at all ---------------------------------------------
# Logging stand-ins for the external commands a fast path might reach for sit first on PATH.
new_case C2b
refresh $D foo foo completion zsh
mkdir -p $T/spy
export SPY_LOG=$T/spy.log
: >$SPY_LOG
for tool in sed head tail cat stat ps mv rm chmod cp wc tr awk; do
	script $T/spy/$tool "printf '%s\n' $tool >>\"\$SPY_LOG\"; PATH=$BASE_PATH exec $tool \"\$@\""
done
path=($T/spy $path)
rehash
completion_refresh $D foo foo completion zsh >/dev/null 2>&1
spied=$(<$SPY_LOG)
path=(${path:#$T/spy})
rehash
assert_eq "$spied" "" "external commands run when nothing changed"
assert_eq "$(log_lines)" 1 "generator runs"

# --- C3: binary replaced in place (ctime changes) -----------------------------------------------
new_case C3
refresh $D foo foo completion zsh
ino=$(file_inode $D/_foo 2>/dev/null)
sleep 1.1
touch ${commands[foo]:A}
refresh $D foo foo completion zsh
assert_eq $ST 0 "status"
assert_eq "$(log_lines)" 2 "generator runs"
assert_ne "$(file_inode $D/_foo 2>/dev/null)" "$ino" "new inode"
key_words $D/_foo
assert_eq "${reply[3]}" "$(file_ctime ${commands[foo]:A})" "key ctime"

# --- C3b: only the ctime changes (installers that keep the archive's mtime) -----------------------
new_case C3b
refresh $D foo foo completion zsh
mt=$(file_mtime ${commands[foo]:A})
sleep 1.1
chmod 750 ${commands[foo]:A}
assert_eq "$(file_mtime ${commands[foo]:A})" "$mt" "precondition: mtime unchanged"
refresh $D foo foo completion zsh
assert_eq $ST 0 "status"
assert_eq "$(log_lines)" 2 "generator runs"
key_words $D/_foo
assert_eq "${reply[3]}" "$(file_ctime ${commands[foo]:A})" "key ctime"

# --- C4: a different foo earlier on PATH -----------------------------------------------------------
new_case C4
refresh $D foo foo completion zsh
mkdir -p $T/bin2
cp $T/bin/foo $T/bin2/foo
path=($T/bin2 $path)
rehash
refresh $D foo foo completion zsh
assert_eq $ST 0 "status"
key_words $D/_foo
assert_eq "${reply[4]}" "${T:A}/bin2/foo" "key path"

# --- C5: same tool, different generator words ------------------------------------------------------
new_case C5
refresh $D foo foo completion zsh
refresh $D foo foo completion zsh --plain
assert_eq $ST 0 "status"
assert_eq "$(log_lines)" 2 "generator runs"
key_words $D/_foo
assert_eq "${reply[5,-1]}" "foo completion zsh --plain" "key generator words"

# --- C6: keyless, empty and altered files are republished --------------------------------------------
new_case C6
print -rn -- $BODY >$D/_foo
refresh $D foo foo completion zsh
assert_eq "$(log_lines)" 1 "keyless file regenerated"
: >$D/_foo
refresh $D foo foo completion zsh
assert_eq "$(log_lines)" 2 "empty file regenerated"
sed '2s/v1/v0/' $D/_foo >$T/altered && cat $T/altered >$D/_foo
refresh $D foo foo completion zsh
assert_eq "$(log_lines)" 3 "altered key regenerated"
assert_prefix "$(sed -n 2p $D/_foo 2>/dev/null)" "#completion-key v1 " "key is current again"

# failing_generator_case <case> <script body>: the generator fails; the published file stays.
failing_generator_case() {
	new_case $1
	refresh $D foo foo completion zsh
	cp $D/_foo $T/before 2>/dev/null
	ino=$(file_inode $D/_foo 2>/dev/null)
	script $T/bin/badgen $2
	rehash
	refresh $D foo badgen
	assert_eq $ST 1 "status"
	assert_contains "$(<$T/err)" "generate.zsh: foo: " "message names the tool"
	assert_true "file bytes unchanged" cmp -s $T/before $D/_foo
	assert_eq "$(file_inode $D/_foo 2>/dev/null)" "$ino" "inode"
	assert_true "no temp files" no_tmp_files
	refresh $D foo foo completion zsh --again
	assert_eq $ST 0 "a working generator publishes afterwards"
}

# --- C7: generator exits non-zero ------------------------------------------------------------------
failing_generator_case C7 "echo boom-$R >&2; exit 3"
new_case C7b
script $T/bin/badgen "echo boom-$R >&2; exit 3"
rehash
refresh $D foo badgen
assert_contains "$(<$T/err)" "boom-$R" "message carries the generator's stderr"

# --- C8: empty output ----------------------------------------------------------------------------------
failing_generator_case C8 "exit 0"

# --- C9: first line is not #compdef --------------------------------------------------------------------
failing_generator_case C9 "echo 'not a completion'"

# --- C10: generator hangs; it and its children are killed ---------------------------------------------
new_case C10
refresh $D foo foo completion zsh
cp $D/_foo $T/before
# A script carries the marker in its own command line; a renamed link to sleep does not work where
# sleep is a multi-call binary that checks the name it was run as (Ubuntu 26.04's coreutils).
script $T/bin/sleeper-marker-$R "touch $T/grandchild-started; while :; do sleep 1; done"
script $T/bin/wrap-marker-$R "$T/bin/sleeper-marker-$R; echo done"
rehash
zmodload zsh/datetime
start=$EPOCHREALTIME
bounded_refresh $D foo wrap-marker-$R
elapsed=$(( EPOCHREALTIME - start ))
assert_eq $ST 1 "status"
assert_lt $elapsed 12 "returned within 12 s"
assert_contains "$(<$T/err)" "timed out" "message mentions the timeout"
assert_true "the grandchild had started" test -e $T/grandchild-started
sleep 0.5
assert_eq "$(pgrep -f marker-$R >/dev/null; print $?)" 1 "no generator process survives (pgrep status 1 = none found)"
assert_true "no temp files" no_tmp_files
assert_true "file unchanged" cmp -s $T/before $D/_foo
pkill -f marker-$R 2>/dev/null

# --- C11: SIGINT during generation ---------------------------------------------------------------------
new_case C11
refresh $D foo foo completion zsh
cp $D/_foo $T/before
script $T/bin/sleep-int-$R "touch $T/started; while :; do sleep 1; done"
script $T/bin/slowgen "$T/bin/sleep-int-$R"
zsh -f -i -c "
	export ZDOTDIR=$ZDOTDIR MISE_DATA_DIR=$MISE_DATA_DIR T_LOG=$T_LOG T_BODY=$T_BODY
	PATH=$T/bin:$BASE_PATH
	source $REPO/home/dot_config/sheldon/completions/executable_generate.zsh
	completion_refresh $D foo slowgen
" </dev/null >/dev/null 2>&1 &
child=$!
for i in {1..50}; do [[ -e $T/started ]] && break; sleep 0.1; done
assert_true "the generator was running when SIGINT arrived" test -e $T/started
assert_eq "$(pgrep -f sleep-int-$R >/dev/null; print $?)" 0 "precondition: the grandchild is visible to pgrep"
kill -INT $child 2>/dev/null
sleep 2
assert_eq "$(pgrep -f sleep-int-$R >/dev/null; print $?)" 1 "no generator process survives SIGINT (pgrep status 1 = none found)"
assert_true "no temp files" no_tmp_files
assert_true "file unchanged" cmp -s $T/before $D/_foo
# Even a shell that survived the interrupt finishes once the generator's timeout fires, so it must
# be gone well within 20 s; an interactive shell may ignore SIGTERM, so it is not killed by hand.
t_await 20 "the interrupted shell" $child
pkill -f sleep-int-$R 2>/dev/null

# --- C12: concurrent shells never publish a torn file -------------------------------------------------
new_case C12
head -c 524288 /dev/zero | tr '\0' 'x' | fold -w 63 >$T/chunk
script $T/bin/biggen "echo '#compdef foo'; for i in 1 2 3 4; do cat $T/chunk; sleep 0.05; done"
{ print -r -- '#compdef foo'; for i in 1 2 3 4; cat $T/chunk } >$T/expected
for round in {1..5}; do
	rm -f $D/_foo
	pids=()
	for p in {1..8}; do
		zsh -f -c "
			export ZDOTDIR=$ZDOTDIR MISE_DATA_DIR=$MISE_DATA_DIR
			PATH=$T/bin:$BASE_PATH
			source $REPO/home/dot_config/sheldon/completions/executable_generate.zsh
			completion_refresh $D foo biggen
		" >/dev/null 2>$T/err.$p &
		pids+=$!
	done
	# One deadline for the whole round, so eight stuck workers cost 60 s, not 8 x 60 s.
	statuses=()
	round_deadline=$(( EPOCHREALTIME + 60 ))
	for p in $pids; do
		t_await $(( round_deadline > EPOCHREALTIME + 0.1 ? round_deadline - EPOCHREALTIME : 0.1 )) \
			"round $round worker $p" $p
		statuses+=$?
	done
	assert_eq "${(j: :)statuses}" "0 0 0 0 0 0 0 0" "round $round statuses (worker 1 stderr: $(<$T/err.1))"
	assert_true "round $round content intact" cmp -s <(sed 2d $D/_foo 2>/dev/null) $T/expected
	assert_true "round $round no temp files" no_tmp_files
	# A round that timed out would only repeat the wait in the next one.
	(( ${statuses[(I)124]} )) && break
done

# --- C13: alias and function only, no command ----------------------------------------------------------
new_case C13
alias nocmd-$R=true
function nocmd-$R() { true }
refresh $D nocmd-$R nocmd-$R completion zsh
assert_eq $ST 0 "status"
assert_eq "$(<$T/out)$(<$T/err)" "" "output"
assert_absent $D/_nocmd-$R "no file created"
print -r -- keep >$D/_nocmd-$R
refresh $D nocmd-$R nocmd-$R completion zsh
assert_eq "$(<$D/_nocmd-$R)" keep "existing file untouched"
unalias nocmd-$R
unfunction nocmd-$R

# --- C14: mise shims are refused; mise itself is not a shim ----------------------------------------------
new_case C14
script $MISE_DATA_DIR/shims/foo 'echo "#compdef foo"'
path=($MISE_DATA_DIR/shims $path)
rehash
refresh $D foo foo completion zsh
assert_eq $ST 1 "shim in the shims dir: status"
assert_contains "$(<$T/err)" "resolves to a mise shim" "shim in the shims dir: message"
assert_absent $D/_foo "shim in the shims dir: nothing published"
rm $MISE_DATA_DIR/shims/foo
script $T/bin/mise 'printf "#compdef mise\n_mise() { }\n"'
mkdir -p $T/bin3
ln -s $T/bin/mise $T/bin3/foo
path=($T/bin3 $T/bin ${(s.:.)BASE_PATH})
rehash
refresh $D foo foo completion zsh
assert_eq $ST 1 "symlink to mise: status"
assert_contains "$(<$T/err)" "resolves to a mise shim" "symlink to mise: message"
assert_absent $D/_foo "symlink to mise: nothing published"
refresh $D mise mise completion zsh
assert_eq $ST 0 "mise itself publishes"
assert_eq "$(sed -n 1p $D/_mise 2>/dev/null)" "#compdef mise" "mise line 1"

# --- C15: the target is a directory ----------------------------------------------------------------------
new_case C15
mkdir -p $D/_foo/inner
refresh $D foo foo completion zsh
assert_eq $ST 1 "status"
assert_contains "$(<$T/err)" "generate.zsh: foo: " "message"
assert_true "directory unchanged" test -d $D/_foo/inner

# --- C16: the completion dir is not writable -------------------------------------------------------------
new_case C16
chmod 555 $D
refresh $D foo foo completion zsh
assert_eq $ST 1 "status"
assert_contains "$(<$T/err)" "generate.zsh: foo: " "message"
assert_eq "$(print -l $D/*(DN))" "" "nothing created"
chmod 755 $D

# --- C17: mode 0644 whatever the umask --------------------------------------------------------------------
for mask in 002 077; do
	new_case C17-$mask
	( umask $mask; completion_refresh $D foo foo completion zsh >/dev/null 2>&1 )
	assert_eq "$(file_mode $D/_foo 2>/dev/null)" 644 "mode under umask $mask"
done

# --- C18: a publish removes the dump; a no-op leaves it ---------------------------------------------------
new_case C18
print dump >$ZDOTDIR/.zcompdump
print zwc >$ZDOTDIR/.zcompdump.zwc
refresh $D foo foo completion zsh
assert_absent $ZDOTDIR/.zcompdump "dump removed"
assert_absent $ZDOTDIR/.zcompdump.zwc "compiled dump removed"
print dump >$ZDOTDIR/.zcompdump
print zwc >$ZDOTDIR/.zcompdump.zwc
d1=$(file_inode $ZDOTDIR/.zcompdump) d2=$(file_inode $ZDOTDIR/.zcompdump.zwc)
refresh $D foo foo completion zsh
assert_eq "$(file_inode $ZDOTDIR/.zcompdump 2>/dev/null) $(file_inode $ZDOTDIR/.zcompdump.zwc 2>/dev/null)" "$d1 $d2" "no-op keeps the dump"
rm -f $ZDOTDIR/.zcompdump $ZDOTDIR/.zcompdump.zwc

# --- C19: a generator that reads stdin gets /dev/null -----------------------------------------------------
new_case C19
start=$EPOCHREALTIME
bounded_refresh $D foo cat
elapsed=$(( EPOCHREALTIME - start ))
assert_eq $ST 1 "status (empty output)"
assert_contains "$(<$T/err)" "generate.zsh: foo: " "message names the tool"
assert_lt $elapsed 2 "returned within 2 s"

# --- C20: completion_copy_from_install ----------------------------------------------------------------------
new_case C20
mkdir -p $T/inst
script $T/bin/mise "[ \"\$1\" = where ] && [ \"\$2\" = helix ] && echo $T/inst && exit 0; exit 1"
rehash
completion_copy_from_install helix '*/contrib/completion/hx.zsh' >$T/out 2>$T/err
assert_ne $? 0 "0 matches: status"
assert_lacks "$(<$T/err)" "no matches found" "0 matches: no zsh glob error"
mkdir -p $T/inst/a/contrib/completion $T/inst/b/contrib/completion
print '#compdef hx' >$T/inst/a/contrib/completion/hx.zsh
print '#compdef hx' >$T/inst/b/contrib/completion/hx.zsh
completion_copy_from_install helix '*/contrib/completion/hx.zsh' >$T/out 2>$T/err
assert_ne $? 0 "2 matches: status"
rm -r $T/inst/b
print -r -- $'#compdef hx\n_hx() { }' >$T/inst/a/contrib/completion/hx.zsh
completion_copy_from_install helix '*/contrib/completion/hx.zsh' >$T/out 2>$T/err
assert_eq $? 0 "1 match: status"
assert_true "1 match: content" cmp -s $T/out $T/inst/a/contrib/completion/hx.zsh

# --- C21: the external stat is not shadowed ------------------------------------------------------------------
new_case C21
refresh $D foo foo completion zsh
assert_eq "$(whence -w stat)" "stat: command" "whence -w stat"

# --- C22: the key describes the binary as it was before the generator ran --------------------------------------
# The generator changes foo's ctime while it runs; the published key must carry the earlier ctime so
# the next refresh notices the change.
new_case C22
before_ctime=$(file_ctime ${commands[foo]:A})
script $T/bin/changing-gen "sleep 1.1; chmod 750 ${commands[foo]:A}; cat $T_BODY"
rehash
refresh $D foo changing-gen
assert_eq $ST 0 "status"
key_words $D/_foo
assert_eq "${reply[3]}" "$before_ctime" "key ctime is the one read before generation"
assert_ne "$(file_ctime ${commands[foo]:A})" "$before_ctime" "precondition: the generator changed the ctime"
# The generator runs again and, on Linux, chmod to the same mode moves the ctime once more; the
# key must again hold the ctime read before that run.
second_before=$(file_ctime ${commands[foo]:A})
refresh $D foo changing-gen
assert_eq $ST 0 "second refresh status"
key_words $D/_foo
assert_eq "${reply[3]}" "$second_before" "next refresh records the ctime read before it ran"

# --- C23: a dump that cannot be removed is reported -------------------------------------------------------------
new_case C23
print dump >$ZDOTDIR/.zcompdump
chmod 555 $ZDOTDIR
refresh $D foo foo completion zsh
chmod 755 $ZDOTDIR
assert_eq $ST 1 "status"
assert_contains "$(<$T/err)" "could not remove" "message"
assert_eq "$(sed -n 1p $D/_foo 2>/dev/null)" "#compdef foo" "the completion itself was published"
rm -f $ZDOTDIR/.zcompdump

# --- C24: a one-line generator output without a final newline -------------------------------------------------------
new_case C24
script $T/bin/oneline "printf '#compdef foo'"
rehash
refresh $D foo oneline
assert_eq $ST 0 "status"
assert_eq "$(sed 2d $D/_foo; print x)" "$(print '#compdef foo'; print x)" "body is the one line, newline-terminated"
assert_eq "$(wc -l <$D/_foo | tr -d ' ')" 2 "two lines: #compdef and the key"

# --- C25: a shim found first is resolved through mise ------------------------------------------------------------
# As on a machine whose inherited PATH already holds the tool's real directory: mise activate leaves
# that entry behind its shims, so $commands finds the shim. mise itself says where the binary is.
new_case C25
mkdir -p $T/real
mv $T/bin/foo $T/real/foo
script $T/bin/mise "case \"\$(basename \"\$0\")\" in foo) exec $T/real/foo \"\$@\";; esac
[ \"\$1\" = which ] && [ \"\$2\" = foo ] && { echo $T/real/foo; exit 0; }
exit 1"
ln -s $T/bin/mise $MISE_DATA_DIR/shims/foo
path=($MISE_DATA_DIR/shims $T/real $T/bin ${(s.:.)BASE_PATH})
rehash
refresh $D foo foo completion zsh
assert_eq $ST 0 "status"
assert_eq "$(<$T/err)" "" "stderr"
key_words $D/_foo
assert_eq "${reply[4]}" "${T:A}/real/foo" "key path is the binary mise names"
assert_eq "${reply[3]}" "$(file_ctime $T/real/foo)" "key ctime is that binary's"
refresh $D foo foo completion zsh
assert_eq "$(log_lines)" 1 "an unchanged binary is not regenerated"
sleep 1.1
chmod 750 $T/real/foo
refresh $D foo foo completion zsh
assert_eq "$(log_lines)" 2 "a changed binary behind the shim is regenerated"
rm $MISE_DATA_DIR/shims/foo

# --- C26: an answer from mise which that does not name the binary is refused -------------------------------------
# shim_case <label> <shell lines answering `mise which foo`> [shim location: shims (default) or outside]
# In the answer, @T@ stands for this case's directory and @M@ for MISE_DATA_DIR; the caller cannot
# write $T because it is expanded before new_case sets it.
shim_case() {
	new_case C26-$1
	mkdir -p $T/real $T/outside
	mv $T/bin/foo $T/real/foo
	local answer=${${2//@T@/$T}//@M@/$MISE_DATA_DIR}
	script $T/bin/mise "case \"\$(basename \"\$0\")\" in foo) exec $T/real/foo \"\$@\";; esac
if [ \"\$1\" = which ] && [ \"\$2\" = foo ]; then
$answer
fi
exit 1"
	if [[ ${3:-shims} == shims ]]; then
		ln -s $T/bin/mise $MISE_DATA_DIR/shims/foo
		path=($MISE_DATA_DIR/shims $T/real $T/bin ${(s.:.)BASE_PATH})
	else
		ln -s $T/bin/mise $T/outside/foo
		path=($T/outside $T/real $T/bin ${(s.:.)BASE_PATH})
	fi
	rehash
	start=$EPOCHREALTIME
	bounded_refresh $D foo foo completion zsh
	elapsed=$(( EPOCHREALTIME - start ))
	rm -f $MISE_DATA_DIR/shims/foo
}

# refused <label>: the case above must fail closed.
refused() {
	assert_eq $ST 1 "status"
	assert_contains "$(<$T/err)" "resolves to a mise shim" "message"
	assert_absent $D/_foo "nothing published"
	assert_true "no temp files" no_tmp_files
}

shim_case directory "echo @T@/real; exit 0"
refused
shim_case not-executable "chmod 644 @T@/real/foo; echo @T@/real/foo; exit 0"
refused
shim_case mise-itself "echo @T@/bin/mise; exit 0"
refused
shim_case a-shim "echo @M@/shims/foo; exit 0"
refused
shim_case non-zero-exit "echo @T@/real/foo; exit 3"
refused
shim_case two-lines "echo @T@/real/foo; echo /bin/sh; exit 0"
refused
shim_case hangs "while :; do sleep 1; done"
refused
assert_lt $elapsed 12 "a hanging mise which is cut off within 12 s"
assert_contains "$(<$T/err)" "timed out" "message mentions the timeout"
shim_case outside-shims-dir "echo @T@/real/foo; exit 0" outside
assert_eq $ST 0 "a link to mise outside the shims dir is resolved: status"
key_words $D/_foo
assert_eq "${reply[4]}" "${T:A}/real/foo" "a link to mise outside the shims dir is resolved: key path"

t_finish
