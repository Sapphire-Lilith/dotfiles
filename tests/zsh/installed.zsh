# Startup state after a real install (spec §7 F2–F9, H1–H2), probed from launchd-like clean shells.
# F4 touches the installed chezmoi binary and every probe may rewrite ~/.zcompdump, so this only
# runs on a CI runner. Run: zsh -f tests/zsh/installed.zsh

if [[ $GITHUB_ACTIONS != true ]]; then
	print -u2 "installed.zsh: refusing to run outside GitHub Actions; it modifies the installed tools"
	exit 2
fi

source ${0:A:h}/lib.zsh
setopt extended_glob

COMP=$HOME/.config/sheldon/completions
DUMP=$HOME/.zcompdump
ZSH_BIN=$(command -v zsh)

# clean <code>: a login interactive zsh started the way a terminal starts one, nothing inherited.
clean() {
	env -i HOME=$HOME USER=$USER LOGNAME=$USER SHELL=$ZSH_BIN TERM=xterm-256color \
		PATH=/usr/bin:/bin:/usr/sbin:/sbin $ZSH_BIN -lic "$1" 2>/dev/null
}

key_words() {
	reply=(${(Q)${(z)"$(sed -n 2p $1)"}})
}

snapshot() {
	local f
	for f in $COMP/_*(N) $DUMP; do
		print -r -- "$f $(file_inode $f) $(file_mtime $f)"
	done
}

clean exit
clean exit

# --- H1, H2: history settings on the real HOME ------------------------------------------------------
t_case H1
assert_eq "$(clean 'print -r -- "$HISTFILE $HISTSIZE $SAVEHIST"')" "$HOME/.zsh_history 60000 50000" "values"
t_case H2
for o in extended_history inc_append_history_time hist_expire_dups_first hist_ignore_dups \
	hist_ignore_space hist_reduce_blanks hist_fcntl_lock; do
	assert_eq "$(clean "[[ -o $o ]] && print on || print off")" on $o
done
for o in share_history inc_append_history; do
	assert_eq "$(clean "[[ -o $o ]] && print on || print off")" off $o
done

# --- F2: every published completion carries a current key for the real binary ------------------------
t_case F2
resolved=("${(@f)$(clean 'for f in ~/.config/sheldon/completions/_*(N); do n=${f:t}; n=${n#_}; (( $+commands[$n] )) && print -r -- "$n ${commands[$n]:A}"; done')}")
typeset -A real_path
for entry in $resolved; do real_path[${entry%% *}]=${entry#* }; done
for name in chezmoi sheldon mise gh uv starship hx; do
	assert_ne "${real_path[$name]}" "" "$name resolves in a clean login and has a completion file"
done
for name in ${(k)real_path}; do
	f=$COMP/_$name
	assert_prefix "$(sed -n 1p $f)" "#compdef" "_$name line 1"
	assert_prefix "$(sed -n 2p $f)" "#completion-key v1 " "_$name key line"
	key_words $f
	assert_eq "${reply[4]}" "${real_path[$name]}" "_$name key path"
	assert_eq "${reply[3]}" "$(file_ctime ${real_path[$name]})" "_$name key ctime"
	assert_lacks "${reply[4]}" "/.local/share/mise/shims/" "_$name key path is not a shim"
done

# --- F3: a login with nothing changed writes nothing -----------------------------------------------------
t_case F3
before=$(snapshot)
clean exit
assert_eq "$(snapshot)" "$before" "inodes and mtimes of completions and dump"

# --- F4: replacing one binary regenerates exactly that completion and drops the dump ---------------------
t_case F4
chezmoi_bin=${real_path[chezmoi]}
before=$(snapshot | grep -v -e "/_chezmoi " -e "$DUMP ")
old_inode=$(file_inode $COMP/_chezmoi)
# The new dump may reuse the freed inode number, so its age is what shows it was rebuilt.
old_dump_mtime=$(file_mtime $DUMP)
sleep 1.1
touch $chezmoi_bin
clean exit
assert_ne "$(file_inode $COMP/_chezmoi)" "$old_inode" "_chezmoi republished"
key_words $COMP/_chezmoi
assert_eq "${reply[3]}" "$(file_ctime $chezmoi_bin)" "_chezmoi key ctime"
assert_eq "$(snapshot | grep -v -e "/_chezmoi " -e "$DUMP ")" "$before" "other completions untouched"
assert_true "dump exists" test -f $DUMP
assert_lt $old_dump_mtime $(file_mtime $DUMP) "dump rebuilt after the touch"

# --- F5: zsh-completions is registered however the shell was started ------------------------------------
t_case F5
assert_eq "$(clean 'print -r -- $_comps[afew]')" _afew "top-level shell"
assert_eq "$(clean 'zsh -ic '\''print -r -- $_comps[afew]'\'' 2>/dev/null')" _afew "child shell"

# --- F6: Homebrew completions once, still registered (macOS) ---------------------------------------------
if [[ $OSTYPE == darwin* ]]; then
	t_case F6
	assert_eq "$(clean 'm=(${(M)fpath:#$HOMEBREW_PREFIX/share/zsh/site-functions}); print -r -- $#m')" 1 "site-functions entries"
	assert_eq "$(clean 'print -r -- $_comps[brew]')" _brew "brew completion"
fi

# --- F7: fpath order at compinit --------------------------------------------------------------------------
t_case F7
order=("${(@f)$(clean 'print -rl -- $fpath')}")
assert_eq "${order[1]}" "$COMP" "fpath[1]"
src_index=${order[(i)*/zsh-completions/src]}
assert_true "zsh-completions src in fpath" test $src_index -le $#order
for i in {1..$#order}; do
	if [[ ${order[i]} == (/usr/share/zsh/*|*/share/zsh/site-functions) ]]; then
		assert_lt $src_index $i "src before ${order[i]}"
	fi
done

# --- F8: the external stat is not shadowed -----------------------------------------------------------------
t_case F8
assert_eq "$(clean 'whence -w stat')" "stat: command" "whence -w stat"

# --- F9: no duplicate fpath entries, so top-level and child shells share one dump -------------------------
t_case F9
dup_probe='typeset -aU u; u=($fpath); print -r -- $(( $#fpath - $#u ))'
assert_eq "$(clean $dup_probe)" 0 "top-level duplicates"
assert_eq "$(clean "zsh -ic ${(q)dup_probe} 2>/dev/null")" 0 "child duplicates"
clean exit
dump_inode=$(file_inode $DUMP)
clean 'zsh -ic exit 2>/dev/null'
clean exit
assert_eq "$(file_inode $DUMP)" "$dump_inode" "dump kept across top-level, child, top-level"

t_finish
