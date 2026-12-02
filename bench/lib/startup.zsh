#!/bin/zsh
# Helpers that start real interactive shells for a variant. The
# equivalence test and the benchmarks both use them.
#
# An "env dir" is one variant run with its own HOME, ZDOTDIR, dotfiles copy,
# and cache, so variants never share compdumps, .zwc files, or symlinks.
#
# Env kinds:
#   synth  a fixture (bench/fixture/gen.zsh) started by a .zshrc that sources
#          the variant's main.zsh and calls -dot-main, or by files printed
#          by -dot-azimuth-bootstrap.
#   real   APFS clones of ~/.dotfiles and ~/Library/Caches/$AZ_REAL_CACHE_NAME,
#          with the variant installed as the cache's azimuth checkout. Starts
#          through a copy of the user's ~/.zshrc. Writes stay inside the clone.
#
# Machine-specific settings go in bench/local.zsh (gitignored), for example:
#   AZ_REAL_HOME_ITEMS=(.config .local/share)   # HOME paths to clone

AZ_REPO=${AZ_REPO:-${${(%):-%x}:A:h:h:h}}
[[ -r $AZ_REPO/bench/local.zsh ]] && source $AZ_REPO/bench/local.zsh
: ${AZ_REAL_CACHE_NAME:=com.chriswgerber.dotfiles}
# HOME paths cloned into real envs, so startup files that check for them take
# the same branches as on the real machine.
(( ${+AZ_REAL_HOME_ITEMS} )) || AZ_REAL_HOME_ITEMS=(.config)
# The user's real home, from the user database. Tests replace $HOME with a
# sandbox.
AZ_REAL_HOME=${AZ_REAL_HOME:-$(dscl . -read /Users/${USER:-$(id -un)} NFSHomeDirectory 2>/dev/null | awk '{print $2}')}

# System PATH for a login shell, from /etc/paths and /etc/paths.d only.
# With an empty environment, path_helper doesn't append the caller's PATH.
AZ_SYS_PATH="$(env -i /usr/libexec/path_helper -s | sed -E 's/^PATH="([^"]*)".*/\1/;q')"

function az_env_new() {
  # Create a synth env dir.
  # Usage: az_env_new <env_dir> <variant_dir> <fixture_src> [main|bootstrap]
  local env=$1 lib=$2 fixture=$3 mode=${4:-main}
  rm -rf -- $env && mkdir -p -- $env/home $env/cache
  print -r -- synth > $env/.kind
  print -r -- $lib > $env/.lib
  # APFS clone when available, so large fixtures copy instantly.
  cp -cR $fixture $env/dotfiles 2>/dev/null || cp -R $fixture $env/dotfiles
  case $mode in
    main)
      print -r -- "# azimuth bench: main
source ${(q)lib}/main.zsh
-dot-main \"\${DOTFILES_DIR}\"" > $env/home/.zshrc ;;
    bootstrap)
      az_env_run $env zsh -fc 'source $AZ_LIB/main.zsh || exit 1
        for f in zshenv zprofile zshrc; do -dot-azimuth-bootstrap $f > $ZDOTDIR/.$f || exit 1; done' >/dev/null || return 1 ;;
    *) print -u2 "az_env_new: unknown mode $mode"; return 1 ;;
  esac
}

