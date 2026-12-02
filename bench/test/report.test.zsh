#!/bin/zsh
# The report builds from the committed sample results.
setup_no_load=1

function skip_if() { ! (( $+commands[jq] )) }

function test_report_builds_from_sample() {
  # Synthetic results, generated here: real ones carry machine and dotfiles
  # details and aren't committed.
  zsh -f $AZ_REPO/bench/fixture/sample-results.zsh $T/sample || { fail "sample generator failed"; return }
  run zsh -f $AZ_REPO/bench/report.zsh --results $T/sample --out $T/report.md
  assert_status 0 $rc
  assert_file $T/report.md
  local s=$(<$T/report.md) h
  for h in "## Summary" "## What was compared" "## Tests" "### Startup: real" "### Startup: synth" \
           "### Memory" "### Per-call latency" "### Process start cost" "## Findings" "## Recommendations"; do
    assert_contains $'\n'"$h" "$s" "section $h"
  done
  assert_not_contains "null" "$s" "no missing values"
  # The sample's numbers are whole: catches integer division in the report.
  assert_contains "**Yes, 40%.**" "$s" "percentages use floating point"
  assert_contains "got 5–5× faster" "$s" "speedup ratios use floating point"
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
