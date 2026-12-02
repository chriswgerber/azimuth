#!/bin/zsh
# Per-call latency of azimuth functions, measured inside a shell that has
# already started.
#
# Each function runs N times in a loop with output discarded, and the mean is
# computed from $EPOCHREALTIME. Inputs are prepared under $AZ_ENV/percall.
# Stub git and brew go first on PATH, so the git, brew, and install
# functions never touch the network or the real Homebrew.
#
# Output: one JSON object per line: {"fn":..., "n":..., "mean_us":..., "case":...}
#
# Usage (inside the started shell): source percall.zsh; az_percall [scale]
#   scale multiplies the iteration counts (default 1).

zmodload zsh/datetime

function _az_pc_time() {
  # _az_pc_time <fn> <case> <n> cmd...
  # Local names are prefixed: library functions assign undeclared globals
  # such as `i`, and zsh's dynamic scoping would let them overwrite these.
  local _pc_fn=$1 _pc_case=$2 _pc_n=$3 _pc_i _pc_t0 _pc_t1; shift 3
  (( ${+functions[$1]} || ${+commands[$1]} )) || return 0
  _pc_t0=$EPOCHREALTIME
  for (( _pc_i = 0; _pc_i < _pc_n; _pc_i++ )); do "$@" >/dev/null 2>&1; done
  _pc_t1=$EPOCHREALTIME
  printf '{"fn":"%s","case":"%s","n":%d,"mean_us":%.1f}\n' $_pc_fn $_pc_case $_pc_n $(( (_pc_t1 - _pc_t0) * 1e6 / _pc_n ))
}

function az_percall() {
  local scale=${1:-1}
  # No job-control notices from functions that use `&` (dir-repos-upgrade).
  unsetopt monitor notify
  local P=$AZ_ENV/percall
  rm -rf -- $P && mkdir -p -- $P/repos/r1/.git $P/repos/r2/.git $P/fns $P/comps $P/bin
  source ${AZ_REPO}/bench/lib/sandbox.zsh 2>/dev/null
  az_stubs_write $P/stubbin
  export AZ_CALLS=/dev/null
  path=($P/stubbin $P/bin $path)

  # Inputs
  print -r -- 'PC_X=1' > $DOT_CACHE_DIR/percall.sh
  print -r -- 'PC_Y=1' > $DOTFILES_DIR/percall-src.zsh
  print -r -- 'print fn' > $P/fns/pc_fn
  print -r -- "#!/bin/sh
echo '#compdef pcgen'" > $P/bin/pcgen && chmod +x $P/bin/pcgen
  print -r -- 'brew "x"' > $P/Brewfile
  mkdir -p -- $DOTFILES_DIR/pcproj && print rc > $DOTFILES_DIR/pcproj/rc
  -dot-symlink-update pcproj/rc .pc-rc >/dev/null 2>&1          # create the link once
  # Build the .zwc directly. The baseline -dot-cache-fnc-dir can't (zcompile
  # word-splitting bug), and "compiled" should mean the .zwc exists.
  zcompile -Uz $P/fns.zwc $P/fns/*(.)
  local -a pc_fpath=($fpath) pc_path=($path)

  local n=$(( 200 * scale )) h=$(( 20 * scale ))

  # Hot path: functions called during startup
  _az_pc_time -dot-path-add                existing   $n -dot-path-add /pc/bin
  path=($pc_path)
  _az_pc_time -dot-fpath-add               compiled   $n -dot-fpath-add $P/fns
  _az_pc_time -dot-fpath-add               skip       $n -dot-fpath-add $P/comps skip
  fpath=($pc_fpath)
  _az_pc_time -dot-cache-fnc-dir           compiled   $n -dot-cache-fnc-dir $P/fns
  _az_pc_time -dot-file-source             dotfile    $n -dot-file-source percall-src.zsh
  _az_pc_time -dot-dir-glob-source         config     $h -dot-dir-glob-source percall-none.zsh
  _az_pc_time -dot-cache-create-file       existing   $n -dot-cache-create-file percall.sh
  _az_pc_time -dot-cache-read-file         existing   $n -dot-cache-read-file percall.sh
  _az_pc_time -dot-symlink-update          linked     $n -dot-symlink-update pcproj/rc .pc-rc
  # Dest is a regular file: no fast path, so the stub reaches the binary when
  # it's installed. It changes nothing (prints "already exists").
  print mine > $HOME/.pc-blocked
  _az_pc_time -dot-symlink-update          blocked    $h -dot-symlink-update pcproj/rc .pc-blocked
  _az_pc_time -dot-autoload-reload         all        $h -dot-autoload-reload
  _az_pc_time -dot-compinit-reload         all        $h -dot-compinit-reload

  # Interactive and maintenance commands
  _az_pc_time -dot-cache-update-file       print      $n -dot-cache-update-file percall-u.sh 'print hi'
  _az_pc_time -dot-fpath-completion-update external   $h -dot-fpath-completion-update pcgen zsh $P/comps
  _az_pc_time -dot-help-print-cmd          one        $h -dot-help-print-cmd -dot-path-add
  _az_pc_time -dot-help                    all        $h -dot-help
  _az_pc_time -dot-github-repo-install     existing   $h -dot-github-repo-install o/r1 $P/repos/r1
  _az_pc_time -dot-dir-repos-upgrade       two        $h -dot-dir-repos-upgrade $P/repos
  _az_pc_time -dot-brew-bundle-install     stub       $h -dot-brew-bundle-install $P/Brewfile
  _az_pc_time -dot-brew-bundle-dump        stub       $h -dot-brew-bundle-dump $P/Brewfile.dump
  _az_pc_time -dot-brew-upgrade            stub       $h -dot-brew-upgrade
  _az_pc_time -dot-cache-fnc-clear         empty      $h -dot-cache-fnc-clear $P/repos
  set +v   # -dot-fpath-recompile turns verbose on in the caller (baseline bug)
  _az_pc_time -dot-fpath-recompile         empty      $h -dot-fpath-recompile $P/repos
  set +v
  path=($pc_path)
}
