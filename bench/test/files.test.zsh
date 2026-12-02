#!/bin/zsh
# Characterization tests for lib/files.zsh.

function test_file_source_prefers_dotfiles_dir() {
  print -r -- 'WHERE=dotfiles' > $DOTFILES_DIR/f.zsh
  mkdir -p $T/cwd && print -r -- 'WHERE=cwd' > $T/cwd/f.zsh
  cd $T/cwd
  -dot-file-source f.zsh
  assert_eq dotfiles "$WHERE"
}

function test_file_source_falls_back_to_path() {
  mkdir -p $T/cwd && print -r -- 'WHERE=cwd' > $T/cwd/g.zsh
  cd $T/cwd
  -dot-file-source g.zsh
  assert_eq cwd "$WHERE"
  -dot-file-source $T/cwd/g.zsh
  assert_eq cwd "$WHERE"
}

function test_file_source_missing_is_silent_success() {
  run -dot-file-source nope.zsh
  assert_status 0 $rc
  assert_eq "" "$out$err"
}

function test_dir_glob_source_order() {
  local d
  for d in root p01 Zeta apple _x; do
    [[ $d == root ]] && local f=$DOTFILES_DIR/c.zsh || { mkdir -p $DOTFILES_DIR/$d; f=$DOTFILES_DIR/$d/c.zsh }
    print -r -- "ORDER+=($d)" > $f
  done
  mkdir -p $DOTFILES_DIR/nofile
  typeset -ga ORDER=()
  -dot-dir-glob-source c.zsh
  # Root first, then */c.zsh in locale collation order (same as ls).
  local -a expect=(root ${(f)"$(cd $DOTFILES_DIR && ls -d */c.zsh | cut -d/ -f1)"})
  assert_eq "${(j: :)expect}" "${(j: :)ORDER}"
}

function test_dir_glob_source_no_matches() {
  run -dot-dir-glob-source absent.zsh
  assert_status 0 $rc
  assert_eq "" "$out$err"
}

function test_dir_projects_upgrade_order() {
  mkdir -p $DOTFILES_DIR/a $DOTFILES_DIR/b
  print -r -- 'ORDER+=(root)' > $DOTFILES_DIR/upgrade.zsh
  print -r -- 'ORDER+=(a)' > $DOTFILES_DIR/a/upgrade.zsh
  print -r -- 'ORDER+=(b)' > $DOTFILES_DIR/b/upgrade.zsh
  print -r -- 'ORDER+=(post)' > $DOTFILES_DIR/post-upgrade.zsh
  typeset -ga ORDER=()
  -dot-dir-projects-upgrade
  # upgrade.zsh is sourced twice: once by -dot-file-source and again as
  # the first step of -dot-dir-glob-source.
  assert_eq "root root a b post" "${(j: :)ORDER}"
}

function _mk_repos() {
  local base=$1 n
  for n in ${@:2}; do mkdir -p $base/$n/.git; done
}

function test_dir_repos_upgrade_pulls_each_repo() {
  _mk_repos $T/repos a b c
  run -dot-dir-repos-upgrade $T/repos
  assert_status 0 $rc
  local calls=$(az_calls)
  local n
  for n in a b c; do
    assert_contains "git -C $T/repos/$n pull origin master" "$calls"
    assert_contains "git -C $T/repos/$n config remote.origin.url" "$calls"
    assert_contains "=> Upgrading directory $T/repos/$n from origin https://example.invalid/$n.git." "$out"
  done
}

function test_dir_repos_upgrade_ignores_only_second_arg() {
  # Only $2 is used as an ignore name. Extra arguments are dropped, so with
  # DOT_UPGRADE_IGNORE=(a b) only "a" is skipped.
  _mk_repos $T/repos a b c
  run -dot-dir-repos-upgrade $T/repos a b
  local calls=$(az_calls)
  assert_not_contains "git -C $T/repos/a pull" "$calls" "a is ignored"
  assert_contains "git -C $T/repos/b pull origin master" "$calls" "b is pulled despite being listed"
  assert_contains "git -C $T/repos/c pull origin master" "$calls"
}

function test_cache_repos_update_uses_first_ignore_only() {
  _mk_repos $DOT_CACHE_DIR azimuth second-repo oh-my-zsh
  typeset -ga DOT_UPGRADE_IGNORE=(azimuth second-repo)
  run -dot-cache-repos-update
  assert_contains "Upgrading $DOT_CACHE_DIR, ignoring azimuth second-repo" "$out"
  local calls=$(az_calls)
  assert_not_contains "$DOT_CACHE_DIR/azimuth pull" "$calls"
  assert_contains "git -C $DOT_CACHE_DIR/second-repo pull origin master" "$calls" "second-repo pulled (bug)"
  assert_contains "git -C $DOT_CACHE_DIR/oh-my-zsh pull origin master" "$calls"
}

function test_cache_repos_update_defaults_cache_dir() {
  unset DOT_CACHE_DIR
  mkdir -p $DOTFILES_DIR/.cache/r/.git
  run -dot-cache-repos-update
  assert_eq "$DOTFILES_DIR/.cache" "$DOT_CACHE_DIR" "DOT_CACHE_DIR assigned in caller"
  assert_contains "git -C $DOTFILES_DIR/.cache/r pull origin master" "$(az_calls)"
}

function test_symlink_update_creates_link() {
  mkdir -p $DOTFILES_DIR/proj && print rc > $DOTFILES_DIR/proj/rc
  run -dot-symlink-update proj/rc .config/proj/rc
  assert_status 0 $rc
  assert_link $HOME/.config/proj/rc
  assert_eq "$DOTFILES_DIR/proj/rc" "$(readlink $HOME/.config/proj/rc)"
  assert_contains "Linking config file" "$out"
  assert_contains "Creating link for file $DOTFILES_DIR/proj/rc at $HOME/.config/proj/rc" "$out"
  assert_contains "Creating target directory $HOME/.config/proj" "$out"
}

function test_symlink_update_accepts_absolute_paths() {
  mkdir -p $DOTFILES_DIR/proj && print rc > $DOTFILES_DIR/proj/rc
  -dot-symlink-update $DOTFILES_DIR/proj/rc $HOME/.abs-rc >/dev/null 2>&1
  assert_eq "$DOTFILES_DIR/proj/rc" "$(readlink $HOME/.abs-rc)"
}

function test_symlink_update_existing_link_is_silent() {
  mkdir -p $DOTFILES_DIR/proj && print rc > $DOTFILES_DIR/proj/rc
  ln -s /nowhere $HOME/.rc
  run -dot-symlink-update proj/rc .rc
  assert_status 0 $rc
  assert_eq "" "$out$err"
  assert_eq /nowhere "$(readlink $HOME/.rc)" "existing link untouched"
}

function test_symlink_update_dest_file_exists() {
  mkdir -p $DOTFILES_DIR/proj && print rc > $DOTFILES_DIR/proj/rc
  print mine > $HOME/.rc
  run -dot-symlink-update proj/rc .rc
  assert_contains "Unable to create symlink for $DOTFILES_DIR/proj/rc; dest file $HOME/.rc already exists." "$out"
  assert_eq mine "$(<$HOME/.rc)"
}

function test_symlink_update_src_missing() {
  run -dot-symlink-update proj/none .none
  assert_contains "Unable to create symlink for $HOME/.none; src file $DOTFILES_DIR/proj/none does not exist." "$out"
  assert_missing $HOME/.none
  assert_status 0 $rc
}
