#!/bin/zsh
# Startup equivalence. Starting a shell with the implementation under test
# must give the same fpath, PATH, source order, functions, and completion
# table as the baseline (frozen pre-port main.zsh).
#
# AZ_TEST_REAL=1 also runs the comparison on clones of ~/.dotfiles.
setup_no_load=1
source ${AZ_REPO:-${${(%):-%x}:A:h:h:h}}/bench/lib/startup.zsh

function _variant_for_impl() {
  case $IMPL in
    zsh)      az_variant_build zsh $T/v-impl ;;
    zsh-opt)  az_variant_build zsh-opt $T/v-impl ;;
    fallback) local d=$(az_variant_build new $T/v-impl); rm -f $d/libexec/azimuth; print -r -- $d ;;
    rust)     az_variant_build new $T/v-impl ;;
  esac
}

function _compare_envs() {
  # Compare cold (first) and warm (second) startup state of two env dirs.
  local base=$1 impl=$2 run
  for run in cold warm; do
    az_env_state $base > $T/state-base-$run
    az_env_state $impl > $T/state-impl-$run
    [[ -s $T/state-base-$run ]] || fail "empty baseline state ($run)"
    assert_same_file $T/state-base-$run $T/state-impl-$run "startup state ($run)"
  done
}

function test_startup_matches_baseline_on_fixture() {
  zsh $AZ_REPO/bench/fixture/gen.zsh $T/fixture 6 3 >/dev/null
  az_env_new $T/e-base $(az_variant_build zsh $T/v-base) $T/fixture main
  az_env_new $T/e-impl $(_variant_for_impl) $T/fixture main
  _compare_envs $T/e-base $T/e-impl
  print -r -- "    source order: $(sed -n '/^## trace/,/^##/p' $T/state-impl-warm | grep -v '^##' | tr '\n' ' ')" >&2
  local trace=$(sed -n '/^## trace/,/^## functions/p' $T/state-impl-warm)
  assert_contains $'config.zsh\np01/config.zsh' "$trace" "root config first"
  assert_contains $'Zeta/config.zsh\npost-config.zsh\ninit.zsh\np01/init.zsh' "$trace" "config, post-config, then init"
}

function test_startup_matches_baseline_precompiled() {
  # Same comparison when every .zwc already exists (a long-lived machine).
  zsh $AZ_REPO/bench/fixture/gen.zsh $T/fixture 4 3 >/dev/null
  az_env_new $T/e-base $(az_variant_build zsh $T/v-base) $T/fixture main
  az_env_new $T/e-impl $(_variant_for_impl) $T/fixture main
  az_env_precompile $T/e-base
  az_env_precompile $T/e-impl
  _compare_envs $T/e-base $T/e-impl
}

function test_startup_matches_baseline_with_resolved_list() {
  # With a fresh init.resolved.zsh (no discovery), the state is unchanged.
  [[ $IMPL == (fallback|rust) ]] || return 0
  zsh $AZ_REPO/bench/fixture/gen.zsh $T/fixture 5 3 >/dev/null
  az_env_new $T/e-base $(az_variant_build zsh $T/v-base) $T/fixture main
  az_env_new $T/e-impl $(_variant_for_impl) $T/fixture main
  az_env_call $T/e-impl -dot-init-compile >/dev/null 2>&1
  # Compiling started one shell in e-impl (compdump, symlinks), so start the
  # baseline once too. Both "cold" and "warm" below are then later starts.
  az_env_run $T/e-base zsh -i -c exit >/dev/null 2>&1
  assert_file $T/e-impl/dotfiles/.azimuth/init.resolved.zsh
  az_env_run $T/e-impl zsh -fc 'source $AZ_LIB/main.zsh; -azimuth-resolved-fresh $AZIMUTH_RESOLVED_FILE' \
    || fail "list should be fresh"
  _compare_envs $T/e-base $T/e-impl
  # The list was used: no "run -dot-init-compile" hint during startup.
  assert_not_contains "run -dot-init-compile" "$(az_env_run $T/e-impl zsh -i -c exit 2>&1 >/dev/null)"
}

function test_startup_state_has_expected_shape() {
  zsh $AZ_REPO/bench/fixture/gen.zsh $T/fixture 2 2 >/dev/null
  az_env_new $T/e $(_variant_for_impl) $T/fixture main
  local s=$(az_env_state $T/e)
  assert_contains "<DOT>/p01/functions.zwc" "$s"
  assert_contains "<DOT>/p01/completions" "$s"
  assert_contains "<DOT>/p02/bin" "$s"
  assert_contains "p01_f1 autoload <DOT>/p01/functions/p01_f1" "$s"
  assert_contains "p01=_p01" "$s" "completion registered by compinit"
  assert_link $T/e/home/.config/p01/rc
}

function test_startup_matches_baseline_on_real_dotfiles() {
  [[ -n $AZ_TEST_REAL ]] || { print -u2 "    (set AZ_TEST_REAL=1 to run)"; return 0 }
  az_env_new_real $T/e-base $(az_variant_build zsh $T/v-base) || { fail "real env"; return }
  az_env_new_real $T/e-impl $(_variant_for_impl) || { fail "real env"; return }
  # Make sure each env loads the variant copy, not a git clone made by the
  # dotfiles' bootstrap_azimuth.
  local e
  for e in $T/e-base $T/e-impl; do
    assert_file $(az_env_lib $e)/main.zsh
    assert_missing $(az_env_lib $e)/.git "variant copy, not a clone"
  done
  cmp -s $(az_env_lib $T/e-base)/main.zsh $T/v-base/main.zsh || fail "e-base is not running the baseline"
  _compare_envs $T/e-base $T/e-impl
  for e in $T/e-base $T/e-impl; do
    assert_missing $(az_env_lib $e)/.git "no clone happened during startup"
  done
  grep -q '<AZ>/functions' $T/state-impl-warm || fail "state should reference the variant (<AZ>)"
  local n=$(grep -c . $T/state-impl-warm)
  print -r -- "    real dotfiles: $n state lines compared" >&2
}
