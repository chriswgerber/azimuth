#!/bin/zsh
# Characterization tests for lib/azimuth.zsh (help, profiling, update).

function _help_src() {
  print -r -- 'function -dot-x() {
  # Line one.
  #   indented \t tab
  :
}

function -dot-x-more() {
  # More.
}' > $T/src.zsh
}

function test_help_print_cmd_exact_output() {
  _help_src
  run -dot-help-print-cmd -dot-x $T/src.zsh
  # The name matches as a substring, so -dot-x-more's block is printed too.
  # awk prints "\t" literally.
  printf '%s\n' '-dot-x()' '' '       Line one.' '         indented \t tab' '       More.' '' > $T/expected
  assert_same_file $T/expected $out_file
}

function test_help_print_cmd_defaults_to_own_source() {
  run -dot-help-print-cmd -dot-path-add
  assert_contains $'-dot-path-add()\n\n' "$out"
  assert_contains "A stupid function that adds a new Path" "$out"
}

function test_help_lists_commands_without_deprecated() {
  autoload -U +X bashcompinit && bashcompinit
  run -dot-help
  assert_eq "Available Commands:" "${${(f)out}[1]}"
  assert_contains $'-dot-main()\n\n       Load the framework.' "$out"
  assert_contains "-dot-symlink-update()" "$out"
  assert_not_contains "@DEPRECATED" "$out"
  assert_not_contains "-dot-add-path()" "$out" "deprecated wrapper hidden"
}

function test_help_single_command_prints_blank_line() {
  # Known bug, kept: with a command argument the filter pattern becomes
  # `**`, which matches every block, so nothing but the leading blank line
  # is printed.
  autoload -U +X bashcompinit && bashcompinit
  run -dot-help -dot-main
  printf '\n' > $T/expected
  assert_same_file $T/expected $out_file
}

function test_zprofile_run_requires_zprof() {
  run -dot-zprofile-run
  assert_contains 'error: Call `zmodload zsh/zprof`' "$out"
}

function test_azimuth_update_runs_every_step() {
  # Stub git and brew only. The release URL points nowhere, so the binary
  # step fails safely (rust mode) instead of using the network.
  zsh $AZ_REPO/bench/fixture/gen.zsh $DOTFILES_DIR 2 1 >/dev/null
  mkdir -p $DOT_CACHE_DIR/somerepo/.git
  export AZIMUTH_RELEASE_URL=file://$T/no-release BREW_CLEANUP_PRUNE_DAYS=3
  run -dot-azimuth-update
  set +v
  local -a steps=(-dot-brew-upgrade -dot-zsh-plugins-upgrade -dot-dir-projects-upgrade
    -dot-cache-repos-update -dot-fpath-recompile)
  [[ $IMPL == (fallback|rust) ]] && steps+=(-dot-init-compile)
  local s last=0 pos
  for s in $steps; do
    pos=${out[(i)+== Exec: $s]}
    (( pos <= $#out )) || { fail "step not run: $s"; continue }
    (( pos > last )) || fail "step out of order: $s"
    last=$pos
  done
  local calls=$(<$AZ_CALLS)
  assert_contains "brew update --force" "$calls"
  assert_contains "brew cleanup --verbose --prune=3" "$calls"
  assert_contains "git -C $DOT_CACHE_DIR/somerepo pull origin master" "$calls"
  if [[ $IMPL == (fallback|rust) ]]; then
    assert_file $DOTFILES_DIR/.azimuth/init.resolved.zsh
    if [[ $IMPL == rust ]]; then
      assert_contains "+== Exec: -dot-azimuth-bin-install" "$out" "binary installed, so it's upgraded"
      assert_file $AZ_LIB_DIR/libexec/azimuth "failed download keeps the binary"
    else
      assert_not_contains "-dot-azimuth-bin-install" "$out" "no binary, no download"
    fi
  fi
}
