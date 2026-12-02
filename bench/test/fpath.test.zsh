#!/bin/zsh
# Characterization tests for lib/fpath.zsh.

function _mk_fns() {
  # _mk_fns dir name... : one autoloadable function per name.
  local d=$1 n
  mkdir -p $d
  for n in ${@:2}; do mkdir -p $d/${n:h}; print -r -- "print -r -- ${n:t}" > $d/$n; done
}

function _autoload_src() {
  # Print "autoload <source>" if $1 is an autoload marker, else its state.
  zmodload zsh/parameter
  if (( ! ${+functions[$1]} )); then print missing
  elif [[ ${functions[$1]} == *'builtin autoload -X'* ]]; then print -r -- "autoload ${functions_source[$1]}"
  else print defined; fi
}

function _expect_zwc() {
  # Known difference: the baseline passes the file list to zcompile as a
  # single word, so the compile always fails and the .zwc is removed. The
  # fallback and rust implementations pass an argv list, so the file exists.
  if [[ $IMPL == zsh ]]; then assert_missing $1 "baseline zcompile bug"
  else assert_file $1; fi
}

function test_fpath_add_compiles_and_prepends_zwc() {
  _mk_fns $T/lib/functions fa fb sub/fc .hidden
  local before=$#fpath
  run -dot-fpath-add $T/lib/functions
  assert_status 0 $rc
  assert_eq $T/lib/functions.zwc "$fpath[1]"
  assert_eq $(( before + 1 )) $#fpath
  _expect_zwc $T/lib/functions.zwc
  assert_eq "autoload $T/lib/functions/fa" "$(_autoload_src fa)"
  assert_eq "autoload $T/lib/functions/sub/fc" "$(_autoload_src fc)" "find recurses into subdirectories"
  assert_eq "autoload $T/lib/functions/.hidden" "$(_autoload_src .hidden)" "hidden files are autoloaded"
  assert_eq fa "$(fa)"
}

function test_fpath_add_skip_adds_dir_without_zwc() {
  _mk_fns $T/lib/completions _fa
  run -dot-fpath-add $T/lib/completions skip
  assert_eq $T/lib/completions "$fpath[1]"
  assert_missing $T/lib/completions.zwc
  assert_eq "autoload $T/lib/completions/_fa" "$(_autoload_src _fa)"
}

function test_fpath_add_missing_dir_is_noop() {
  local before="$fpath"
  run -dot-fpath-add $T/nope
  assert_status 0 $rc
  assert_eq "$before" "$fpath"
}

function test_fpath_add_empty_dir_adds_dir() {
  mkdir -p $T/empty
  -dot-fpath-add $T/empty
  assert_eq $T/empty "$fpath[1]"
  assert_missing $T/empty.zwc
}

function test_fpath_add_exports_fpath() {
  _mk_fns $T/lib/functions fa
  -dot-fpath-add $T/lib/functions
  [[ ${(t)fpath} == *export* ]] || fail "fpath should be exported, is ${(t)fpath}"
}

function test_cache_fnc_dir_baseline_compile_fails() {
  [[ $IMPL == zsh ]] || return 0
  _mk_fns $T/d fx fy
  run -dot-cache-fnc-dir $T/d
  assert_eq $T/d.zwc "$out" "prints the .zwc path even though compiling failed"
  assert_contains "can't open file" "$err"
  assert_missing $T/d.zwc
}

function test_cache_fnc_dir_compiles_once() {
  [[ $IMPL == zsh ]] && return 0   # see test_cache_fnc_dir_baseline_compile_fails
  _mk_fns $T/d fx fy
  run -dot-cache-fnc-dir $T/d
  assert_eq $T/d.zwc "$out"
  assert_file $T/d.zwc
  local listing=$(zcompile -t $T/d.zwc)
  assert_contains fx "$listing"
  assert_contains fy "$listing"
  # A second call doesn't recompile, even if a source is newer.
  local m1=$(stat -f %m $T/d.zwc)
  sleep 1; print -r -- 'print new' > $T/d/fx
  run -dot-cache-fnc-dir $T/d
  assert_eq $T/d.zwc "$out"
  assert_eq $m1 "$(stat -f %m $T/d.zwc)" "existing zwc is not recompiled"
}

function test_cache_fnc_dir_empty_and_missing() {
  mkdir -p $T/empty
  run -dot-cache-fnc-dir $T/empty
  assert_eq $T/empty "$out"
  run -dot-cache-fnc-dir $T/missing
  assert_eq "" "$out"
  assert_status 0 $rc
}

function test_cache_fnc_dir_counts_symlinks() {
  mkdir -p $T/l && ln -s /etc/hosts $T/l/hosts
  run -dot-cache-fnc-dir $T/l
  assert_eq $T/l.zwc "$out"
}

