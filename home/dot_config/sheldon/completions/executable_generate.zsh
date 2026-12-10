_completion_dir="${${(%):-%N}:A:h}"

# Only zstat: loading all of zsh/stat would shadow the external stat for the rest of the session.
zmodload -F zsh/stat b:zstat
zmodload zsh/datetime zsh/zselect

# A hung command would otherwise block every new login shell.
COMPLETION_GENERATOR_TIMEOUT_SECONDS=10
COMPLETION_STDERR_EXCERPT_LINES=20
# Format tag of the key on line 2 of each completion file; changing it regenerates every file.
COMPLETION_KEY_TAG='#completion-key v1'

# _completion_fail <name> <reason> [stderr file]
function _completion_fail() {
	print -u2 -r -- "generate.zsh: $1: $2; kept the previous file, will retry at next login"
	if [[ -s $3 ]]; then
		head -n $COMPLETION_STDERR_EXCERPT_LINES -- $3 | sed 's/^/    /' >&2
	fi
}

# Stops a process and every descendant. Each generation is stopped before the next is listed, so
# nothing can fork away between listing and killing; the group is not usable because job control
# is off when there is no terminal.
function _completion_kill_tree() {
	emulate -L zsh
	local -a tree=($1) found fields
	local line listing
	kill -STOP $1 2>/dev/null
	while true; do
		found=()
		if ! listing=$(ps -A -o pid= -o ppid= 2>/dev/null); then
			print -u2 -r -- "generate.zsh: cannot list processes; only process $1 was killed, its children may survive"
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

# _completion_run <stdout file> <stderr file> <command>...
# Runs the command with stdin from /dev/null, killing it and its descendants once it outlives the
# timeout. Sets REPLY to its exit status, or to "timeout"; returns 0 only for exit status 0.
function _completion_run() {
	emulate -L zsh
	# no_bg_nice: renicing the child prints an error where raising the nice value is denied.
	setopt local_traps no_monitor no_notify no_bg_nice
	local out=$1 err=$2 pid
	shift 2
	{
		( "$@" ) </dev/null >| $out 2>| $err &
		pid=$!
		local deadline=$(( EPOCHREALTIME + COMPLETION_GENERATOR_TIMEOUT_SECONDS ))
		while kill -0 $pid 2>/dev/null; do
			if (( EPOCHREALTIME > deadline )); then
				_completion_kill_tree $pid
				wait $pid 2>/dev/null
				pid=
				REPLY=timeout
				return 1
			fi
			zselect -t 2
		done
		wait $pid 2>/dev/null
		REPLY=$?
		pid=
		(( REPLY == 0 ))
	} always {
		[[ -n $pid ]] && _completion_kill_tree $pid
	}
}

# completion_refresh <dir> <name> <generator word>...
# Publishes <dir>/_<name> from the generator's output when the key on its line 2 (the resolved
# binary, its ctime and the generator words) no longer matches; returns 1 with a message when a
# fresh file cannot be produced, keeping whatever file was there.
function completion_refresh() {
	emulate -L zsh
	local dir=$1 name=$2
	shift 2
	local -a generator=("$@")

	(( $+commands[$name] )) || return 0

	local dest=$dir/_$name
	local out=$dir/.tmp.$name.$$ err=$dir/.tmp.$name.$$.err pub=$dir/.tmp.$name.$$.pub
	local tmp_ready=0
	{
		local unresolved=${commands[$name]:a} resolved=${commands[$name]:A}
		local shims=${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}/shims
		local mise_bin=${commands[mise]:+${commands[mise]:A}}
		# A key built on a shim would follow mise, not the tool, and never notice an update. A shim
		# is found first when the tool's own directory was already on the inherited PATH, because
		# mise activate leaves such an entry behind its shims; mise then names the real binary.
		if [[ "${unresolved:h:A}" == "${shims:A}" ]] ||
			[[ $name != mise && -n $mise_bin && "$resolved" == "$mise_bin" ]]; then
			local named= why="mise which does not name the binary"
			if [[ -z $mise_bin ]]; then
				why="mise is not on PATH"
			elif ! { : >| $out && : >| $err } 2>/dev/null; then
				_completion_fail $name "cannot write in $dir"
				return 1
			else
				tmp_ready=1
				if _completion_run $out $err command mise which $name; then
					named=$(<$out)
				elif [[ $REPLY == timeout ]]; then
					why="mise which timed out after $COMPLETION_GENERATOR_TIMEOUT_SECONDS s"
				fi
			fi
			if [[ $named != /* || $named == *$'\n'* || ! -f $named || ! -x $named ||
				"${named:A}" == "$mise_bin" || "${named:a:h:A}" == "${shims:A}" ]]; then
				_completion_fail $name "resolves to a mise shim ($unresolved) and $why"
				return 1
			fi
			resolved=${named:A}
		fi

		local -a ctime
		if ! zstat -A ctime +ctime -- $resolved 2>/dev/null; then
			_completion_fail $name "cannot read the ctime of $resolved"
			return 1
		fi
		local key="$COMPLETION_KEY_TAG ${(q+)ctime[1]} ${(q+)resolved} ${(j: :)${(q+)generator[@]}}"

		if [[ -L $dest || ( -e $dest && ! -f $dest ) ]]; then
			_completion_fail $name "$dest is not a regular file; remove it"
			return 1
		fi
		if [[ -f $dest ]]; then
			local first= second=
			{ IFS= read -r first; IFS= read -r second } <$dest 2>/dev/null
			[[ $second == "$key" ]] && return 0
		fi

		if (( ! tmp_ready )) && ! { : >| $out && : >| $err } 2>/dev/null; then
			_completion_fail $name "cannot write in $dir"
			return 1
		fi
		tmp_ready=1

		if ! _completion_run $out $err "${generator[@]}"; then
			if [[ $REPLY == timeout ]]; then
				_completion_fail $name "timed out after $COMPLETION_GENERATOR_TIMEOUT_SECONDS s" $err
			else
				_completion_fail $name "generator exited with status $REPLY" $err
			fi
			return 1
		fi
		local line1=
		IFS= read -r line1 <$out
		if [[ ! -s $out || $line1 != '#compdef'* ]]; then
			_completion_fail $name "generator output does not start with #compdef" $err
			return 1
		fi

		if ! {
			{ print -r -- $line1; print -r -- $key; tail -n +2 -- $out } >| $pub &&
				command chmod 644 $pub &&
				command mv -f -- $pub $dest
		} 2>/dev/null; then
			_completion_fail $name "cannot publish $dest"
			return 1
		fi

		# compinit rebuilds its dump only when the number of completion files changes, so a
		# changed #compdef line would otherwise keep its old registration.
		local dump=${ZDOTDIR:-$HOME}/.zcompdump
		if ! command rm -f -- $dump $dump.zwc 2>/dev/null; then
			print -u2 -r -- "generate.zsh: $name: published, but could not remove $dump; remove it by hand"
			return 1
		fi
		return 0
	} always {
		(( tmp_ready )) && command rm -f -- $out $err $pub 2>/dev/null
	}
}

# completion_copy_from_install <mise tool> <glob below its install dir>
# Prints the one file matching the glob; fails when there is none or more than one.
function completion_copy_from_install() {
	emulate -L zsh
	local root
	if ! root=$(mise where $1 2>/dev/null) || [[ -z $root ]]; then
		print -u2 -r -- "mise where $1 failed"
		return 1
	fi
	local -a matches=($root/${~2}(N))
	if (( $#matches != 1 )); then
		print -u2 -r -- "$2 matched $#matches files under $root"
		return 1
	fi
	cat -- $matches[1]
}

[[ -o login && -o interactive ]] || return

completion_refresh $_completion_dir chezmoi chezmoi completion zsh
completion_refresh $_completion_dir sheldon sheldon completions --shell zsh
completion_refresh $_completion_dir mise mise completion zsh

completion_refresh $_completion_dir gh gh completion --shell zsh
completion_refresh $_completion_dir docker docker completion zsh
completion_refresh $_completion_dir kubectl kubectl completion zsh

completion_refresh $_completion_dir rustup rustup completions zsh
completion_refresh $_completion_dir cargo rustup completions zsh cargo
completion_refresh $_completion_dir uv uv generate-shell-completion zsh
completion_refresh $_completion_dir uvx uvx --generate-shell-completion zsh
completion_refresh $_completion_dir pixi pixi completion --shell zsh
completion_refresh $_completion_dir pnpm pnpm completion zsh
completion_refresh $_completion_dir op op completion zsh

completion_refresh $_completion_dir starship starship completions zsh
completion_refresh $_completion_dir hx completion_copy_from_install helix '*/contrib/completion/hx.zsh'
completion_refresh $_completion_dir fastfetch completion_copy_from_install fastfetch '*/usr/share/zsh/site-functions/_fastfetch'

completion_refresh $_completion_dir codex codex completion zsh
