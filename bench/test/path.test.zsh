#!/bin/zsh
# Characterization tests for lib/path.zsh. These functions stay in zsh in
# every implementation.

function test_path_add_prepends() {
  local before=$PATH
  -dot-path-add /opt/x/bin
  assert_eq "/opt/x/bin:$before" "$PATH"
}

function test_path_add_allows_duplicates() {
  -dot-path-add /opt/x/bin
  -dot-path-add /opt/x/bin
  assert_eq "/opt/x/bin:/opt/x/bin:" "${PATH[1,22]}"
}

function test_autoload_reload_marks_executables_only() {
  mkdir -p $T/fp
  print 'print exe' > $T/fp/exe_fn && chmod +x $T/fp/exe_fn
  print 'print plain' > $T/fp/plain_fn
  fpath=($T/fp $fpath)
  -dot-autoload-reload
  (( ${+functions[exe_fn]} )) || fail "exe_fn should be autoloaded"
  (( ! ${+functions[plain_fn]} )) || fail "plain_fn (not executable) should not be autoloaded"
}

function test_compinit_reload_writes_compdump() {
  mkdir -p $T/comp && print -r -- '#compdef zzfake
_message hi' > $T/comp/_zzfake && chmod +x $T/comp/_zzfake
  fpath=($T/comp $fpath)
  run -dot-compinit-reload
  assert_status 0 $rc
  assert_file $ZSH_COMPDUMP
  assert_eq _zzfake "${_comps[zzfake]}"
  (( ${+functions[compgen]} )) || fail "bashcompinit should define compgen"
}
