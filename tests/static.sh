#!/bin/bash
# Static checks on the zsh startup sources (spec §7 S1–S4, H5). Bash and grep only, so it also runs
# on runners without zsh. Run from anywhere: bash tests/static.sh
set -uo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
generate=$repo/home/dot_config/sheldon/completions/executable_generate.zsh
load=$repo/home/dot_config/sheldon/completions/executable_load.zsh
plugins=$repo/home/dot_config/sheldon/plugins.toml
zshrc=$repo/home/dot_zshrc

failed=0
fail() {
	echo "FAIL $1" >&2
	failed=1
}

# S1: generators run as words, and freshness never spawns a --version.
if grep -nwE 'eval' "$generate"; then fail "S1: generate.zsh uses eval"; fi
if grep -nF -- '--version' "$generate"; then fail "S1: generate.zsh runs --version"; fi

# S2: load.zsh starts no brew, de-duplicates fpath, and calls compinit bare.
if grep -nw 'brew' "$load"; then fail "S2: load.zsh mentions brew"; fi
compinit_calls=$(grep -nE '^[[:space:]]*compinit([[:space:]]|$)' "$load")
if [ "$(printf '%s\n' "$compinit_calls" | grep -c .)" != 1 ] ||
	! printf '%s\n' "$compinit_calls" | grep -qE ':[[:space:]]*compinit[[:space:]]*$'; then
	fail "S2: load.zsh must call compinit exactly once with no arguments (got: $compinit_calls)"
fi
dedupe_line=$(grep -nE '^[[:space:]]*typeset -U fpath[[:space:]]*$' "$load" | head -1 | cut -d: -f1)
compinit_line=${compinit_calls%%:*}
if [ -z "$dedupe_line" ] || [ -z "$compinit_line" ] || [ "$dedupe_line" -ge "$compinit_line" ]; then
	fail "S2: load.zsh must run 'typeset -U fpath' before compinit"
fi

# S3: zsh-completions joins fpath at load time, before load.zsh.
block=$(awk '/^\[plugins\.zsh-completions\]/{on=1; next} /^\[/{on=0} on' "$plugins")
grep -qxF 'dir = "src"' <<<"$block" || fail "S3: zsh-completions needs dir = \"src\""
grep -qxF 'apply = ["fpath"]' <<<"$block" || fail "S3: zsh-completions needs apply = [\"fpath\"]"
zc_line=$(grep -n '^\[plugins\.zsh-completions\]' "$plugins" | cut -d: -f1)
local_line=$(grep -n '^\[plugins\.local-completions\]' "$plugins" | cut -d: -f1)
if [ -z "$zc_line" ] || [ -z "$local_line" ] || [ "$zc_line" -ge "$local_line" ]; then
	fail "S3: zsh-completions must come before local-completions"
fi

# H5: history does not depend on sheldon's output.
hist_line=$(grep -n '^HISTFILE=' "$zshrc" | head -1 | cut -d: -f1)
sheldon_line=$(grep -n 'sheldon source' "$zshrc" | head -1 | cut -d: -f1)
if [ -z "$hist_line" ] || [ -z "$sheldon_line" ] || [ "$hist_line" -ge "$sheldon_line" ]; then
	fail "H5: .zshrc must set HISTFILE before the sheldon line"
fi

# S5: snaps are installed through snap_install, which retries the snap store's transient errors.
# Every script chezmoi can run lives under home/, so all of it is searched except snap.sh itself;
# grep's status 2 (an unreadable tree) fails the check instead of passing it.
grep -rnE 'snap[[:space:]]+install' "$repo/home" --exclude=snap.sh
case $? in
0) fail "S5: install snaps with snap_install from .chezmoitemplates/snap.sh" ;;
1) ;;
*) fail "S5: could not search $repo/home" ;;
esac

# S4: the zsh sources parse.
if command -v zsh >/dev/null; then
	for f in "$generate" "$load" "$zshrc"; do
		zsh -n "$f" || fail "S4: $f does not parse"
	done
fi

if [ "$failed" = 0 ]; then echo "static.sh: all checks passed"; fi
exit "$failed"
