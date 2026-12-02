#!/bin/zsh
# Tests for contrib/dotfiles-install.zsh. Everything is local: Azimuth and
# the dotfiles come from git repos in the sandbox, the release is a file://
# URL, and Homebrew is skipped (--no-brew). Each run uses a fresh HOME.
setup_no_load=1

function skip_if() { [[ $IMPL == (zsh|zsh-opt) ]] }

function _az_snapshot() {
  # A git repo of the current azimuth working tree (tracked and untracked,
  # not ignored), so the installer clones this branch rather than upstream.
  mkdir -p $T/az-src
  (cd $AZ_REPO && /usr/bin/git ls-files -coz --exclude-standard | xargs -0 tar cf - 2>/dev/null) | tar xf - -C $T/az-src
  /usr/bin/git -C $T/az-src init -q && /usr/bin/git -C $T/az-src add -A \
    && /usr/bin/git -C $T/az-src -c user.name=t -c user.email=t@t commit -qm snapshot || fail "azimuth snapshot"
}

function _dot_repo() {
  zsh $AZ_REPO/bench/fixture/gen.zsh $T/dot-src 3 2 >/dev/null
  cp $AZ_REPO/contrib/dotfiles-install.zsh $T/dot-src/install
  print '.azimuth/' > $T/dot-src/.gitignore
  /usr/bin/git -C $T/dot-src init -q && /usr/bin/git -C $T/dot-src add -A \
    && /usr/bin/git -C $T/dot-src -c user.name=t -c user.email=t@t commit -qm dots || fail "dotfiles repo"
}

function _release() {
  # file:// release built from the binary in this repo (needs make rust).
  local d=$T/rel/download/v0.0.1 asset=azimuth-macos-universal.tar.gz
  [[ -x $AZ_REPO/libexec/azimuth ]] || return 1
  mkdir -p $d $T/rel/latest $T/pkg
  cp $AZ_REPO/libexec/azimuth $T/pkg/azimuth
  tar -C $T/pkg -czf $d/$asset azimuth && (cd $d && shasum -a 256 $asset > $asset.sha256)
  ln -s $d $T/rel/latest/download
}

