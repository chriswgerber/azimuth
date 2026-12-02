#!/bin/zsh
# Build a synthetic DOTFILES_DIR that follows the layout of a real one.
#
# Root: config.zsh, post-config.zsh, init.zsh, post-init.zsh.
# Each project pNN has:
#   config.zsh   -dot-fpath-add functions; -dot-fpath-add completions "skip";
#                -dot-path-add bin
#   init.zsh     -dot-symlink-update pNN/rc .config/pNN/rc; -dot-cache-read-file pNN.sh
#   functions/   $nfuncs autoloadable functions (odd-numbered ones executable)
#   completions/ _pNN
#   rc           target of the symlink
# Two extra directories cover edge cases: "empty" has no zsh files and
# "Zeta" has a capitalized name, which tests sort order.
#
# Every sourced file appends its path, relative to DOTFILES_DIR, to the
# AZ_TRACE array. The equivalence test uses this to check source order.
#
# Usage: zsh bench/fixture/gen.zsh <dir> [projects=20] [funcs=5]

emulate -L zsh
local dir=${1:?usage: gen.zsh <dir> [projects] [funcs]} n=${2:-20} nf=${3:-5}
mkdir -p -- $dir
dir=${dir:A}

local trace='typeset -ga AZ_TRACE; AZ_TRACE+=(${${(%):-%x}#${DOTFILES_DIR}/})'

print -r -- "#!/bin/zsh
$trace
export FIXTURE_ROOT_CONFIG=1" > $dir/config.zsh
print -r -- "$trace" > $dir/post-config.zsh
print -r -- "$trace" > $dir/init.zsh
print -r -- "$trace" > $dir/post-init.zsh

local i k p
for (( i = 1; i <= n; i++ )); do
  p=p${(l:2::0:)i}
  mkdir -p -- $dir/$p/functions $dir/$p/completions $dir/$p/bin
  print -r -- "#!/bin/zsh
$trace
-dot-fpath-add \"\${DOTFILES_DIR}/$p/functions\"
-dot-fpath-add \"\${DOTFILES_DIR}/$p/completions\" \"skip\"
-dot-path-add \"\${DOTFILES_DIR}/$p/bin\"" > $dir/$p/config.zsh
  print -r -- "#!/bin/zsh
$trace
-dot-symlink-update $p/rc .config/$p/rc
-dot-cache-read-file \"$p.sh\"" > $dir/$p/init.zsh
  for (( k = 1; k <= nf; k++ )); do
    print -r -- "print -r -- ${p}_f$k \"\$@\"" > $dir/$p/functions/${p}_f$k
    (( k % 2 )) && chmod +x $dir/$p/functions/${p}_f$k
  done
  print -r -- "#compdef $p
_arguments '--help[show help]'" > $dir/$p/completions/_$p
  print -r -- "# rc for $p" > $dir/$p/rc
done

mkdir -p -- $dir/empty $dir/Zeta
print -r -- "$trace" > $dir/Zeta/config.zsh
print -r -- $dir
