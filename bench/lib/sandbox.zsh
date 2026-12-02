#!/bin/zsh
# Sandbox for azimuth tests and benchmarks.
#
# az_sandbox_new creates a temp tree and points HOME, ZDOTDIR, DOTFILES_DIR,
# DOT_CACHE_DIR, ZSH_CACHE_DIR, ZSH_COMPDUMP, and ZSH_CUSTOM into it. PATH is
# limited to the system directories plus a stub directory, so the real
# Homebrew `brew` and the user's `git` config are never reached. The stub
# `git` and `brew` append each call to $AZ_CALLS and never touch the network.
#
# Implementations (IMPL):
#   zsh       frozen snapshot of the pre-port main.zsh (bench/variants/zsh)
#   fallback  the current repo, azimuth binary not on PATH
#   rust      the current repo, azimuth binary on PATH (needs `make rust`)

AZ_REPO=${${(%):-%x}:A:h:h:h}
AZ_BUILD=$AZ_REPO/bench/.build

function az_variant_build() {
  # Copy a variant into bench/.build/variants/<name> and print its path.
  # The functions/ and completions/ directories are copied rather than
  # symlinked: BSD find doesn't descend into a symlinked start path, so a
  # symlink would change what -dot-fpath-add autoloads.
  # Usage: az_variant_build <zsh|zsh-opt|new> [dest]
  local name=$1 dest=${2:-$AZ_BUILD/variants/$1}
  rm -rf -- $dest && mkdir -p -- $dest/libexec
  cp -R $AZ_REPO/functions $AZ_REPO/completions $dest/
  cp $AZ_REPO/libexec/main_header.sh $AZ_REPO/libexec/notify $dest/libexec/ 2>/dev/null
  case $name in
    zsh)     cp $AZ_REPO/bench/variants/zsh/main.zsh $dest/main.zsh ;;
    zsh-opt) # Replace the header's $(dirname "$0") fork with ${0:h}.
             sed 's/^_CUR_DIR=\$(dirname "\$0")$/_CUR_DIR=${0:h}/' \
               $AZ_REPO/bench/variants/zsh/main.zsh > $dest/main.zsh
             grep -q '^_CUR_DIR=\${0:h}$' $dest/main.zsh || { print -u2 "zsh-opt: header rewrite failed"; return 1 }
             cat $AZ_REPO/bench/variants/zsh-opt/overrides.zsh >> $dest/main.zsh ;;
    new)     cp $AZ_REPO/main.zsh $dest/main.zsh
             [[ -f $AZ_REPO/init.zsh ]] && cp $AZ_REPO/init.zsh $dest/
             [[ -d $AZ_REPO/templates ]] && cp -R $AZ_REPO/templates $dest/
             [[ -x $AZ_REPO/libexec/azimuth ]] && cp $AZ_REPO/libexec/azimuth $dest/libexec/ ;;
    *) print -u2 "az_variant_build: unknown variant $name"; return 1 ;;
  esac
  print -r -- $dest
}

function az_stubs_write() {
  # Write stub git and brew into $1.
  local bin=$1
  mkdir -p -- $bin
  cat > $bin/git <<'EOF'
#!/bin/zsh -f
# Stub git: logs argv, simulates the subcommands azimuth uses.
print -r -- "git ${(j: :)${(q-)@}}" >> ${AZ_CALLS:-/dev/null}
dir=$PWD
if [[ $1 == -C ]]; then dir=$2; shift 2; fi
case $1 in
  remote)
    if [[ -d $dir/.git ]]; then print -r -- "origin	https://example.invalid/${dir:t}.git (fetch)"; exit 0; fi
    print -u2 "fatal: not a git repository"; exit 128 ;;
  clone)
    mkdir -p -- ${@[-1]}/.git && print -r -- ${@[-2]} > ${@[-1]}/.git/url; exit 0 ;;
  config)
    [[ -f $dir/.git/url ]] && { cat $dir/.git/url; exit 0 }
    print -r -- "https://example.invalid/${dir:t}.git"; exit 0 ;;
  pull)  print -r -- "Already up to date."; exit 0 ;;
  *)     exit 0 ;;
esac
EOF
  cat > $bin/brew <<'EOF'
#!/bin/zsh -f
# Stub brew: logs argv. `bundle dump --file F` writes F.
print -r -- "brew ${(j: :)${(q-)@}}" >> ${AZ_CALLS:-/dev/null}
if [[ $1 == bundle && $2 == dump ]]; then
  local i; for (( i = 1; i < $#; i++ )); do [[ ${@[i]} == --file ]] && print 'brew "stub"' > ${@[i+1]}; done
fi
print -r -- "brew-stub $1"
exit ${AZ_BREW_STATUS:-0}
EOF
  chmod +x $bin/git $bin/brew
}

function az_sandbox_new() {
  # Create a sandbox and export its environment. Sets T to the sandbox root.
  T=$(mktemp -d "${TMPDIR:-/tmp}/azimuth-test.XXXXXX")
  T=${T:A}
  # Recorded for az_sandbox_cleanup: tests may change TMPDIR.
  typeset -g AZ_SANDBOX_PARENT=${T:h}
  export HOME=$T/home ZDOTDIR=$T/home
  export DOTFILES_DIR=$T/dotfiles
  export DOT_CACHE_DIR=$T/cache ZSH_CACHE_DIR=$T/cache
  export ZSH_COMPDUMP=$T/cache/zcompdump ZSH_CUSTOM=$T/cache/zsh_custom
  export AZ_CALLS=$T/calls.log SHELL=/bin/zsh
  unset ZSH BREW_FILE ZSH_DEBUG GIT_PROTOCOL DOT_UPGRADE_IGNORE BREW_CLEANUP_PRUNE_DAYS AZIMUTH_IMPL
  mkdir -p -- $HOME $DOTFILES_DIR $DOT_CACHE_DIR
  : > $AZ_CALLS
  az_stubs_write $T/stubbin
  export PATH=$T/stubbin:/usr/bin:/bin:/usr/sbin:/sbin
}

function az_sandbox_cleanup() {
  # Guard: only delete the directory az_sandbox_new created.
  [[ -n $T && -n $AZ_SANDBOX_PARENT && ${T:t} == azimuth-test.?* && ${T:h} == $AZ_SANDBOX_PARENT ]] && rm -rf -- $T
}

function az_load_impl() {
  # Source the library for $IMPL into the current shell. Sets AZ_LIB_DIR.
  local impl=${IMPL:-zsh}
  case $impl in
    zsh)      AZ_LIB_DIR=$(az_variant_build zsh $T/az) ;;
    zsh-opt)  AZ_LIB_DIR=$(az_variant_build zsh-opt $T/az) ;;
    fallback) AZ_LIB_DIR=$(az_variant_build new $T/az); rm -f -- $AZ_LIB_DIR/libexec/azimuth ;;
    rust)     AZ_LIB_DIR=$(az_variant_build new $T/az)
              [[ -x $AZ_LIB_DIR/libexec/azimuth ]] || { print -u2 "IMPL=rust needs libexec/azimuth (run make rust)"; return 1 } ;;
    *) print -u2 "unknown IMPL=$impl"; return 1 ;;
  esac
  source $AZ_LIB_DIR/main.zsh
}

function az_calls() {
  # Print the recorded stub calls, sorted (parallel callers interleave).
  sort -- $AZ_CALLS
}
