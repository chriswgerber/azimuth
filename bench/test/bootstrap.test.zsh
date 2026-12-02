#!/bin/zsh
# Tests for -dot-azimuth-bootstrap and the .zshenv, .zprofile, .zshrc it prints.
source ${AZ_REPO:-${${(%):-%x}:A:h:h:h}}/bench/lib/startup.zsh

function skip_if() { [[ $IMPL == (zsh|zsh-opt) ]] }

local -a AZ_BOOT_FILES=(zshenv zprofile zshrc)

function test_bootstrap_rust_and_zsh_print_identical() {
  [[ $IMPL == rust ]] || return 0
  local f
  for f in $AZ_BOOT_FILES; do
    run -dot-azimuth-bootstrap $f --dotfiles "$T/dot files" --cache $T/cache
    assert_status 0 $rc
    cp $out_file $T/rust-$f
    AZIMUTH_IMPL=zsh run -dot-azimuth-bootstrap $f --dotfiles "$T/dot files" --cache $T/cache
    assert_status 0 $rc
    assert_same_file $out_file $T/rust-$f "$f bytes"
  done
}

function test_bootstrap_prints_values() {
  local f
  for f in $AZ_BOOT_FILES; do
    -dot-azimuth-bootstrap $f --dotfiles "$T/dot files" --cache $T/cache > $T/.$f || fail "$f failed"
    zsh -n $T/.$f || fail ".$f has a syntax error"
    assert_not_contains "{{" "$(<$T/.$f)"
  done
  assert_contains "export DOTFILES_DIR='$T/dot files'" "$(<$T/.zshenv)"
  assert_contains "export DOT_CACHE_DIR='$T/cache'" "$(<$T/.zshenv)"
  assert_contains "brew shellenv" "$(<$T/.zprofile)"
  assert_contains "source '$AZIMUTH_DIR'/main.zsh" "$(<$T/.zshrc)"
  # The redirected file is exactly the template output, ending in one newline.
  assert_eq "" "$(tail -c 1 $T/.zshrc | tr -d '\n')"
}

function test_bootstrap_defaults_from_env() {
  unset DOT_CACHE_DIR
  export DOTFILES_DIR=$T/dots
  run -dot-azimuth-bootstrap zshenv
  assert_status 0 $rc
  assert_contains "export DOTFILES_DIR='$T/dots'" "$out"
  assert_contains "export DOT_CACHE_DIR='$T/dots/.cache'" "$out"
  unset DOTFILES_DIR
  run -dot-azimuth-bootstrap zshenv
  assert_contains "export DOTFILES_DIR='$HOME/.dotfiles'" "$out"
}

