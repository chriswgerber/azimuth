#!/bin/zsh -f
# Benchmark one azimuth variant on one fixture.
#
# Variants:
#   zsh           frozen pre-port main.zsh (baseline)
#   zsh-opt       baseline plus the pure-zsh startup rewrites (bench/variants/zsh-opt)
#   gen           current repo: init.zsh doing discovery, no azimuth binary
#   gen-resolved  current repo: init.zsh with a fresh init.resolved.zsh, no binary
#   gen-rust      gen-resolved with the azimuth binary on PATH
#
# Fixtures:
#   synth  bench/fixture/gen.zsh, 20 projects x 5 functions
#   real   APFS clones of ~/.dotfiles and the dotfiles cache, started through
#          the user's own ~/.zshrc (bench/lib/startup.zsh). Nothing outside
#          the clone is written.
#
# Steady state: before the warm measurements, every .zwc a long-lived machine
# would have is built (az_env_precompile). --no-zwc skips this to measure a
# new machine where the baseline's zcompile bug means they never exist.
#
# Measures:
#   cold      first start in a fresh env (no compdump, no .zwc, no symlinks)
#   startup   hyperfine 'zsh -i -c exit' (warm): wall, user, system, peak RSS
#   zsh-bench first prompt and command lag in a pty (bench/.build/tools/zsh-bench)
#   zprof     functions with the highest total time during startup (median of samples)
#   memory    peak RSS (/usr/bin/time -l) and RSS of the shell after startup (ps)
#   percall   mean latency per library function (bench/lib/percall.zsh)
#
# Output: bench/results/<variant>/<fixture>[-nozwc].json
#
# Usage: zsh bench/run.zsh --variant zsh [--fixture synth|real] [--runs 50] [--quick] [--no-zwc]

emulate -L zsh
setopt extended_glob pipe_fail
zmodload zsh/datetime

local root=${0:A:h:h}
AZ_REPO=$root
source $root/bench/lib/sandbox.zsh
source $root/bench/lib/startup.zsh

local variant=zsh fixture=synth runs=50 warmup=5 cold=5 quick=0 nozwc=0 out_dir=$root/bench/results
while (( $# )); do
  case $1 in
    --variant) variant=$2; shift 2 ;;
    --fixture) fixture=$2; shift 2 ;;
    --runs)    runs=$2; shift 2 ;;
    --out)     out_dir=$2; shift 2 ;;
    --no-zwc)  nozwc=1; shift ;;
    --quick)   quick=1 runs=10 warmup=2 cold=2; shift ;;
    *) print -u2 "unknown option: $1"; exit 2 ;;
  esac
done

# ---- tools ------------------------------------------------------------------
local -a missing
local t
for t in hyperfine jq; do (( $+commands[$t] )) || missing+=($t); done
if (( $#missing )); then
  print -u2 "missing tools: $missing"
  print -u2 "install with: brew install $missing"
  exit 1
fi
local zb=$root/bench/.build/tools/zsh-bench/zsh-bench
[[ -x $zb ]] || print -u2 "note: zsh-bench not found; to enable: git clone https://github.com/romkatv/zsh-bench $root/bench/.build/tools/zsh-bench"

# ---- variant and fixture ----------------------------------------------------
local B=$root/bench/.build lib mode=main
case $variant in
  zsh|zsh-opt) lib=$(az_variant_build $variant) || exit 1 ;;
  gen|gen-resolved|gen-rust)
    lib=$(az_variant_build new $B/variants/$variant) || exit 1
    [[ $variant != gen-rust ]] && rm -f -- $lib/libexec/azimuth
    [[ $variant == gen-rust && ! -x $lib/libexec/azimuth ]] && { print -u2 "gen-rust needs libexec/azimuth (make rust)"; exit 1 }
    # New machines use the files printed by -dot-azimuth-bootstrap. The real
    # dotfiles keep the user's own ~/.zshrc, which reaches -dot-main.
    [[ $fixture == synth ]] && mode=bootstrap ;;
  *) print -u2 "unknown variant: $variant"; exit 2 ;;
esac

local name=$fixture$( (( nozwc )) && print -- -nozwc )
# Env per variant and result name, so a --no-zwc run doesn't replace the
# steady-state env that bench/compare.zsh uses.
local fx env=$B/env.noindex/$variant-$name
case $fixture in
  synth)
    fx=$B/fixture-synth
    [[ -f $fx/config.zsh ]] || zsh $root/bench/fixture/gen.zsh $fx 20 5 >/dev/null ;;
  real) ;;
  *) print -u2 "unknown fixture: $fixture"; exit 2 ;;
esac

function _env_create() {
  # Create a fresh env for this variant and fixture.
  if [[ $fixture == real ]]; then
    az_env_new_real $env $lib || exit 1
  else
    az_env_new $env $lib $fx $mode || exit 1
  fi
  if [[ $variant == gen-resolved || $variant == gen-rust ]]; then
    # Non-interactive `zsh -f`, so no compinit runs and the env stays cold
    # for the first timed start.
    az_env_run $env env DOTFILES_DIR=$env/dotfiles \
      zsh -fc 'source "$AZ_LIB/main.zsh" && -dot-init-compile' >/dev/null 2>&1
    [[ -f $env/dotfiles/.azimuth/init.resolved.zsh ]] \
      || { print -u2 "-dot-init-compile did not write $env/dotfiles/.azimuth/init.resolved.zsh"; exit 1 }
  fi
  return 0
}

