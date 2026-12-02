#!/bin/zsh
# The report builds from the committed sample results.
setup_no_load=1

function skip_if() { ! (( $+commands[jq] )) }

function test_report_builds_from_sample() {
  run zsh -f $AZ_REPO/bench/report.zsh --results $AZ_REPO/bench/results/sample --out $T/report.md
  assert_status 0 $rc
  assert_file $T/report.md
  local s=$(<$T/report.md) h
  for h in "## Summary" "## What was compared" "## Tests" "### Startup: real" "### Startup: synth" \
           "### Memory" "### Per-call latency" "### Process start cost" "## Findings" "## Recommendations"; do
    assert_contains $'\n'"$h" "$s" "section $h"
  done
  assert_not_contains "null" "$s" "no missing values"
  assert_not_contains "jq: error" "$s$err"
  assert_not_contains "bad option" "$err"
  assert_contains "| \`gen-rust\` |" "$s"
}

function test_report_explains_missing_results() {
  mkdir -p $T/empty
  run zsh -f $AZ_REPO/bench/report.zsh --results $T/empty --out $T/r.md
  assert_status 1 $rc
  assert_contains "missing results" "$err"
  assert_missing $T/r.md
}
