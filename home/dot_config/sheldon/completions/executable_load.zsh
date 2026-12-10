local completion_dir="${${(%):-%N}:A:h}"
source "${completion_dir}/generate.zsh"

fpath=("$completion_dir" $fpath)
# A child shell inherits FPATH and prepends the same directories again; compinit counts every
# repeat, so shells of different ancestry would keep rebuilding each other's dump.
typeset -U fpath

autoload -Uz compinit
compinit
