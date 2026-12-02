#!/bin/zsh -f
# Write a synthetic set of benchmark and test results in the format that
# bench/run.zsh, bench/compare.zsh, bench/outside.zsh, and bench/test/run.zsh
# produce. The report test builds docs from it, so no real results (with
# machine and dotfiles details) need to be committed.
#
# Names (files, hooks, functions) and numbers are made up. Only the
# structure matters.
#
# Usage: zsh bench/fixture/sample-results.zsh <dir>

emulate -L zsh
(( $+commands[jq] )) || { print -u2 "needs jq"; exit 1 }
local out=${1:?usage: sample-results.zsh <dir>}
mkdir -p -- $out/{zsh,zsh-opt,gen,gen-resolved,gen-rust,compare,outside,tests}

# Every function/case pair the report's per-call table and summary read.
local -a pc=(
  "-dot-autoload-reload all" "-dot-brew-bundle-dump stub" "-dot-brew-bundle-install stub"
  "-dot-brew-upgrade stub" "-dot-cache-create-file existing" "-dot-cache-fnc-clear empty"
  "-dot-cache-fnc-dir compiled" "-dot-cache-read-file existing" "-dot-cache-update-file print"
  "-dot-compinit-reload all" "-dot-dir-glob-source config" "-dot-dir-repos-upgrade two"
  "-dot-file-source dotfile" "-dot-fpath-add compiled" "-dot-fpath-add skip"
  "-dot-fpath-completion-update external" "-dot-fpath-recompile empty"
  "-dot-github-repo-install existing" "-dot-help-print-cmd one" "-dot-help all"
  "-dot-path-add existing" "-dot-symlink-update blocked" "-dot-symlink-update linked"
)
local pc_json=$(print -rl -- $pc | jq -R -s -c 'split("\n") | map(select(length > 0) | split(" ")) | to_entries
  | map({fn: .value[0], case: .value[1], n: 100, mean_us: (1000 + .key * 250)})')

function _result() {
  # _result <variant> <fixture> <startup_ms> [faster_help]
  local v=$1 f=$2 ms=$3 help=${4:-0}
  jq -n --arg v $v --arg f $f --argjson ms $ms --argjson help $help --argjson pc "$pc_json" '{
    schema: 1, variant: $v, fixture: $f, precompiled: true,
    meta: {date: "2000-01-01T00:00:00Z", macos: "0.0 (sample)", model: "SampleMac1,1", cpu: "Sample CPU",
           ncpu: 8, zsh: "zsh 5.9 (sample)", rustc: "rustc 0.0.0 (sample)", hyperfine: "hyperfine 0.0.0", commit: "0000000"},
    startup: {runs: 10, mean_ms: $ms, stddev_ms: 1, median_ms: $ms, p95_ms: ($ms + 5), min_ms: ($ms - 2),
              user_ms: ($ms / 3), system_ms: ($ms / 3), instructions: 1000000, peak_rss_kb: 5000,
              cold_ms: [($ms * 3), ($ms * 3), ($ms * 3)]},
    zsh_bench: {first_prompt_lag_ms: ($ms + 10), first_command_lag_ms: ($ms + 10), command_lag_ms: 5.5,
                input_lag_ms: 0.5, exit_time_ms: $ms, creates_tty: 0, has_compsys: 1,
                has_syntax_highlighting: 0, has_autosuggestions: 0, has_git_prompt: 0},
    zprof: [{name: "-dot-main", calls: 1, total_ms: $ms, self_ms: 0.1},
            {name: "-dot-file-source", calls: 20, total_ms: ($ms * 0.9), self_ms: 10},
            {name: "sample_tool_init", calls: 1, total_ms: 5, self_ms: 5}],
    memory: {peak_rss_kb: [5000, 5000, 5000], rss_after_startup_kb: [4800, 4800, 4800]},
    percall: ($pc
      | map(if $help == 1 and .fn == "-dot-help" then .mean_us = 900 else . end)
      # The baseline startup functions are 4.6x slower than the rewrites.
      | map(if $v == "zsh" and ("\(.fn) \(.case)" | IN("-dot-fpath-add compiled", "-dot-dir-glob-source config",
              "-dot-cache-read-file existing", "-dot-cache-fnc-dir compiled"))
            then .mean_us *= 4.6 else . end)),
    spawn: [{name: "azimuth --version", mean_us: 1200, peak_rss_kb: 1500},
            {name: "zsh -fc true", mean_us: 1800, peak_rss_kb: 2000},
            {name: "/usr/bin/true", mean_us: 600, peak_rss_kb: 1000}]
  }' > $out/$v/$f.json
}

local v f fast
typeset -A real=(zsh 500 zsh-opt 300 gen 300 gen-resolved 301 gen-rust 310)
typeset -A synth=(zsh 250 zsh-opt 30 gen 30 gen-resolved 30 gen-rust 31)
typeset -A ms
for v in zsh zsh-opt gen gen-resolved gen-rust; do
  [[ $v == gen-rust ]] && fast=1 || fast=0
  _result $v real ${real[$v]} $fast
  _result $v synth ${synth[$v]} $fast
done
_result zsh synth-nozwc 360

for f in real synth; do
  [[ $f == real ]] && ms=(${(kv)real}) || ms=(${(kv)synth})
  jq -n --arg f $f --argjson r "$(for v in zsh zsh-opt gen gen-resolved gen-rust; do
      print -r -- "{\"variant\":\"$v\",\"n\":10,\"median_ms\":${ms[$v]},\"p95_ms\":$(( ms[$v] + 5 )),\"mean_ms\":${ms[$v]},\"min_ms\":$(( ms[$v] - 2 ))}"
    done | jq -s -c .)" '{fixture: $f, rounds: 10, results: $r}' > $out/compare/$f.json
done

jq -n '{schema: 1, date: "2000-01-01T00:00:00Z",
  files: [{file: "/dotfiles/project-a/init.zsh", self_ms: 20}, {file: "/cache/tool-a.sh", self_ms: 10}],
  hooks: [{hook: "sample_precmd", kind: "precmd", mean_ms: 2.5}, {hook: "sample_preexec", kind: "preexec", mean_ms: 1}],
  ablations: [{name: "as-is", mean_ms: 300}, {name: "no-debug", mean_ms: 300}, {name: "no-compinit", mean_ms: 290},
              {name: "no-installs", mean_ms: 260}, {name: "no-rehash", mean_ms: 230}, {name: "all", mean_ms: 180}],
  brew_shellenv: {mean_ms: 8}}' > $out/outside/real.json

local impl
for impl in zsh zsh-opt fallback rust; do
  jq -n --arg i $impl '{impl: $i, passed: 2, failed: 0, skipped: 1, real_dotfiles: false,
    tests: [{file: "cache", test: "test_sample_one", status: "pass"},
            {file: "cache", test: "test_sample_two", status: "pass"},
            {file: "parity", test: "test_sample_parity", status: (if $i == "rust" then "pass" else "skip" end)}]}' \
    > $out/tests/$impl.json
done
