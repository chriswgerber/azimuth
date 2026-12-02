#!/bin/zsh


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

  if ! test -d ${fpath_dir}; then
    return
  fi

  # Runs during startup for every functions/completions directory, so it
  # uses builtins only: one glob instead of `find | tr`, and the .zwc is
  # compiled in-process (and recompiled when a file is newer than it).
  -azimuth-fnc-files "${fpath_dir}"

  if test "${skipZwc}" != "not" || (( ! $#reply )); then
    fncPath="${fpath_dir}"
  else
    fncPath="${fpath_dir}.zwc"
    -azimuth-zwc-ensure "${fncPath}" "${reply[@]}"
  fi

  export fpath=(${fncPath} $fpath)

  (( $#reply )) && autoload -Uz -- "${reply[@]}"
}


# Expand a glob pattern into $reply with zsh default options, so options
# the caller set (numeric_glob_sort, sh_glob, ...) don't change the result
# or its order. This is a separate function because `emulate -L` must not
# wrap code that sources user files.
# Usage: -azimuth-glob <pattern>
function -azimuth-glob() {
  emulate -L zsh -o null_glob -o extended_glob
  reply=( ${~1} )
}


# Files and symlinks under a directory, recursive and including hidden ones,
# without following symlinked directories: the same set as
# `find dir \( -type f -o -type l \)`. Result in $reply.
function -azimuth-fnc-files() {
  emulate -L zsh -o null_glob -o extended_glob
  reply=( ${1}/**/*(D.,@) )
}


# Compile $1 from the remaining arguments when it's missing or older than any
# of them.
function -azimuth-zwc-ensure() {
  local zwc=$1 f stale=0
  shift
  if [[ -f $zwc ]]; then
    for f; do [[ $f -nt $zwc ]] && { stale=1; break }; done
  else
    stale=1
  fi
  (( stale )) || return 0
  rm -f -- "${zwc}"
  zcompile -Uz -- "${zwc}" "$@"
  return 0
}


function -dot-fpath-recompile() {
  # Recompile ZSH functions and dirs for autoloading.
  #
  # Usage:
  #    $1 = Directory to recompile. Defaults to $DOTFILES_DIR.
  local _target_dir="${1:=${DOTFILES_DIR}}"

  if -dot-azimuth-has-bin; then
    AZIMUTH_ZSH="${commands[zsh]:-zsh}" "${AZIMUTH_BIN}" fpath-recompile "${_target_dir}"
  else
    -dot-fpath-recompile-zsh "${_target_dir}"
  fi
}


# zsh body of -dot-fpath-recompile. `set -v` is in a subshell here; the
# baseline left verbose mode on in the calling shell.
function -dot-fpath-recompile-zsh() {
  local _target_dir="${1:=${DOTFILES_DIR}}"
  local compile_command="autoload -U zrecompile; zrecompile {}"

  (
  set -v

  find "${_target_dir}" -type f -maxdepth 2 \
    \( -name "*config.zsh" -o -name "*init.zsh" \) \
    -exec echo "${compile_command}" \; | zsh -v

  find "${_target_dir}" -type d -maxdepth 2 \
    \( -name "functions" -o -name "completions" \) \
    -exec echo "${compile_command}" \; | zsh -v

  if test -d "${_target_dir}/.cache"; then
    find "${_target_dir}/.cache" -type f -depth 1 \
      -name "*.sh" \
      -exec echo "${compile_command}" \; | zsh -v
  fi

  find "${_target_dir}" -name "*.zwc.old" -print -delete
  )
}


function -dot-cache-fnc-dir() {
  # Cache the contents of a zsh `functions` directory.
  #
  # Usage :
  #   $1 = Target Directory
  #   $2 = Optional file name of the compiled functions.
  local target_dir="${1}"
  local zwc="${1}.zwc"
  local -a reply

  if ! test -d ${target_dir}; then
    return
  fi

  # Only compiling needs a process; the other cases are answered here.
  -azimuth-fnc-files "${target_dir}"
  if (( ! $#reply )); then printf "%s" ${target_dir}; return; fi
  if test -f ${zwc}; then printf "%s" ${zwc}; return; fi

  if -dot-azimuth-has-bin; then
    AZIMUTH_ZSH="${commands[zsh]:-zsh}" "${AZIMUTH_BIN}" cache-fnc-dir "${target_dir}"
  else
    -dot-cache-fnc-dir-zsh "${target_dir}"
  fi
}


# zsh body of -dot-cache-fnc-dir. The file list is passed to zcompile as
# separate words; the baseline joined it into one word, so the compile
# always failed.
function -dot-cache-fnc-dir-zsh() {
  local target_dir="${1}";
  local suffix=".zwc";
  local zwc="${target_dir}${suffix}";
  local -a reply

  if ! test -d ${target_dir}; then
    return
  fi

  -azimuth-fnc-files "${target_dir}"
  if (( ! $#reply )); then
    printf "%s" ${target_dir}
    return
  fi

  if ! test -f ${zwc}; then
    rm -f ${zwc}
    zcompile -Uz -- "${zwc}" "${reply[@]}"
  fi

  printf "%s" ${zwc}
}


function -dot-cache-fnc-clear() {
  # Delete all compiled ZSH functions.
  #
  # Usage :
  #   $1 = Target Directory to search
  local target_dir="${1:=${DOTFILES_DIR}}"

  if -dot-azimuth-has-bin; then
    ZSH_COMPDUMP="${ZSH_COMPDUMP}" "${AZIMUTH_BIN}" cache-fnc-clear "${target_dir}"
  else
    -dot-cache-fnc-clear-zsh "${target_dir}"
  fi
}


# zsh body of -dot-cache-fnc-clear.
function -dot-cache-fnc-clear-zsh() {
  local target_dir="${1:=${DOTFILES_DIR}}"
  local suffix=".zwc"
  local del_compdump="true"
  local fncfile

  for fncfile in $(find "$target_dir" -type f -name "*${suffix}" -print); do
    rm -f "${fncfile}" || true
  done

  if [[ "${del_compdump}" == "true" ]] ; then
    rm -f "${ZSH_COMPDUMP}" || true
  fi
}


function -dot-cache-repos-update() {
  # Update cache directory repositories

  local __cachedir="${DOT_CACHE_DIR:=${DOTFILES_DIR}/.cache}"
  local _ignored_plugins=(${DOT_UPGRADE_IGNORE})

  echo "Upgrading ${__cachedir}, ignoring ${_ignored_plugins}"

  -dot-dir-repos-upgrade "${__cachedir}" ${_ignored_plugins}
}


function -dot-fpath-completion-update() {
  # Upgrade a completion file.
  #
  # Usage :
  #   1 = Name of the command
  #   2+ = Additional args to pass
  #   Last = Path of completions directory

  # The binary can only run external commands. An alias, function, or
  # builtin of the same name (which zsh would call first) uses the zsh body.
  if -dot-azimuth-has-bin && (( ${+commands[$1]} )) \
     && (( ! ${+aliases[$1]} && ! ${+functions[$1]} && ! ${+builtins[$1]} )); then
    "${AZIMUTH_BIN}" fpath-completion-update "$@"
  else
    -dot-fpath-completion-update-zsh "$@"
  fi
}


# zsh body of -dot-fpath-completion-update.
function -dot-fpath-completion-update-zsh() {
  local commd="${1}";
  local dirr="${@[$#]}";
  local dir_out;
  local arggs;

  if test -z $(command -v "${commd}"); then
    printf "command not found: %s. Skipping\n" "${commd}" 1>&2;
    return 1;
  fi

  if test -d "${dirr}"; then
    dir_out=0;
    arggs=( ${@[@]:2:-1} );

    printf 'Upgrading completion\n\tCommand:\t%s\n\tArguments:\t%s\n\tDirectory:\t%s\n' \
      "${commd}" \
      "${arggs}" \
      "${dirr}/" 1>&2;
  else
    dir_out=1;
    arggs=( ${@[@]:2} );

    printf 'Upgrading completion\n\tCommand:\t%s\n\tArguments:\t%s\n' \
      "${commd}" \
      "${arggs}" 1>&2;
  fi

  (
    set -x
    if [[ "${dir_out}" -eq 0 ]]; then
      {
        mkdir -p "${dirr}" || true 1>&2;
        "${commd}" ${arggs[@]} &> "${dirr}/_${commd}";
      }
    else
      {
        "${commd}" ${arggs[@]}
      }
    fi
    set +x
  )
}