mkdir -p -- $out_dir/$variant
local result=$out_dir/$variant/$name.json tmp=$B/tmp-$variant-$name
rm -rf -- $tmp && mkdir -p -- $tmp
print -r -- "== bench variant=$variant fixture=$name runs=$runs"

# ---- cold first start -----------------------------------------------------------
local -a cold_ms
local i t0
for (( i = 1; i <= cold; i++ )); do
  _env_create
  t0=$EPOCHREALTIME
  az_env_run $env zsh -i -c exit >/dev/null 2>&1
  cold_ms+=( $(( (EPOCHREALTIME - t0) * 1000 )) )
done
print -r -- "   cold: ${(j:, :)${cold_ms[@]%.*}} ms"

# ---- warm startup (hyperfine) -------------------------------------------------
_env_create
(( nozwc )) || az_env_precompile $env
local cmd="${(j: :)${(qq@)${(@f)$(az_env_cmd $env)}}} zsh -i -c exit"
hyperfine -N --warmup $warmup --runs $runs --export-json $tmp/hyperfine.json "$cmd" >/dev/null 2>$tmp/hyperfine.err \
  || { print -u2 "hyperfine failed:"; cat $tmp/hyperfine.err >&2; exit 1 }
# hyperfine 2.x JSON: results[0].summary.<metric>.{mean,stddev,median,min,max}
# and results[0].measurements[].<metric>.value
print -r -- "   warm: $(jq -r '.results[0].summary.time_wall_clock | "\(.mean*1000|floor) ms mean, \(.stddev*1000*10|floor/10) ms sd"' $tmp/hyperfine.json)"

