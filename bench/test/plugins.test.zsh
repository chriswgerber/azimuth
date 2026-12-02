#!/bin/zsh
# Characterization tests for lib/plugins.zsh.

function test_repo_install_clones_with_ssh_by_default() {
  run -dot-github-repo-install owner/proj $T/r/proj
  assert_status 0 $rc
  assert_dir $T/r/proj/.git
  local calls=$(<$AZ_CALLS)
  assert_contains "git -C $T/r/proj remote -v" "$calls"
  assert_contains "git clone --depth 10 git@github.com:owner/proj.git $T/r/proj" "$calls"
  assert_eq ssh "$GIT_PROTOCOL" "GIT_PROTOCOL defaults to ssh in the caller"
}

function test_repo_install_https_by_arg_and_env() {
  -dot-github-repo-install owner/a $T/r/a HTTPS >/dev/null 2>&1
  GIT_PROTOCOL=https
  -dot-github-repo-install owner/b $T/r/b >/dev/null 2>&1
  local calls=$(<$AZ_CALLS)
  assert_contains "git clone --depth 10 https://github.com/owner/a.git $T/r/a" "$calls"
  assert_contains "git clone --depth 10 https://github.com/owner/b.git $T/r/b" "$calls"
}

function test_repo_install_existing_repo_is_noop() {
  mkdir -p $T/r/done/.git
  run -dot-github-repo-install owner/done $T/r/done
  assert_status 0 $rc
  assert_not_contains "clone" "$(<$AZ_CALLS)"
}

function test_repo_install_replaces_non_repo_dir() {
  mkdir -p $T/r/junk && touch $T/r/junk/leftover
  -dot-github-repo-install owner/junk $T/r/junk >/dev/null 2>&1
  assert_missing $T/r/junk/leftover "directory is removed before cloning"
  assert_dir $T/r/junk/.git
}

function test_repo_install_clone_status_is_returned() {
  print -r -- '#!/bin/zsh -f
[[ $1 == clone ]] && exit 7; [[ $3 == remote ]] && exit 128; exit 0' > $T/stubbin/git
  run -dot-github-repo-install owner/x $T/r/x
  assert_status 7 $rc
}

function test_github_plugin_add() {
  typeset -ga plugins=(git)
  -dot-github-plugin-add zsh-users/zsh-autosuggestions >/dev/null 2>&1
  assert_contains "git clone --depth 10 https://github.com/zsh-users/zsh-autosuggestions.git $ZSH_CUSTOM/plugins/zsh-autosuggestions" "$(<$AZ_CALLS)"
  assert_eq "git zsh-autosuggestions" "$plugins"
}

function test_omz_install_sets_zsh() {
  -dot-omz-install >/dev/null 2>&1
  assert_eq $ZSH_CACHE_DIR/oh-my-zsh "$ZSH"
  assert_contains "git clone --depth 10 git@github.com:robbyrussell/oh-my-zsh.git $ZSH_CACHE_DIR/oh-my-zsh" "$(<$AZ_CALLS)"
}

function test_omz_load_plugin_prefers_custom() {
  export ZSH=$T/omz
  mkdir -p $ZSH/plugins/p1 $ZSH_CUSTOM/plugins/p1 $ZSH/plugins/p2
  print 'LOADED+=(omz-p1)' > $ZSH/plugins/p1/p1.plugin.zsh
  print 'LOADED+=(custom-p1)' > $ZSH_CUSTOM/plugins/p1/p1.plugin.zsh
  print 'LOADED+=(omz-p2)' > $ZSH/plugins/p2/p2.plugin.zsh
  typeset -ga LOADED=()
  -dot-omz-load-plugin p1
  -dot-omz-load-plugin p2
  assert_eq "custom-p1 omz-p2" "$LOADED"
}

function _git_remote_broken() {
  # git that fails every command, as it does before the Xcode license is
  # accepted again.
  print -r -- '#!/bin/zsh -f
print -r -- "git ${(j: :)${(q-)@}}" >> $AZ_CALLS
print -u2 "You have not agreed to the Xcode license agreements."
exit 69' > $T/stubbin/git
  chmod +x $T/stubbin/git
}

function test_repo_install_broken_git_and_existing_repo() {
  mkdir -p $T/r/precious/.git && print keep > $T/r/precious/file
  _git_remote_broken
  run -dot-github-repo-install owner/precious $T/r/precious
  if [[ $IMPL == (zsh|zsh-opt) ]]; then
    # Baseline hazard, recorded: the repository is deleted, then the clone
    # fails too.
    assert_missing $T/r/precious/file "baseline deletes the repository"
  else
    assert_status 1 $rc
    assert_file $T/r/precious/file "repository kept"
    assert_contains "has a .git directory" "$err"
    assert_not_contains "clone" "$(<$AZ_CALLS)"
  fi
}
