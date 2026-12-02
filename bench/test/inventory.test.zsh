#!/bin/zsh
# Tests for bench/inventory.zsh.
setup_no_load=1

function _inv_run() {
  zsh $AZ_REPO/bench/inventory.zsh $AZ_REPO/lib - 2>/dev/null
}

function test_inventory_excludes_every_deprecated_name() {
  local inv=$(_inv_run) n
  local -a deprecated=( ${(f)"$(grep -oE '^function -dot-[A-Za-z0-9-]+' $AZ_REPO/lib/deprecated.zsh | cut -d' ' -f2)"} )
  (( $#deprecated >= 25 )) || fail "expected 25+ names in deprecated.zsh, got $#deprecated"
  for n in $deprecated; do
    [[ $'\n'$inv$'\n' == *$'\n'$n$'\t'* ]] && fail "deprecated name in inventory: $n"
  done
}

function test_inventory_tags_every_function() {
  local inv=$(_inv_run) row
  local -a rows=( ${(f)inv} )
  (( $#rows > 25 )) || fail "too few rows: $#rows"
  for row in ${rows[2,-1]}; do
    local -a c=( ${(s:	:)row} )
    (( $#c == 4 )) || fail "bad row: $row"
    [[ $c[3] == (state|portable|fallback) ]] || fail "untagged kind: $row"
    [[ $c[4] == (yes|no) ]] || fail "untagged startup: $row"
  done
}

function test_inventory_marks_dot_main_startup_path() {
  local inv=$(_inv_run) n
  for n in -dot-main -dot-fpath-add -dot-cache-fnc-dir -dot-dir-glob-source -dot-file-source -dot-compinit-reload -dot-autoload-reload; do
    [[ $'\n'$inv == *$'\n'$n$'\t'*$'\t'yes* ]] || fail "$n should be startup=yes"
  done
}
