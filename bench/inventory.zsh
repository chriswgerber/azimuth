#!/bin/zsh
# Inventory of azimuth library functions.
#
# Lists every `function -dot-*` in lib/*.zsh except the ones defined in
# lib/deprecated.zsh. The exclusion list is read from that file, not typed in.
#
# Columns (TSV):
#   name     function name
#   file     lib file that defines it
#   kind     state     - changes the calling shell (fpath, PATH, source, ...)
#            portable  - can run as a separate process (ported to Rust)
#            fallback  - zsh body of a ported function (`<name>-zsh`)
#            unknown   - not classified yet (the inventory test fails on this)
#   startup  yes if reachable from -dot-main through -dot-* calls
#
# Usage: zsh bench/inventory.zsh [lib_dir] [out_file]
#   Prints the table to stdout and writes it to out_file
#   (default bench/inventory.tsv). Pass "-" as out_file to skip writing.

emulate -L zsh
setopt extended_glob

local root=${0:A:h:h}
local lib_dir=${1:-$root/lib}
local out=${2:-$root/bench/inventory.tsv}

# Functions that must run in the calling shell. Everything else in scope is
# portable. Keep this list in sync with the plan's Background section.
local -a state_fns=(
  -dot-main
  -dot-path-add
  -dot-fpath-add
  -dot-file-source
  -dot-dir-glob-source
  -dot-dir-projects-upgrade
  -dot-cache-read-file
  -dot-autoload-reload
  -dot-compinit-reload
  -dot-github-plugin-add
  -dot-omz-load-plugin
  -dot-zprofile-run
  -dot-azimuth-update     # orchestrator: calls -dot-dir-projects-upgrade
  -dot-cache-update-file  # evals in a subshell of the caller (needs its functions)
  -dot-azimuth-has-bin    # stub helper, checked in the calling shell
  -dot-azimuth-bin-install
)
local -a portable_fns=(
  -dot-cache-create-file
  -dot-cache-fnc-dir
  -dot-cache-fnc-clear
  -dot-fpath-recompile
  -dot-fpath-completion-update
  -dot-cache-repos-update
  -dot-dir-repos-upgrade
  -dot-zsh-plugins-upgrade
  -dot-symlink-update
  -dot-github-repo-install
  -dot-omz-install
  -dot-brew-bundle-install
  -dot-brew-bundle-dump
  -dot-brew-upgrade
  -dot-help
  -dot-help-print-cmd
  -dot-init-compile
  -dot-azimuth-bootstrap
)

# Print the names defined with `function -dot-*()` in a file.
function _inv_names() {
  local line
  while IFS= read -r line; do
    [[ $line == (#b)function[[:space:]]##(-dot-[A-Za-z0-9-]##)\(\)* ]] && print -r -- $match[1]
  done < $1
}

# Print the -dot-* names called in a function's body.
function _inv_calls() {
  local file=$1 fn=$2 line rest w in_fn=0
  local -A seen
  while IFS= read -r line; do
    if [[ $line == function[[:space:]]##${fn}\(\)* ]]; then in_fn=1; continue; fi
    (( in_fn )) || continue
    [[ $line == function[[:space:]]* || $line == \}* ]] && break
    [[ $line == [[:space:]]#\#* ]] && continue
    rest=$line
    while [[ $rest =~ '-dot-[A-Za-z0-9-]+' ]]; do
      w=$MATCH; rest=${rest[MEND+1,-1]}
      [[ $w != $fn && -z ${seen[$w]} ]] && { seen[$w]=1; print -r -- $w }
    done
  done < $file
}

local -a excluded=( $(_inv_names $lib_dir/deprecated.zsh) )
local -A file_of
local f n
for f in $lib_dir/*.zsh(N); do
  [[ ${f:t} == deprecated.zsh ]] && continue
  for n in $(_inv_names $f); do
    (( ${excluded[(Ie)$n]} )) && continue
    file_of[$n]=$f
  done
done

# Startup reachability: breadth-first search from -dot-main.
local -A startup
local -a queue=(-dot-main)
local c kind
while (( $#queue )); do
  n=$queue[1]; shift queue
  [[ -n ${startup[$n]} || -z ${file_of[$n]} ]] && continue
  startup[$n]=yes
  for c in $(_inv_calls ${file_of[$n]} $n); do
    # A stub's work happens in its -zsh fallback when the binary is absent.
    queue+=($c)
    [[ -n ${file_of[$c-zsh]} ]] && queue+=($c-zsh)
  done
  [[ -n ${file_of[$n-zsh]} ]] && queue+=($n-zsh)
done

local -a rows=("name	file	kind	startup")
for n in ${(ok)file_of}; do
  kind=unknown
  if (( ${state_fns[(Ie)$n]} )); then kind=state
  elif (( ${portable_fns[(Ie)$n]} )); then kind=portable
  elif [[ $n == *-zsh ]] && (( ${portable_fns[(Ie)${n%-zsh}]} )); then kind=fallback
  fi
  rows+=("$n	${file_of[$n]:t}	$kind	${startup[$n]:-no}")
done

print -rl -- $rows
print -r -- "# excluded (lib/deprecated.zsh): ${#excluded}" >&2
[[ $out != - ]] && print -rl -- $rows > $out
