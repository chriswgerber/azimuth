#!/bin/zsh
# Rust and zsh parity for every ported command (IMPL=rust only).
#
# Each case resets a work dir, runs the command through the binary, takes a
# snapshot, resets again, runs it with AZIMUTH_IMPL=zsh (the -zsh bodies),
# and compares the two snapshots. A snapshot holds stdout, exit status,
# stub git/brew calls, and the work dir tree (types, link targets, file
# contents; .zwc files by the function list they contain).
#
# A shim in front of the binary logs every call, so the test fails if a
# stub quietly used the zsh body instead.

function skip_if() { [[ $IMPL != rust ]] }

function _shim() {
  # Point AZIMUTH_BIN at a logging wrapper around the real binary.
  local real=$AZ_LIB_DIR/libexec/azimuth
  [[ -x $real ]] || { fail "azimuth binary missing: $real"; return 1 }
  mkdir -p $T/shim
  print -r -- "#!/bin/sh
echo \"\$1\" >> $T/bin-calls.log
exec $real \"\$@\"" > $T/shim/azimuth
  chmod +x $T/shim/azimuth
  AZIMUTH_BIN=$T/shim/azimuth
  : > $T/bin-calls.log
}

function _snap() {
  # _snap <label>: snapshot the current results into $T/snap-<label>
  local s=$T/snap-$1 f
  {
    print -r -- "## rc $rc"
    # `stat` output (from -dot-symlink-update) includes the inode, which
    # differs because the work dir is recreated between runs.
    # Its timestamps differ too when the two runs straddle a second.
    print -r -- "## out"; sed -E -e 's/^([0-9]+) [0-9]+ (-|d|l)/\1 <inode> \2/' \
      -e 's/"[A-Z][a-z]{2} [ 0-9][0-9] [0-9:]{8} [0-9]{4}"/<time>/g' $out_file
    print -r -- "## calls"; sort $AZ_CALLS
    print -r -- "## tree"
    for f in $T/w/**/*(DN); do
      if [[ -L $f ]]; then print -r -- "L ${f#$T/w/} -> $(readlink $f)"
      elif [[ -d $f ]]; then print -r -- "D ${f#$T/w/}"
      elif [[ $f == *.zwc ]]; then print -r -- "Z ${f#$T/w/} $(zcompile -t $f 2>&1 | sed 1d | sort | tr '\n' ' ')"
      else print -r -- "F ${f#$T/w/} $(md5 -q $f)"; fi
    done
  } > $s
}

function _parity() {
  # _parity <setup_fn> cmd... : run cmd both ways and compare.
  local setup=$1; shift
  local -a cmd=("$@")
  rm -rf $T/w; mkdir -p $T/w; : > $AZ_CALLS; $setup
  local before=$(wc -l < $T/bin-calls.log)
  run "${cmd[@]}"; _snap rust
  local after=$(wc -l < $T/bin-calls.log)
  rm -rf $T/w; mkdir -p $T/w; : > $AZ_CALLS; $setup
  AZIMUTH_IMPL=zsh run "${cmd[@]}"; _snap zsh
  (( after > before )) || fail "$cmd[1] did not call the azimuth binary"
  assert_same_file $T/snap-zsh $T/snap-rust "$cmd[1] parity"
}

function _no_setup() { : }

function test_parity_cache_create_file() {
  _shim || return
  export DOT_CACHE_DIR=$T/w/cache
  _parity _no_setup -dot-cache-create-file a/b/c.sh
}

function _setup_fns() { mkdir -p $T/w/fns/sub; print 'print a' > $T/w/fns/fa; print 'print b' > $T/w/fns/sub/fb; mkdir -p $T/w/empty }

function test_parity_cache_fnc_dir() {
  _shim || return
  _parity _setup_fns -dot-cache-fnc-dir $T/w/fns
}

function _setup_clear() {
  mkdir -p $T/w/a/b; touch $T/w/x.zwc $T/w/a/b/y.zwc $T/w/a/keep.zsh $T/w/dump
  ln -s $T/w/a/keep.zsh $T/w/link.zwc
}

function test_parity_cache_fnc_clear() {
  _shim || return
  export ZSH_COMPDUMP=$T/w/dump
  _parity _setup_clear -dot-cache-fnc-clear $T/w
}

function _setup_recompile() {
  mkdir -p $T/w/p/functions $T/w/.cache
  print 'X=1' > $T/w/p/config.zsh
  print 'print f' > $T/w/p/functions/f
  print 'Y=1' > $T/w/.cache/c.sh
  zcompile $T/w/p/config.zsh
  zcompile -Uz $T/w/p/functions.zwc $T/w/p/functions/f
  touch -t 200001010000 $T/w/p/config.zsh.zwc $T/w/p/functions.zwc
  touch $T/w/old.zwc.old $T/w/p/two.zwc.old
}