function test_cache_fnc_clear_removes_zwc_and_compdump() {
  mkdir -p $DOTFILES_DIR/a/b
  touch $DOTFILES_DIR/x.zwc $DOTFILES_DIR/a/b/y.zwc $DOTFILES_DIR/a/keep.zsh $ZSH_COMPDUMP
  run -dot-cache-fnc-clear
  assert_status 0 $rc
  assert_missing $DOTFILES_DIR/x.zwc
  assert_missing $DOTFILES_DIR/a/b/y.zwc
  assert_missing $ZSH_COMPDUMP
  assert_file $DOTFILES_DIR/a/keep.zsh
}

function test_cache_fnc_clear_target_dir_arg() {
  mkdir -p $T/other && touch $T/other/z.zwc $DOTFILES_DIR/keep.zwc
  -dot-cache-fnc-clear $T/other
  assert_missing $T/other/z.zwc
  assert_file $DOTFILES_DIR/keep.zwc
}

function test_fpath_recompile_refreshes_stale_and_prunes_old() {
  mkdir -p $DOTFILES_DIR/p
  print -r -- 'X=1' > $DOTFILES_DIR/p/config.zsh
  print -r -- 'X=2' > $DOTFILES_DIR/init.zsh
  zcompile $DOTFILES_DIR/p/config.zsh
  touch $DOTFILES_DIR/stray.zwc.old
  local m1=$(stat -f %m $DOTFILES_DIR/p/config.zsh.zwc)
  sleep 1; print -r -- 'X=3' > $DOTFILES_DIR/p/config.zsh
  run -dot-fpath-recompile
  set +v
  assert_ne_mtime=$(stat -f %m $DOTFILES_DIR/p/config.zsh.zwc)
  (( assert_ne_mtime > m1 )) || fail "stale config.zsh.zwc should be recompiled"
  assert_missing $DOTFILES_DIR/stray.zwc.old
  assert_missing $DOTFILES_DIR/p/config.zsh.zwc.old
  assert_contains "$DOTFILES_DIR/stray.zwc.old" "$out"
}

function test_fpath_recompile_skips_uncompiled() {
  print -r -- 'X=2' > $DOTFILES_DIR/init.zsh
  -dot-fpath-recompile >/dev/null 2>&1
  set +v
  assert_missing $DOTFILES_DIR/init.zsh.zwc "zrecompile only refreshes existing .zwc files"
}

function _mk_cmd() {
  # Fake completion generator on PATH: prints its args.
  mkdir -p $T/bin
  print -r -- '#!/bin/sh
echo "#compdef $(basename $0) args:$*"' > $T/bin/$1
  chmod +x $T/bin/$1
  path=($T/bin $path)
}

function test_completion_update_writes_into_dir() {
  _mk_cmd gen1
  mkdir -p $T/comps
  run -dot-fpath-completion-update gen1 completion zsh $T/comps
  assert_status 0 $rc
  assert_eq "#compdef gen1 args:completion zsh" "$(<$T/comps/_gen1)" "no trace line for external commands"
  assert_eq "" "$out"
  assert_contains "Directory:	$T/comps/" "$err"
}

function test_completion_update_without_dir_prints() {
  _mk_cmd gen2
  run -dot-fpath-completion-update gen2 completion zsh
  assert_eq "#compdef gen2 args:completion zsh" "$out"
}

function test_completion_update_missing_dir_is_passed_as_arg() {
  _mk_cmd gen3
  run -dot-fpath-completion-update gen3 completion $T/not-a-dir
  assert_eq "#compdef gen3 args:completion $T/not-a-dir" "$out"
}

function test_completion_update_unknown_command() {
  run -dot-fpath-completion-update no-such-cmd completion $T
  assert_status 1 $rc
  assert_contains "command not found: no-such-cmd. Skipping" "$err"
}

function test_completion_update_failed_command_still_succeeds() {
  mkdir -p $T/bin && print -r -- '#!/bin/sh
echo partial; exit 3' > $T/bin/bad && chmod +x $T/bin/bad && path=($T/bin $path)
  mkdir -p $T/comps
  run -dot-fpath-completion-update bad zsh $T/comps
  assert_status 0 $rc
  assert_eq partial "$(<$T/comps/_bad)"
}

function test_completion_update_shell_function() {
  # A shell function as the generator works, because zsh calls it directly.
  function myfn() { print "from fn $*" }
  mkdir -p $T/comps
  run -dot-fpath-completion-update myfn zsh $T/comps
  # The `set -x` trace of the function body is captured by `&>` into the
  # file. External commands don't get a trace line.
  local -a lines=( ${(f)"$(<$T/comps/_myfn)"} )
  assert_eq "from fn zsh" "$lines[-1]"
  assert_contains "+myfn" "$lines[1]"
}