function test_bootstrap_writes_nothing() {
  local -a before=( $HOME/.*(DN) $HOME/*(DN) )
  run -dot-azimuth-bootstrap zshrc
  assert_status 0 $rc
  local -a after=( $HOME/.*(DN) $HOME/*(DN) )
  assert_eq "${before[*]}" "${after[*]}" "HOME unchanged"
  assert_eq "" "$err"
}

function test_bootstrap_argument_errors() {
  local -a bad
  for bad in "" ".zshrc" "--force" "zshenv zshrc" "zshrc --out"; do
    run -dot-azimuth-bootstrap ${=bad}
    assert_status 2 $rc "args: '$bad'"
    assert_eq "" "$out" "no stdout for '$bad'"
    assert_contains "usage: -dot-azimuth-bootstrap zshenv|zprofile|zshrc" "$err" "usage for '$bad'"
  done
}

function test_bootstrap_missing_template() {
  mkdir -p $T/tmpl
  run -dot-azimuth-bootstrap zshenv --templates $T/tmpl
  assert_status 1 $rc
  assert_eq "" "$out"
  assert_contains "$T/tmpl/zshenv.tmpl: No such file or directory" "$err"
}

function _boot_env() {
  # A fixture env started through files printed by -dot-azimuth-bootstrap.
  local lib=$(az_variant_build new $T/v)
  [[ $IMPL == fallback ]] && rm -f $lib/libexec/azimuth
  zsh $AZ_REPO/bench/fixture/gen.zsh $T/fx 4 2 >/dev/null
  az_env_new $T/e $lib $T/fx bootstrap
}

function test_bootstrap_shell_matches_baseline() {
  _boot_env
  local f
  for f in $AZ_BOOT_FILES; do assert_file $T/e/home/.$f; done
  az_env_new $T/e-base $(az_variant_build zsh $T/v-base) $T/fx main
  local r
  for r in cold warm; do
    az_env_state $T/e-base > $T/s-base-$r
    az_env_state $T/e > $T/s-boot-$r
    assert_same_file $T/s-base-$r $T/s-boot-$r "state through bootstrap files ($r)"
  done
}

function test_bootstrap_non_interactive_shell_loads_nothing() {
  _boot_env
  local s=$(az_env_run $T/e zsh -c 'print -r -- "trace=${#AZ_TRACE} main=${+functions[-dot-main]} dot=$DOTFILES_DIR"')
  assert_eq "trace=0 main=0 dot=$T/e/dotfiles" "$s" "zsh -c reads only .zshenv (variables)"
}

function test_bootstrap_login_shell_runs_brew_shellenv() {
  mkdir -p $T/brew/bin
  print -r -- '#!/bin/sh
[ "$1" = shellenv ] && echo "export AZ_BREW_SHELLENV=1"' > $T/brew/bin/brew
  chmod +x $T/brew/bin/brew
  local lib=$(az_variant_build new $T/v)
  zsh $AZ_REPO/bench/fixture/gen.zsh $T/fx 1 1 >/dev/null
  AZ_ENV_EXTRA=(HOMEBREW_PREFIX=$T/brew)
  az_env_new $T/e $lib $T/fx bootstrap
  # tail -1: the first start also prints symlink messages from init.zsh files.
  assert_eq "v=1" "$(az_env_run $T/e zsh -l -i -c 'print -r -- v=$AZ_BREW_SHELLENV' 2>/dev/null | tail -1)" "login shell"
  assert_eq "v=" "$(az_env_run $T/e zsh -i -c 'print -r -- v=$AZ_BREW_SHELLENV' 2>/dev/null | tail -1)" "non-login shell skips .zprofile"
}

function test_bootstrap_new_machine_flow() {
  # Clean HOME: clone (here, a copy), source main.zsh, redirect each file, start.
  local lib=$(az_variant_build new $T/v)
  [[ $IMPL == fallback ]] && rm -f $lib/libexec/azimuth
  mkdir -p $T/newhome
  zsh $AZ_REPO/bench/fixture/gen.zsh $T/newhome/.dotfiles 2 1 >/dev/null
  env -i HOME=$T/newhome PATH=/usr/bin:/bin:/usr/sbin:/sbin TERM=xterm SHELL=/bin/zsh TMPDIR=$TMPDIR \
    zsh -fc "source $lib/main.zsh || exit 1
      -dot-azimuth-bootstrap zshenv > ~/.zshenv &&
      -dot-azimuth-bootstrap zprofile > ~/.zprofile &&
      -dot-azimuth-bootstrap zshrc > ~/.zshrc" > $T/boot.out 2>&1 || fail "bootstrap failed: $(<$T/boot.out)"
  local s=$(env -i HOME=$T/newhome PATH=/usr/bin:/bin:/usr/sbin:/sbin TERM=xterm SHELL=/bin/zsh TMPDIR=$TMPDIR \
    zsh -i -c 'print -r -- "main=${+functions[-dot-main]} trace=${#AZ_TRACE} p01=${+functions[p01_f1]}"' 2>/dev/null | tail -1)
  assert_eq "main=1 trace=9 p01=1" "$s" "working shell from a clean HOME"
}
