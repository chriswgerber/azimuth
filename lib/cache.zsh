#!/bin/zsh


function -dot-cache-create-file() {
  # Create or get the name of a file in the cache directory.
  #
  # Usage :
  #   $1 = Name of the file to read from the cache. Will create the file if it
  #        doesn't exist.
  local fh="${DOT_CACHE_DIR}/${1}"

  # Existing file: no process needed (this runs during startup).
  if test -e "${fh}"; then echo "${fh}"; return; fi

  if -dot-azimuth-has-bin; then
    DOT_CACHE_DIR="${DOT_CACHE_DIR}" "${AZIMUTH_BIN}" cache-create-file "$@"
  else
    -dot-cache-create-file-zsh "$@"
  fi
}


# zsh body of -dot-cache-create-file.
function -dot-cache-create-file-zsh() {
  local fh="${DOT_CACHE_DIR}/${1}"

  if test -e "${fh}"; then echo "${fh}"; return; fi

  mkdir -p "$(dirname ${fh})"
  touch "${fh}"
  echo "${fh}"
}


function -dot-cache-read-file() {
  # Source a file from the cache.
  #
  # Usage :
  #   $1 = File name from cache directory.

  local fh="${DOT_CACHE_DIR}/${1}"

  # Runs during startup: create the file only when missing, without the
  # `$(...)` subshell the baseline used for every call.
  test -e "${fh}" || -dot-cache-create-file "${1}" >/dev/null

  source "${fh}"
}


function -dot-cache-update-file() {
  # Update a file in the cache directory by overwriting the contents with the
  # output of the passed command.
  #
  # Usage :
  #   $1 = The name of the file to be updated.
  #   $2 = The command to be run to update the file.

  local fh=$(-dot-cache-create-file ${1})
  local cmmd="${2}"

  echo "Updating cached file ${fh}"

  (eval "${cmmd}") &>"${fh}"
}
