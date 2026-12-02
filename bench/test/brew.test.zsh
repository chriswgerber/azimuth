#!/bin/zsh
# Characterization tests for lib/brew.zsh. The stub brew logs its calls.

function test_bundle_install_uses_brew_file() {
  export BREW_FILE=$T/Brewfile && print 'brew "x"' > $BREW_FILE
  run -dot-brew-bundle-install
  assert_status 0 $rc
  assert_contains "Installing brew packages from $BREW_FILE" "$out"
  assert_contains "Executing: $T/stubbin/brew bundle install --file \"$BREW_FILE\" --verbose" "$out"
  assert_eq "brew bundle install --file $BREW_FILE --verbose" "$(<$AZ_CALLS)"
}

function test_bundle_install_arg_overrides_env() {
  export BREW_FILE=$T/env-Brewfile
  print 'brew "y"' > $T/arg-Brewfile
  -dot-brew-bundle-install $T/arg-Brewfile >/dev/null
  assert_eq "brew bundle install --file $T/arg-Brewfile --verbose" "$(<$AZ_CALLS)"
}

function test_bundle_install_unreadable_file() {
  run -dot-brew-bundle-install $T/missing-Brewfile
  assert_status 1 $rc
  assert_eq "Unable to find or read Brewfile." "$out"
  assert_eq "" "$(<$AZ_CALLS)"
}

function test_bundle_install_returns_brew_status() {
  print 'brew "x"' > $T/Brewfile
  AZ_BREW_STATUS=4 run -dot-brew-bundle-install $T/Brewfile
  assert_status 4 $rc
}

function test_bundle_dump() {
  export BREW_FILE=$T/Brewfile
  run -dot-brew-bundle-dump
  assert_status 0 $rc
  assert_contains "Dumping brew packages to $BREW_FILE" "$out"
  assert_contains "Executing: $T/stubbin/brew bundle dump --file \"$BREW_FILE\" --force" "$out"
  assert_eq "brew bundle dump --file $BREW_FILE --force" "$(<$AZ_CALLS)"
  assert_file $BREW_FILE
}

function test_brew_upgrade_sequence() {
  export BREW_CLEANUP_PRUNE_DAYS=14
  run -dot-brew-upgrade
  assert_eq "brew update --force
brew upgrade --display-times
brew cleanup --verbose --prune=14" "$(<$AZ_CALLS)"
  assert_contains "brew update --force" "$out"
  assert_contains "brew cleanup --verbose --prune=14" "$out"
}

function test_brew_upgrade_debug_and_dump() {
  export ZSH_DEBUG=1 BREW_FILE=$T/Brewfile BREW_CLEANUP_PRUNE_DAYS=7
  run -dot-brew-upgrade
  assert_eq "brew update --verbose --force
brew upgrade --verbose --display-times
brew bundle dump --file $T/Brewfile --force
brew cleanup --verbose --prune=7" "$(<$AZ_CALLS)"
}
