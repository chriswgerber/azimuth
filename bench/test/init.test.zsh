#!/bin/zsh
# Tests for init.zsh (Task 9) and -dot-init-compile (Task 10).
setup_no_load=1
source ${AZ_REPO:-${${(%):-%x}:A:h:h:h}}/bench/lib/startup.zsh

function skip_if() { [[ $IMPL == (zsh|zsh-opt) ]] }

function test_init_zsh_is_current() {
  [[ -x $AZ_REPO/libexec/azimuth ]] || { print -u2 "    (needs make rust)"; return 0 }
  $AZ_REPO/libexec/azimuth gen init --template $AZ_REPO/templates/init.zsh.tmpl > $T/init.zsh
  assert_same_file $AZ_REPO/init.zsh $T/init.zsh "committed init.zsh matches the generator"
  zsh -n $AZ_REPO/init.zsh || fail "init.zsh has a syntax error"
}

function test_init_zsh_has_no_machine_paths() {
  local s=$(<$AZ_REPO/init.zsh)
  assert_not_contains "/Users/" "$s"
  assert_not_contains "$AZ_REPO" "$s"
}

function _fixture() {
  zsh $AZ_REPO/bench/fixture/gen.zsh $DOTFILES_DIR 3 2 >/dev/null
  mkdir -p "$DOTFILES_DIR/it's" && print 'AZ_TRACE+=(quote)' > "$DOTFILES_DIR/it's/config.zsh"
  mkdir -p $DOTFILES_DIR/.hidden && print 'AZ_TRACE+=(hidden)' > $DOTFILES_DIR/.hidden/config.zsh
}

function test_init_compile_rust_and_zsh_identical() {
  [[ $IMPL == rust ]] || return 0
  az_load_impl
  _fixture
  export AZIMUTH_RESOLVED_FILE=$T/rust.zsh
  run -dot-init-compile
  assert_status 0 $rc
  AZIMUTH_IMPL=zsh AZIMUTH_RESOLVED_FILE=$T/zsh.zsh run -dot-init-compile
  assert_status 0 $rc
  assert_same_file $T/zsh.zsh $T/rust.zsh "resolved list bytes"
  assert_file $T/rust.zsh.zwc
  assert_file $T/zsh.zsh.zwc
}

function test_init_compile_content() {
  az_load_impl
  _fixture
  -dot-init-compile >/dev/null 2>&1
  local f=$DOTFILES_DIR/.azimuth/init.resolved.zsh
  assert_file $f
  local s=$(<$f)
  assert_contains "[[ \"\${DOTFILES_DIR}\" == '$DOTFILES_DIR' ]] || return 2" "$s"
  assert_contains $'-dot-file-source "config.zsh"\n'"-dot-file-source '$DOTFILES_DIR/it'\\''s/config.zsh'" "$s" "quoted, collation order"
  assert_not_contains ".hidden" "$s"
  assert_contains $'-dot-file-source "post-init.zsh"\n\n-dot-compinit-reload' "$s"
  zsh -n $f || fail "resolved list has a syntax error"
}

function test_init_compile_freshness() {
  az_load_impl
  _fixture
  local f=$DOTFILES_DIR/.azimuth/init.resolved.zsh
  -azimuth-resolved-fresh $f && fail "missing list should be stale"
  -dot-init-compile >/dev/null 2>&1
  -azimuth-resolved-fresh $f || fail "fresh after compile"
  mkdir -p $DOTFILES_DIR/newproj && print '' > $DOTFILES_DIR/newproj/config.zsh
  -azimuth-resolved-fresh $f && fail "stale after adding a project"
  -dot-init-compile >/dev/null 2>&1
  -azimuth-resolved-fresh $f || fail "fresh after recompile"
  print '' > $DOTFILES_DIR/p01/extra.zsh
  -azimuth-resolved-fresh $f && fail "stale after adding a file in a project dir"
  -dot-init-compile >/dev/null 2>&1
  print 'edit' >> $DOTFILES_DIR/p01/config.zsh
  -azimuth-resolved-fresh $f || fail "editing a file in place keeps the list fresh"
}

function test_init_compile_bad_dotfiles_dir() {
  az_load_impl
  DOTFILES_DIR=$T/nope run -dot-init-compile
  assert_status 1 $rc
  assert_contains "DOTFILES_DIR is not a directory" "$err"
}

function _start() {
  # Start a shell in a fixture env; print stderr, and the trace to $T/trace.
  az_env_run $T/e zsh -i -c "print -rl -- \$AZ_TRACE > ${(q)T}/trace" 2>&1 >/dev/null
}

function test_init_hint_only_when_stale() {
  local lib=$(az_variant_build new $T/v)
  [[ $IMPL == fallback ]] && rm -f $lib/libexec/azimuth
  zsh $AZ_REPO/bench/fixture/gen.zsh $T/fx 3 2 >/dev/null
  az_env_new $T/e $lib $T/fx main
  assert_contains "run -dot-init-compile" "$(_start)" "hint without a list"
  az_env_call $T/e -dot-init-compile >/dev/null 2>&1
  assert_not_contains "run -dot-init-compile" "$(_start)" "no hint with a fresh list"
  mkdir -p $T/e/dotfiles/added
  assert_contains "run -dot-init-compile" "$(_start)" "hint when stale"
  AZ_ENV_EXTRA=(AZIMUTH_NO_HINT=1)
  assert_not_contains "run -dot-init-compile" "$(_start)" "AZIMUTH_NO_HINT hides it"
}

function test_init_list_for_other_dir_falls_back_once() {
  # A list written for another DOTFILES_DIR returns early, and discovery
  # sources each file exactly once.
  local lib=$(az_variant_build new $T/v)
  [[ $IMPL == fallback ]] && rm -f $lib/libexec/azimuth
  zsh $AZ_REPO/bench/fixture/gen.zsh $T/fx 3 2 >/dev/null
  az_env_new $T/e $lib $T/fx main
  az_env_call $T/e -dot-init-compile >/dev/null 2>&1
  local f=$T/e/dotfiles/.azimuth/init.resolved.zsh
  sed -i '' "s|== '$T/e/dotfiles'|== '/other/dotfiles'|" $f
  rm -f $f.zwc
  touch $f
  _start >/dev/null
  local -a tr=( ${(f)"$(<$T/trace)"} )
  assert_eq $#tr ${#${(u)tr}} "no file sourced twice"
  assert_contains "p01/config.zsh" "$tr"
}