function _env() {
  # A clean environment like a new Mac: system PATH only (no cargo, no brew).
  local h=$1; shift
  env -i HOME=$h USER=$USER LOGNAME=$USER SHELL=/bin/zsh TERM=xterm-256color LANG=en_US.UTF-8 \
    TMPDIR=$TMPDIR PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    AZIMUTH_REPO_URL=$T/az-src DOTFILES_REPO=$T/dot-src \
    AZIMUTH_RELEASE_URL=${AZ_TEST_RELEASE:-file://$T/no-release} "$@"
}

function _install() {
  # _install <home> [args...]: run the copy inside the dotfiles clone.
  local h=$1; shift
  _env $h zsh $h/.dotfiles/install --no-brew "$@" > $T/install.out 2>&1
}

function _shell_state() {
  _env $1 zsh -i -c 'print -r -- "main=${+functions[-dot-main]} trace=${#AZ_TRACE} p01=${+functions[p01_f1]} cache=$DOT_CACHE_DIR"' 2>&1 | tail -1
}

function test_install_from_clone_with_binary() {
  _az_snapshot; _dot_repo
  _release || { print -u2 "    (needs make rust)"; return 0 }
  AZ_TEST_RELEASE=file://$T/rel
  local h=$T/h1
  mkdir -p $h && /usr/bin/git clone -q $T/dot-src $h/.dotfiles
  print -r -- 'source "$HOME/.dotfiles/main.zsh"  # old setup' > $h/.zshrc
  _install $h
  rc=$?
  assert_status 0 $rc "install: $(<$T/install.out)"
  local az=$h/Library/Caches/com.chriswgerber.dotfiles/azimuth
  assert_dir $az/.git
  [[ -x $az/libexec/azimuth ]] || fail "binary not installed"
  local f
  for f in zshenv zprofile zshrc; do assert_file $h/.$f; done
  assert_contains "source '$az'/main.zsh" "$(<$h/.zshrc)"
  local -a baks=( $h/.zshrc.bak.<->(N) )
  assert_eq 1 $#baks "old .zshrc kept"
  assert_contains "old setup" "$(<$baks[1])"
  assert_contains "$baks[1]" "$(<$T/install.out)" "summary lists the backup"
  assert_file $h/.dotfiles/.azimuth/init.resolved.zsh
  assert_not_contains ".gitignore" "$(<$T/install.out)" "no .gitignore note when ignored"
  assert_eq "main=1 trace=11 p01=1 cache=$h/Library/Caches/com.chriswgerber.dotfiles" "$(_shell_state $h)"
  assert_not_contains "run -dot-init-compile" "$(_env $h zsh -i -c exit 2>&1)" "no stale-list hint"

  # Second run changes nothing.
  _install $h
  assert_status 0 $? "rerun: $(<$T/install.out)"
  assert_eq 3 "$(grep -c 'unchanged: ~/.' $T/install.out)"
  local -a after=( $h/.*.bak.*(N) )
  assert_eq 1 $#after "no new backups on rerun"
}

function test_install_before_clone_without_release() {
  # zsh -c "$(curl ...)": no clone yet and no release. With Homebrew's cargo
  # (the script loads `brew shellenv`) the binary is built from source;
  # without it, the install continues on the zsh fallbacks.
  _az_snapshot; _dot_repo
  local h=$T/h2
  mkdir -p $h
  _env $h zsh -c "$(<$AZ_REPO/contrib/dotfiles-install.zsh)" install --no-brew > $T/install.out 2>&1
  assert_status 0 $? "install: $(<$T/install.out)"
  assert_file $h/.dotfiles/config.zsh "dotfiles cloned"
  local bin=$h/Library/Caches/com.chriswgerber.dotfiles/azimuth/libexec/azimuth
  if [[ -x /opt/homebrew/bin/cargo || -x /usr/local/bin/cargo ]]; then
    assert_contains "building with cargo" "$(<$T/install.out)"
    [[ -x $bin ]] || fail "binary should be built from source"
  else
    assert_contains "continuing without the binary" "$(<$T/install.out)"
    [[ -x $bin ]] && fail "no binary expected"
  fi
  assert_eq "main=1 trace=11 p01=1 cache=$h/Library/Caches/com.chriswgerber.dotfiles" "$(_shell_state $h)"
}

function test_install_no_bin_and_custom_cache() {
  _az_snapshot; _dot_repo
  local h=$T/h3
  mkdir -p $h && /usr/bin/git clone -q $T/dot-src $h/.dotfiles
  _install $h --no-bin --cache $h/cache
  assert_status 0 $? "install: $(<$T/install.out)"
  assert_not_contains "azimuth binary" "$(<$T/install.out)"
  assert_dir $h/cache/azimuth
  assert_contains "export DOT_CACHE_DIR='$h/cache'" "$(<$h/.zshenv)"
}

function test_install_refuses_old_azimuth() {
  _dot_repo
  mkdir -p $T/az-src && cp $AZ_REPO/bench/variants/zsh/main.zsh $T/az-src/
  /usr/bin/git -C $T/az-src init -q && /usr/bin/git -C $T/az-src add -A && /usr/bin/git -C $T/az-src -c user.name=t -c user.email=t@t commit -qm old
  local h=$T/h4
  mkdir -p $h && /usr/bin/git clone -q $T/dot-src $h/.dotfiles
  print mine > $h/.zshrc
  _install $h
  assert_status 1 $?
  assert_contains "has no -dot-azimuth-bootstrap" "$(<$T/install.out)"
  assert_eq mine "$(<$h/.zshrc)" "nothing replaced"
}

function test_install_refuses_non_dotfiles_dir() {
  _az_snapshot; _dot_repo
  local h=$T/h5
  mkdir -p $h/other && print x > $h/other/file
  _env $h zsh $T/dot-src/install --no-brew --dotfiles $h/other > $T/install.out 2>&1
  assert_status 1 $?
  assert_contains "isn't empty, but has no config.zsh" "$(<$T/install.out)"
  assert_missing $h/.zshrc
}

function test_install_unknown_option() {
  _dot_repo
  _env $T zsh $T/dot-src/install --nope > $T/install.out 2>&1
  assert_status 1 $?
  assert_contains "unknown option: --nope" "$(<$T/install.out)"
}
