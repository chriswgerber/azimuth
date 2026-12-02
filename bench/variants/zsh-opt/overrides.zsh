

#===============================================================================
# zsh-opt: pure-zsh rewrites of the startup functions, appended to the
# frozen baseline (bench/variants/zsh/main.zsh). The resulting shell state is
# the same (see bench/test/startup.test.zsh); the work is done with builtins
# and globs instead of subprocesses.
#
#   baseline                                  zsh-opt
#   _CUR_DIR=$(dirname "$0")         (fork)   ${0:h}                (sed in az_variant_build)
#   find | tr in -dot-fpath-add      (2 fork) one glob
#   $(-dot-cache-fnc-dir)            (fork)   inline, sets a variable
#   find in -dot-cache-fnc-dir       (2 fork) reuses the glob
#   zcompile of one joined word      (fails)  zcompile with an argv list; recompile when stale (-nt)
#   $SHELL -c "ls …"   (fork + exec zsh + ls) one glob
#   $(-dot-cache-create-file)        (fork)   [[ -e ]] check, then source
#   autoload in a loop                        one autoload call
#===============================================================================

function -azimuth-glob() {
  # Expand a glob pattern into $reply with zsh default options (no
  # numeric_glob_sort, sh_glob, or ksh_glob from the caller). This is a
  # separate function so `emulate -L` doesn't touch options set by files the
  # caller sources.
  # Usage: -azimuth-glob <pattern>     (pattern is taken as a glob)
  emulate -L zsh -o null_glob -o extended_glob
  reply=( ${~1} )
}

function -azimuth-fnc-files() {
  # Files and symlinks under a directory, recursive and including hidden
  # ones, without following symlinked directories. This is the same set as
  # `find dir \( -type f -o -type l \)`.
  emulate -L zsh -o null_glob -o extended_glob
  reply=( ${1}/**/*(D.,@) )
}

function -dot-cache-fnc-dir() {
  # Cache the contents of a zsh `functions` directory.
  #
  # Usage :
  #   $1 = Target Directory
  local target_dir="${1}" zwc="${1}.zwc" f
  local -a reply
  if ! test -d ${target_dir}; then return; fi
  -azimuth-fnc-files $target_dir
  if (( ! $#reply )); then printf "%s" ${target_dir}; return; fi
  # Like the baseline, compile only when the .zwc is missing, but pass the
  # files as an argv list so zcompile succeeds.
  [[ -f $zwc ]] || -azimuth-zwc-ensure $zwc $reply
  printf "%s" ${zwc}
}

function -azimuth-zwc-ensure() {
  # Compile $1 from the remaining files when it's missing or older than any
  # of them.
  local zwc=$1 f stale=0; shift
  if [[ -f $zwc ]]; then
    for f; do [[ $f -nt $zwc ]] && { stale=1; break }; done
  else
    stale=1
  fi
  (( stale )) || return 0
  rm -f -- $zwc
  zcompile -Uz -- $zwc "$@" 2>/dev/null
  return 0
}

function -dot-fpath-add() {
  # Add the directory, and any 1st level directories, to the fpath.
  #
  # Usage:
  #   1 - Directory to begin search. azimuth/functions azimuth/completions
  #   2 - Name of directory to load within the base directory
  local fpath_dir="${1}"
  local skipZwc="${2:="not"}"
  local fncPath
  local -a reply
  if ! test -d ${fpath_dir}; then return; fi
  -azimuth-fnc-files $fpath_dir
  if test "${skipZwc}" != "not" || (( ! $#reply )); then
    fncPath="${fpath_dir}"
  else
    fncPath="${fpath_dir}.zwc"
    -azimuth-zwc-ensure $fncPath $reply
  fi
  export fpath=(${fncPath} $fpath)
  (( $#reply )) && autoload -Uz -- $reply
}

function -dot-dir-glob-source() {
  # Sources all files matching argument, beginning with the root file and then
  # source all in 1st level subdirectory.
  #
  # Usage :
  #   $1 = The name of the file to find across directories.
  local _target_file=$1
  local base_dir=${2:=$DOTFILES_DIR}
  local the_file
  local -a reply
  -dot-file-source "${_target_file}"
  -azimuth-glob "${(b)base_dir}/*/${(b)_target_file}"
  for the_file in $reply; do
    -dot-file-source $the_file;
  done
}

function -dot-cache-read-file() {
  # Source a file from the cache.
  #
  # Usage :
  #   $1 = File name from cache directory.
  local fh="${DOT_CACHE_DIR}/${1}"
  [[ -e $fh ]] || -dot-cache-create-file "$1" >/dev/null
  source "${fh}"
}
