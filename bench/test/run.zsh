#!/bin/zsh -f
# Run azimuth tests.
#
# Each test_* function runs in a fresh `zsh -f` process with a new sandbox
# (bench/lib/sandbox.zsh), and the library for $IMPL is loaded. A test that
# needs the library only after more setup defines `setup_no_load=1` at file
# level and calls az_load_impl itself.
#
# Env:
#   IMPL   zsh | fallback | rust   (default zsh)
#   TEST   only run test files or test names that contain this substring
#   KEEP   set to keep sandboxes for debugging
#
# Usage: zsh bench/test/run.zsh

emulate -L zsh
setopt extended_glob
local root=${0:A:h:h:h}
local impl=${IMPL:-zsh} filter=${TEST:-}
# The sandbox replaces HOME, so record the real one for the opt-in
# real-dotfiles tests.
export AZ_REAL_HOME=${AZ_REAL_HOME:-$HOME}
local -i pass=0 failed=0 skipped=0
local -a failures

print -r -- "== azimuth tests (IMPL=$impl)"
local tf t log st
local -i rc
local -a json_rows
for tf in $root/bench/test/*.test.zsh(N); do
  local -a tests=( $(zsh -fc "source ${(q)tf}; print -l \${(ok)functions[(I)test_*]}") )
  for t in $tests; do
    [[ -n $filter && ${tf:t} != *$filter* && $t != *$filter* ]] && continue
    log=$(IMPL=$impl zsh -f -c '
      source $1/bench/lib/assert.zsh
      source $1/bench/lib/sandbox.zsh
      source $2
      az_sandbox_new
      if (( ! ${+setup_no_load} )); then az_load_impl || exit 1; fi
      if (( ${+functions[skip_if]} )) && skip_if; then
        [[ -z $KEEP ]] && az_sandbox_cleanup
        print -r -- "SKIP"; exit 0
      fi
      $3
      rc=$_t_fail
      [[ -z $KEEP ]] && az_sandbox_cleanup || print -u2 "    sandbox: $T"
      exit $rc
    ' _ $root $tf $t 2>&1)
    rc=$?
    if [[ $log == SKIP* ]]; then
      (( skipped++ )); st=skip; print -r -- "  - ${tf:t:r:r} $t (skipped)"
    elif (( rc == 0 )); then
      (( pass++ )); st=pass; print -r -- "  ok ${tf:t:r:r} $t"
    else
      (( failed++ )); st=fail; failures+=("${tf:t:r:r} $t")
      print -r -- "  NOT OK ${tf:t:r:r} $t"
      print -r -- $log
    fi
    json_rows+=("{\"file\":\"${tf:t:r:r}\",\"test\":\"$t\",\"status\":\"$st\"}")
  done
done

print -r -- "== $pass passed, $failed failed, $skipped skipped (IMPL=$impl)"
# AZ_TEST_JSON=<file>: also write the results for the report.
if [[ -n ${AZ_TEST_JSON:-} ]]; then
  mkdir -p -- ${AZ_TEST_JSON:h}
  print -r -- "{\"impl\":\"$impl\",\"passed\":$pass,\"failed\":$failed,\"skipped\":$skipped,\"real_dotfiles\":${${AZ_TEST_REAL:+true}:-false},\"tests\":[${(j:,:)json_rows}]}" > $AZ_TEST_JSON
fi
(( failed )) && print -rl -- "failures:" "  "$^failures
(( failed == 0 ))
