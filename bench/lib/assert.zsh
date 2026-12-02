#!/bin/zsh
# Minimal assertions for azimuth tests. No dependencies beyond zsh.
#
# Each test runs in its own `zsh -f` process (see bench/test/run.zsh). A failed
# assertion prints a message and sets _t_fail. The process exits with
# _t_fail, so a test keeps running after a failure and reports every
# problem at once.

typeset -gi _t_fail=0

function fail() {
  print -u2 -r -- "    FAIL: $*"
  _t_fail=1
}

function assert_eq() {
  # Usage: assert_eq expected actual [message]
  [[ "$1" == "$2" ]] && return 0
  fail "${3:-values differ}"$'\n'"      expected: ${(qqqq)1}"$'\n'"      actual:   ${(qqqq)2}"
}

function assert_contains() {
  # Usage: assert_contains needle haystack [message]
  [[ "$2" == *"$1"* ]] && return 0
  fail "${3:-missing substring}"$'\n'"      needle:   ${(qqqq)1}"$'\n'"      haystack: ${(qqqq)2}"
}

function assert_not_contains() {
  [[ "$2" != *"$1"* ]] && return 0
  fail "${3:-unexpected substring}: ${(qqqq)1}"
}

function assert_status() {
  # Usage: assert_status expected actual [message]
  (( $1 == $2 )) && return 0
  fail "${3:-exit status} expected $1, got $2"
}

function assert_file()    { [[ -f $1 ]] || fail "${2:-expected regular file}: $1" }
function assert_dir()     { [[ -d $1 ]] || fail "${2:-expected directory}: $1" }
function assert_link()    { [[ -L $1 ]] || fail "${2:-expected symlink}: $1" }
function assert_missing() { [[ ! -e $1 && ! -L $1 ]] || fail "${2:-expected no file}: $1" }

function assert_same_file() {
  # Usage: assert_same_file a b [message] -- byte-for-byte comparison.
  cmp -s -- "$1" "$2" && return 0
  fail "${3:-files differ}: $1 vs $2"$'\n'"$(diff -u -- "$1" "$2" | head -40)"
}

function run() {
  # Run a command in the current shell, so state-changing functions keep
  # their effects, and capture its output in files.
  # Sets: rc (exit status), out and err (contents, trailing newlines
  # stripped), out_file and err_file (exact bytes).
  out_file=$T/.out err_file=$T/.err
  "$@" >$out_file 2>$err_file
  rc=$?
  out=$(<$out_file) err=$(<$err_file)
  return 0
}