function az_env_new_real() {
  # Create a real env dir from clones of the user's dotfiles and cache.
  # Usage: az_env_new_real <env_dir> <variant_dir>
  # Separate `local` statements: zsh expands every word of one `local` before
  # assigning any of them, so `local env=$1 cache=$env/...` would see an
  # empty $env.
  local env=${1:A} src_lib=$2 h=$AZ_REAL_HOME
  local cache=$env/home/Library/Caches/$AZ_REAL_CACHE_NAME
  [[ -n $h && -f $h/.dotfiles/main.zsh && -d $h/Library/Caches/$AZ_REAL_CACHE_NAME ]] \
    || { print -u2 "real env needs $h/.dotfiles and $h/Library/Caches/$AZ_REAL_CACHE_NAME"; return 1 }
  # Guard: every path this function writes or deletes must be inside
  # bench/.build or a test sandbox.
  [[ $env == (${AZ_REPO:A}/bench/.build/?*|${${TMPDIR:-/tmp}:A}/azimuth-test.?*) && $cache == $env/?* ]] \
    || { print -u2 "az_env_new_real: refusing unsafe env dir: $env"; return 1 }
  rm -rf -- $env && mkdir -p -- $env/home/Library/Caches
  print -r -- real > $env/.kind
  cp -cR $h/.dotfiles $env/dotfiles
  cp -cR $h/Library/Caches/$AZ_REAL_CACHE_NAME $cache
  rm -rf -- $cache/azimuth
  cp -cR $src_lib $cache/azimuth
  print -r -- $cache/azimuth > $env/.lib
  sed "s|$h/.dotfiles|$env/dotfiles|g" $h/.zshrc > $env/home/.zshrc
  # Clone the HOME state the startup files check, so they take the same
  # branches as on the real machine (an installer that runs when a file is
  # missing would otherwise run on every start).
  local item
  for item in $AZ_REAL_HOME_ITEMS; do
    [[ -e $h/$item ]] || continue
    mkdir -p -- $env/home/${item:h}
    cp -cR $h/$item $env/home/$item 2>/dev/null
  done
}

function az_env_lib() { print -r -- "$(<$1/.lib)" }

function az_env_precompile() {
  # Build the .zwc files a long-lived machine already has: every
  # */functions dir in the dotfiles, plus the variant's own functions and
  # completions. A correct zcompile is used, because the baseline's own
  # compile always fails.
  local env=$1 lib=$(az_env_lib $1) d
  for d in $env/dotfiles/*/functions(N/) $lib/functions $lib/completions; do
    zsh -fc 'setopt extended_glob null_glob; f=($1/**/*(D.,@)); (( $#f )) && zcompile -Uz $1.zwc $f' _ $d
  done
}

function az_env_cmd() {
  # Print the argv (one word per line) that starts a command in an env:
  # env -i plus the variables for the env's kind.
  local env=$1 lib=$(az_env_lib $1) kind=$(<$1/.kind)
  local -a v=(env -i TERM=${TERM:-xterm-256color} LANG=${LANG:-en_US.UTF-8} USER=$USER
    SHELL=/bin/zsh TMPDIR=$TMPDIR HOME=$env/home ZDOTDIR=$env/home
    AZ_REPO=$AZ_REPO AZ_ENV=$env AZ_LIB=$lib AZ_STATE_LIB=$lib
    AZIMUTH_RESOLVED_FILE=$env/dotfiles/.azimuth/init.resolved.zsh)
  if [[ $kind == real ]]; then
    # The real dotfiles set DOTFILES_DIR and DOT_CACHE_DIR themselves.
    v+=("PATH=$AZ_SYS_PATH")
  else
    v+=("PATH=${AZ_ENV_PATH:-$lib/libexec:/usr/bin:/bin:/usr/sbin:/sbin}"
      DOTFILES_DIR=$env/dotfiles DOT_CACHE_DIR=$env/cache ZSH_CACHE_DIR=$env/cache
      ZSH_COMPDUMP=$env/cache/zcompdump ZSH_CUSTOM=$env/cache/zsh_custom)
  fi
  print -rl -- $v ${AZ_ENV_EXTRA[@]}
}

function az_env_run() {
  # Run a command inside an env (clean environment).
  # Usage: az_env_run <env_dir> cmd...
  local env=$1; shift
  local -a v=( "${(@f)$(az_env_cmd $env)}" )
  "${v[@]}" "$@"
}

function az_env_call() {
  # Call a function in a started interactive shell of an env.
  # Usage: az_env_call <env_dir> <function> [args...]
  # The name goes in as "$@", not at the start of the -c string: zsh reads a
  # -c string that starts with '-' as more options (`zsh -c -dot-x` fails).
  local env=$1; shift
  az_env_run $env zsh -i -c '"$@"' zsh "$@"
}

function az_env_state() {
  # Start an interactive shell and print its normalized state dump. The dump
  # goes to a file, so anything printed during startup (for example symlink
  # messages on the first run) stays out of it.
  local env=$1
  rm -f -- $env/state.out
  az_env_run $env zsh -i -c "source ${(q)AZ_REPO}/bench/lib/state.zsh; az_state_dump > ${(q)env}/state.out" >/dev/null 2>&1
  sed -e "s|$env/home|<HOME>|g" -e "s|$env/cache|<CACHE>|g" $env/state.out
}
