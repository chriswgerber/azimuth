#!/bin/zsh
# Tests for -dot-azimuth-bin-install against a local file:// release.
# Needs the new library and a built binary (make rust).

function skip_if() { [[ $IMPL == (zsh|zsh-opt) || ! -x $AZ_REPO/libexec/azimuth ]] }

function _release() {
  # _release <tag> <binary-to-package> [bad]: lay out
  # $T/rel/download/<tag>/{asset,asset.sha256} the way GitHub serves them.
  local tag=$1 bin=$2 mode=$3 d=$T/rel/download/$1
  local asset=azimuth-macos-universal.tar.gz
  mkdir -p $d $T/pkg-$tag
  if [[ -n $bin ]]; then cp $bin $T/pkg-$tag/azimuth; else print x > $T/pkg-$tag/README; fi
  tar -C $T/pkg-$tag -czf $d/$asset $(cd $T/pkg-$tag && print -l *)
  (cd $d && shasum -a 256 $asset > $asset.sha256)
  [[ $mode == bad ]] && print -r -- "0000000000000000000000000000000000000000000000000000000000000000  $asset" > $d/$asset.sha256
  export AZIMUTH_RELEASE_URL=file://$T/rel
}

function _existing() {
  mkdir -p $AZIMUTH_DIR/libexec
  print -r -- '#!/bin/sh
echo "azimuth old"' > $AZIMUTH_DIR/libexec/azimuth
  chmod +x $AZIMUTH_DIR/libexec/azimuth
}

function test_install_good_release() {
  rm -f $AZIMUTH_DIR/libexec/azimuth
  _release v9.9.9 $AZ_REPO/libexec/azimuth
  run -dot-azimuth-bin-install v9.9.9
  assert_status 0 $rc
  assert_contains "Installed azimuth " "$out"
  assert_eq "$($AZ_REPO/libexec/azimuth --version)" "$($AZIMUTH_DIR/libexec/azimuth --version)"
  -dot-azimuth-has-bin || fail "stubs should now use the binary"
  assert_missing $AZIMUTH_DIR/libexec/azimuth.new
}

function test_install_latest_url() {
  mkdir -p $T/rel/latest
  _release v1.0.0 $AZ_REPO/libexec/azimuth
  ln -s $T/rel/download/v1.0.0 $T/rel/latest/download
  run -dot-azimuth-bin-install
  assert_status 0 $rc
  assert_file $AZIMUTH_DIR/libexec/azimuth
}

function test_install_bad_checksum_keeps_existing() {
  _existing
  _release v9.9.9 $AZ_REPO/libexec/azimuth bad
  run -dot-azimuth-bin-install v9.9.9
  assert_status 1 $rc
  assert_contains "checksum mismatch" "$err"
  assert_eq "azimuth old" "$($AZIMUTH_DIR/libexec/azimuth)"
}

function test_install_missing_release_keeps_existing() {
  _existing
  export AZIMUTH_RELEASE_URL=file://$T/nowhere
  run -dot-azimuth-bin-install v0.0.0
  assert_status 1 $rc
  assert_contains "download failed" "$err"
  assert_eq "azimuth old" "$($AZIMUTH_DIR/libexec/azimuth)"
}

function test_install_archive_without_binary() {
  _existing
  _release v9.9.9 ""
  run -dot-azimuth-bin-install v9.9.9
  assert_status 1 $rc
  assert_contains "has no azimuth binary" "$err"
  assert_eq "azimuth old" "$($AZIMUTH_DIR/libexec/azimuth)"
}

function test_install_binary_that_fails_to_run() {
  _existing
  print -r -- '#!/bin/sh
exit 3' > $T/broken
  _release v9.9.9 $T/broken
  run -dot-azimuth-bin-install v9.9.9
  assert_status 1 $rc
  assert_contains "doesn't run on this machine" "$err"
  assert_eq "azimuth old" "$($AZIMUTH_DIR/libexec/azimuth)"
}

function test_install_cleans_temp_dir() {
  _release v9.9.9 $AZ_REPO/libexec/azimuth bad
  export TMPDIR=$T/tmp/ && mkdir -p $TMPDIR
  -dot-azimuth-bin-install v9.9.9 >/dev/null 2>&1
  local -a left=( $T/tmp/azimuth-install.*(N) )
  assert_eq 0 $#left "temp dirs left: $left"
}