# ---- zsh-bench (pty, first prompt lag) ----------------------------------------
print -r -- 'null' > $tmp/zsh-bench.json
if [[ -x $zb ]]; then
  local zb_iters=$(( quick ? 4 : 16 ))
  if az_env_run $env $zb --iters $zb_iters --login no --git no --raw > $tmp/zsh-bench.raw 2>$tmp/zsh-bench.err; then
    # Raw output: one "name=( values )" line per metric, values in ms. Keep
    # the median of each.
    zsh -fc '
      setopt extended_glob
      typeset -A m; local line k
      while IFS= read -r line; do
        [[ $line == (#b)([a-z_]##)=\((*)\) ]] || continue
        k=$match[1]; local -a vals=(${=match[2]})
        (( $#vals )) || continue
        vals=(${(on)vals})
        m[$k]=$vals[$(( ($#vals + 1) / 2 ))]
      done < $1
      local -a parts; for k in ${(ok)m}; do parts+=("\"$k\":${m[$k]}"); done
      print -r -- "{${(j:,:)parts}}"' _ $tmp/zsh-bench.raw > $tmp/zsh-bench.json 2>/dev/null \
      || print -r -- 'null' > $tmp/zsh-bench.json
    print -r -- "   zsh-bench: first_prompt_lag $(jq -r '.first_prompt_lag_ms' $tmp/zsh-bench.json) ms, command_lag $(jq -r '.command_lag_ms' $tmp/zsh-bench.json) ms"
  else
    print -u2 "   zsh-bench failed (see $tmp/zsh-bench.err)"
  fi
fi

# ---- zprof --------------------------------------------------------------------
mkdir -p -- $env/zprof
[[ -f $env/home/.zshenv ]] && print -r -- "source ${(q)env}/home/.zshenv" > $env/zprof/.zshenv
print -r -- "zmodload zsh/zprof
ZDOTDIR=${(q)env}/home
source ${(q)env}/home/.zshrc" > $env/zprof/.zshrc
local zprof_samples=$(( quick ? 3 : 10 ))
: > $tmp/zprof.tsv
for (( i = 1; i <= zprof_samples; i++ )); do
  az_env_run $env env ZDOTDIR=$env/zprof zsh -i -c "zprof > ${(q)tmp}/zprof.$i.txt" >/dev/null 2>&1
  # First table rows: "num) calls total total/call total% self self/call self% name"
  awk '/^ *[0-9]+\)/ && !seen[$NF]++ { printf "%s\t%s\t%s\t%s\n", $NF, $2, $3, $6 }' $tmp/zprof.$i.txt >> $tmp/zprof.tsv
done
jq -R -s -c '
  split("\n") | map(select(length > 0) | split("\t")) |
  group_by(.[0]) | map({
    name: .[0][0],
    calls: (.[0][1] | tonumber),
    total_ms: (map(.[2] | tonumber) | sort | .[(length / 2 | floor)]),
    self_ms:  (map(.[3] | tonumber) | sort | .[(length / 2 | floor)])
  }) | sort_by(-.total_ms) | .[0:20]' $tmp/zprof.tsv > $tmp/zprof.json

# ---- memory -------------------------------------------------------------------
local mem_samples=$(( quick ? 3 : 10 ))
local -a peak_kb rss_kb
for (( i = 1; i <= mem_samples; i++ )); do
  # macOS /usr/bin/time -l reports max RSS in bytes.
  peak_kb+=( $(az_env_run $env /usr/bin/time -l zsh -i -c exit 2>&1 >/dev/null | awk '/maximum resident set size/ { printf "%d", $1 / 1024 }') )
  # The trailing `; :` stops zsh from exec'ing ps in place of the shell,
  # which would make ps measure itself.
  rss_kb+=( $(az_env_run $env zsh -i -c 'ps -o rss= -p $$; :' 2>/dev/null | tail -1 | tr -d ' ') )
done
print -r -- "   memory: peak ${peak_kb[1]} KB, after startup ${rss_kb[1]} KB (first sample)"

# ---- per-call -----------------------------------------------------------------
local scale=$(( quick ? 1 : 2 ))
az_env_run $env zsh -i -c "source ${(q)root}/bench/lib/percall.zsh; az_percall $scale" 2>/dev/null \
  | grep '^{' > $tmp/percall.jsonl
print -r -- "   percall: $(wc -l < $tmp/percall.jsonl | tr -d ' ') functions"

# ---- process start cost (binary variants) ---------------------------------------
print -r -- '[]' > $tmp/spawn.json
if [[ -x $lib/libexec/azimuth && $variant == gen-rust ]]; then
  hyperfine -N --warmup 10 --runs $(( quick ? 50 : 300 )) --export-json $tmp/spawn-hf.json \
    -n azimuth-version "$lib/libexec/azimuth --version" \
    -n zsh-f-true "/bin/zsh -fc true" \
    -n true "/usr/bin/true" >/dev/null 2>&1 \
    && jq -c '["azimuth --version", "zsh -fc true", "/usr/bin/true"] as $n
         | [.results | to_entries[] | {name: $n[.key], mean_us: (.value.summary.time_wall_clock.mean * 1e6),
            peak_rss_kb: (.value.summary.memory_peak_resident.median / 1024)}]' \
         $tmp/spawn-hf.json > $tmp/spawn.json
  print -r -- "   spawn: $(jq -r 'map("\(.name) \(.mean_us|floor) us") | join(", ")' $tmp/spawn.json)"
fi

# ---- metadata and result ------------------------------------------------------
jq -n \
  --arg variant $variant --arg fixture $name --argjson precompiled $(( ! nozwc )) \
  --arg date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --arg macos "$(sw_vers -productVersion) ($(sw_vers -buildVersion))" \
  --arg model "$(sysctl -n hw.model)" --arg cpu "$(sysctl -n machdep.cpu.brand_string)" \
  --arg ncpu "$(sysctl -n hw.ncpu)" \
  --arg zsh "$(zsh --version)" \
  --arg rustc "$(rustc --version 2>/dev/null || print none)" \
  --arg hyperfine "$(hyperfine --version)" \
  --arg commit "$(git -C $root rev-parse --short HEAD)$(git -C $root diff --quiet HEAD -- lib main.zsh init.zsh src 2>/dev/null || print -n '+dirty')" \
  --argjson runs $runs \
  --argjson cold "[${(j:,:)cold_ms}]" \
  --argjson peak "[${(j:,:)peak_kb}]" \
  --argjson rss "[${(j:,:)rss_kb}]" \
  --slurpfile hf $tmp/hyperfine.json \
  --slurpfile zb $tmp/zsh-bench.json \
  --slurpfile zp $tmp/zprof.json \
  --slurpfile pc <(jq -s '.' $tmp/percall.jsonl) \
  --slurpfile sp $tmp/spawn.json \
  '{
    schema: 1,
    variant: $variant, fixture: $fixture, precompiled: ($precompiled == 1),
    meta: {date: $date, macos: $macos, model: $model, cpu: $cpu, ncpu: ($ncpu|tonumber),
           zsh: $zsh, rustc: $rustc, hyperfine: $hyperfine, commit: $commit},
    startup: ($hf[0].results[0] as $r | $r.summary as $s | {
      runs: $runs,
      mean_ms: ($s.time_wall_clock.mean * 1000),
      stddev_ms: ($s.time_wall_clock.stddev * 1000),
      median_ms: ($s.time_wall_clock.median * 1000),
      p95_ms: ([$r.measurements[].time_wall_clock.value] | sort | .[((length * 0.95) | floor)] * 1000),
      min_ms: ($s.time_wall_clock.min * 1000),
      user_ms: ($s.time_user.mean * 1000),
      system_ms: ($s.time_system.mean * 1000),
      instructions: $s.instructions.mean,
      peak_rss_kb: ($s.memory_peak_resident.median / 1024),
      cold_ms: $cold
    }),
    zsh_bench: $zb[0],
    zprof: $zp[0],
    memory: {peak_rss_kb: $peak, rss_after_startup_kb: $rss},
    percall: $pc[0],
    spawn: $sp[0]
  }' > $result
print -r -- "   wrote ${result#$root/}"
