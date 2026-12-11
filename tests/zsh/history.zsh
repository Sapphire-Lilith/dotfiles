# History settings from home/dot_zshrc (spec §3.1, §7 H1–H4), checked in a throwaway HOME so the
# real ~/.zsh_history is never touched. sheldon is deliberately absent from PATH, which is H4.
# Run: zsh -f tests/zsh/history.zsh

source ${0:A:h}/lib.zsh
REPO=${0:A:h:h:h}
R=$$

H=$T_ROOT/home
mkdir -p $H
cp $REPO/home/dot_zshrc $H/.zshrc

clean_zsh() {
	env -i HOME=$H USER=$USER LOGNAME=$USER TERM=xterm-256color \
		PATH=/usr/bin:/bin:/usr/sbin:/sbin zsh "$@"
}

ON_OPTIONS=(extended_history inc_append_history_time hist_expire_dups_first hist_ignore_dups
	hist_ignore_space hist_reduce_blanks hist_fcntl_lock)
OFF_OPTIONS=(share_history inc_append_history)

# probe <code> <file>: runs <code> in a clean interactive zsh, its output into <file>, under a limit,
# because that shell reads the .zshrc under test.
probe_to_file() {
	clean_zsh -ic $1 >$2 2>/dev/null
}
probe() {
	: >$2
	t_bounded 30 "an interactive zsh running: $1" probe_to_file $1 $2
}

# --- H1 and H4: values, with sheldon missing ------------------------------------------------------
t_case H1
probe 'print -r -- "$HISTFILE $HISTSIZE $SAVEHIST"' $T_ROOT/h1
values=$(<$T_ROOT/h1)
assert_eq "$values" "$H/.zsh_history 60000 50000" "HISTFILE HISTSIZE SAVEHIST"

# --- H2: options -------------------------------------------------------------------------------------
t_case H2
probe 'for o in '"$ON_OPTIONS $OFF_OPTIONS"'; do [[ -o $o ]] && print -r -- "$o=on" || print -r -- "$o=off"; done' $T_ROOT/h2
states=$(<$T_ROOT/h2)
for o in $ON_OPTIONS; do
	assert_contains "$states" "$o=on" "$o"
done
for o in $OFF_OPTIONS; do
	assert_contains "$states" "$o=off" "$o"
done

# --- H3: what reaches the file, typed into a real interactive shell ------------------------------------
t_case H3
input() {
	sleep 2
	print -r -- "true hist-probe-$R"
	sleep 1
	print -r -- "grep -c hist-probe-$R ~/.zsh_history >$T_ROOT/mid"
	sleep 1
	print -r -- " true hist-secret-$R"
	sleep 1
	print -r -- "true   hist-blank-$R"
	sleep 1
	print -r -- "exit"
	sleep 1
}
session() {
	if [[ $OSTYPE == darwin* ]]; then
		input | clean_zsh -fc "script -q /dev/null zsh -i" >/dev/null 2>&1
	else
		input | clean_zsh -fc "script -qec 'zsh -i' /dev/null" >/dev/null 2>&1
	fi
}
# The session normally takes about 7 s; a shell that never reads "exit" must not hang the run.
t_bounded 60 "the H3 terminal session" session
history_text=$(cat $H/.zsh_history 2>/dev/null)
assert_eq "$(cat $T_ROOT/mid 2>/dev/null)" 1 "a command is in the file before the shell exits"
assert_eq "$(grep -cE "^: [0-9]+:[0-9]+;true hist-probe-$R\$" $H/.zsh_history 2>/dev/null)" 1 "timestamped entry"
assert_lacks "$history_text" "hist-secret-$R" "a command typed with a leading space is not saved"
assert_contains "$history_text" ";true hist-blank-$R" "blanks are reduced"

t_finish
