#!/bin/zsh
# Characterization tests for lib/cache.zsh.

function test_cache_create_file_creates_nested_file() {
  run -dot-cache-create-file a/b/c.sh
  assert_status 0 $rc
  assert_eq "$DOT_CACHE_DIR/a/b/c.sh" "$out"
  assert_file $DOT_CACHE_DIR/a/b/c.sh
}

function test_cache_create_file_keeps_existing_contents() {
  print -r -- "keep me" > $DOT_CACHE_DIR/x.sh
  run -dot-cache-create-file x.sh
  assert_eq "$DOT_CACHE_DIR/x.sh" "$out"
  assert_eq "keep me" "$(<$DOT_CACHE_DIR/x.sh)"
}

function test_cache_create_file_output_is_one_line() {
  run -dot-cache-create-file y.sh
  print -r -- "$DOT_CACHE_DIR/y.sh" > $T/expected
  assert_same_file $T/expected $out_file "exact stdout"
}

function test_cache_read_file_sources_into_shell() {
  print -r -- 'CACHED_VALUE=42' > $DOT_CACHE_DIR/v.sh
  -dot-cache-read-file v.sh
  assert_eq 42 "$CACHED_VALUE"
}

function test_cache_read_file_creates_missing_file() {
  -dot-cache-read-file new/missing.sh
  assert_file $DOT_CACHE_DIR/new/missing.sh
}

function test_cache_update_file_writes_stdout_and_stderr() {
  run -dot-cache-update-file out.sh 'print hello; print -u2 oops'
  assert_eq "Updating cached file $DOT_CACHE_DIR/out.sh" "$out"
  assert_eq $'hello\noops' "$(<$DOT_CACHE_DIR/out.sh)"
}

function test_cache_update_file_sees_shell_functions() {
  # The command is eval'd in a subshell of the caller, so the caller's
  # functions and unexported variables are visible. This is why
  # -dot-cache-update-file stays in zsh.
  local secret=unexported
  function _my_gen() { print "gen $secret" }
  run -dot-cache-update-file fn.sh '_my_gen'
  assert_eq "gen unexported" "$(<$DOT_CACHE_DIR/fn.sh)"
}
