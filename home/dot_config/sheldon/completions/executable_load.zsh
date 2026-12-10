local completion_dir="${${(%):-%N}:A:h}"
source "${completion_dir}/generate.zsh"

fpath=("$completion_dir" $fpath)

autoload -Uz compinit
compinit