function test_parity_fpath_recompile() {
  _shim || return
  _parity _setup_recompile -dot-fpath-recompile $T/w
}

function _setup_gen() {
  mkdir -p $T/w/comps $T/w/bin
  print -r -- '#!/bin/sh
echo "#compdef gen args:$*"; echo err >&2' > $T/w/bin/gen && chmod +x $T/w/bin/gen
}

function test_parity_completion_update() {
  _shim || return
  path=($T/w/bin $path)
  _setup_gen; rehash
  _parity _setup_gen -dot-fpath-completion-update gen completion "" zsh $T/w/comps
  _parity _setup_gen -dot-fpath-completion-update gen completion zsh
  _parity _setup_gen -dot-fpath-completion-update gen completion $T/w/missing
}

function test_parity_completion_update_unknown_uses_zsh_message() {
  _shim || return
  # Not an external command, so the stub uses the zsh body (no binary call).
  run -dot-fpath-completion-update no-such-cmd zsh $T
  assert_status 1 $rc
  assert_contains "command not found: no-such-cmd. Skipping" "$err"
}

function _setup_links() {
  mkdir -p $T/w/dot/p $T/w/home
  print rc > $T/w/dot/p/rc
  print mine > $T/w/home/.exists
}

function test_parity_symlink_update() {
  _shim || return
  export DOTFILES_DIR=$T/w/dot HOME=$T/w/home
  _parity _setup_links -dot-symlink-update p/rc .config/p/rc
  _parity _setup_links -dot-symlink-update p/rc .exists
  _parity _setup_links -dot-symlink-update p/missing .missing
}

function test_parity_help_print_cmd() {
  _shim || return
  local n
  for n in -dot-main -dot-help -dot-fpath-add -dot-omz-load-plugin -dot-path-add -dot-nonexistent; do
    _parity _no_setup -dot-help-print-cmd $n $AZ_LIB_DIR/main.zsh
  done
}

function test_parity_help_all_and_one() {
  _shim || return
  autoload -U +X bashcompinit && bashcompinit
  _parity _no_setup -dot-help
  local lines=$(grep -c '()$' $T/snap-rust)
  (( lines > 30 )) || fail "help listed only $lines commands"
  _parity _no_setup -dot-help -dot-main
}

function _setup_repos() { mkdir -p $T/w/r/a/.git $T/w/r/b/.git $T/w/r/c/.git $T/w/r/'""' }

function test_parity_dir_repos_upgrade() {
  _shim || return
  # Parallel output order varies, so stdout is compared sorted.
  local mode
  for mode in rust zsh; do
    rm -rf $T/w; mkdir -p $T/w; : > $AZ_CALLS; _setup_repos
    if [[ $mode == zsh ]]; then AZIMUTH_IMPL=zsh run -dot-dir-repos-upgrade $T/w/r b
    else run -dot-dir-repos-upgrade $T/w/r b; fi
    { print "rc $rc"; sort $out_file; sort $AZ_CALLS } > $T/repos-$mode
  done
  assert_same_file $T/repos-zsh $T/repos-rust "dir-repos-upgrade parity"
  grep -q 'dir-repos-upgrade' $T/bin-calls.log || fail "binary not called"
  assert_not_contains "/b pull" "$(<$T/repos-rust)"
}

function test_parity_github_repo_install() {
  _shim || return
  _parity _no_setup -dot-github-repo-install owner/proj $T/w/proj
  _parity _no_setup -dot-github-repo-install owner/proj $T/w/proj HTTPS
  function _setup_existing() { mkdir -p $T/w/done/.git }
  _parity _setup_existing -dot-github-repo-install owner/done $T/w/done
  function _setup_junk() { mkdir -p $T/w/junk; touch $T/w/junk/leftover }
  _parity _setup_junk -dot-github-repo-install owner/junk $T/w/junk
}

function _setup_brew() { print 'brew "x"' > $T/w/Brewfile }

function test_parity_brew() {
  _shim || return
  export BREW_CLEANUP_PRUNE_DAYS=9
  _parity _setup_brew -dot-brew-bundle-install $T/w/Brewfile
  _parity _setup_brew -dot-brew-bundle-install $T/w/missing
  _parity _setup_brew -dot-brew-bundle-dump $T/w/Dump
  _parity _setup_brew -dot-brew-upgrade
  export ZSH_DEBUG=1 BREW_FILE=$T/w/Brewfile
  _parity _setup_brew -dot-brew-upgrade
}

function test_parity_fpath_recompile_does_not_leak_verbose() {
  _shim || return
  mkdir -p $T/w
  -dot-fpath-recompile $T/w >/dev/null 2>&1
  [[ -o verbose ]] && fail "verbose left on (rust)"
  AZIMUTH_IMPL=zsh -dot-fpath-recompile $T/w >/dev/null 2>&1
  [[ -o verbose ]] && fail "verbose left on (zsh fallback)"
  return 0
}
