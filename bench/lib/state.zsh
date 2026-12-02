#!/bin/zsh
# Dump the shell state that -dot-main is responsible for, in a form that
# can be compared across variants.
#
# Sections: fpath, PATH, AZ_TRACE (order files were sourced in), functions
# (name, autoload or defined, and source file for autoloads), and the
# compinit completion table.
#
# Normalization:
#   - $AZ_STATE_LIB (the variant's install dir) becomes <AZ>, and
#     $DOTFILES_DIR becomes <DOT>.
#   - Library functions (-dot-*, -azimuth*) are left out: each variant
#     defines a different set of them, and the library API is tested
#     separately.
#
# Usage (inside the started shell): source state.zsh; az_state_dump

function az_state_dump() {
  emulate -L zsh
  zmodload zsh/parameter
  local lib=${AZ_STATE_LIB:-/nonexistent} dot=${DOTFILES_DIR:-/nonexistent}
  local -a lines
  local n v

  function _az_norm() {
    local s=$1
    s=${s//$lib/<AZ>}
    s=${s//$dot/<DOT>}
    print -r -- $s
  }

  print -r -- "## fpath"
  for v in $fpath; do _az_norm $v; done
  print -r -- "## path"
  for v in $path; do _az_norm $v; done
  print -r -- "## trace"
  for v in $AZ_TRACE; do print -r -- $v; done
  print -r -- "## functions"
  for n in ${(ok)functions}; do
    [[ $n == (-dot-*|-azimuth*|_az_norm|az_state_dump) ]] && continue
    if [[ ${functions[$n]} == *'builtin autoload -X'* ]]; then
      print -r -- "$n autoload $(_az_norm ${functions_source[$n]:-})"
    else
      print -r -- "$n defined"
    fi
  done
  print -r -- "## comps"
  (( ${+_comps} )) && for n in ${(ok)_comps}; do print -r -- "$n=${_comps[$n]}"; done
  unfunction _az_norm
}
