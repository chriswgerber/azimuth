#!/bin/zsh -f
# Interleaved startup comparison. Starts each variant's env (left by
# bench/run.zsh) in round-robin order, rotating which variant goes first.
# Background load (other apps, indexing) then falls on every variant
# equally, which hyperfine's one-variant-at-a-time runs can't promise.
#
# Output: bench/results/compare/<fixture>.json
# Usage:  zsh bench/compare.zsh [--fixture real] [--rounds 40]

emulate -L zsh
zmodload zsh/datetime
local root=${0:A:h:h}
AZ_REPO=$root
source $root/bench/lib/startup.zsh

local fixture=real rounds=40
while (( $# )); do
  case $1 in
    --fixture) fixture=$2; shift 2 ;;
    --rounds)  rounds=$2; shift 2 ;;
    *) print -u2 "unknown option: $1"; exit 2 ;;
  esac
done

local -a variants=(zsh zsh-opt gen gen-resolved gen-rust) present
local v env
for v in $variants; do
  env=$root/bench/.build/env.noindex/$v-$fixture
  [[ -f $env/.kind ]] && present+=($v) || print -u2 "skipping $v: no env (run bench/run.zsh --variant $v --fixture $fixture)"
done
(( $#present )) || exit 1

typeset -A samples
for v in $present; do
  az_env_run $root/bench/.build/env.noindex/$v-$fixture zsh -i -c exit >/dev/null 2>&1   # warm
done
local -i r k n=$#present
local t0 ms
for (( r = 0; r < rounds; r++ )); do
  for (( k = 0; k < n; k++ )); do
    v=$present[$(( (r + k) % n + 1 ))]
    env=$root/bench/.build/env.noindex/$v-$fixture
    t0=$EPOCHREALTIME
    az_env_run $env zsh -i -c exit >/dev/null 2>&1
    ms=$(( (EPOCHREALTIME - t0) * 1000 ))
    samples[$v]+="$ms "
  done
done

mkdir -p $root/bench/results/compare
local -a parts
for v in $present; do
  parts+=("$(print -r -- ${=samples[$v]} | tr ' ' '\n' | jq -s -c --arg v $v '
    sort as $s | {variant: $v, n: ($s|length), median_ms: $s[($s|length)/2|floor],
    p95_ms: $s[(($s|length)*0.95)|floor], mean_ms: (add/length), min_ms: $s[0]}')")
done
print -r -- "{\"fixture\":\"$fixture\",\"rounds\":$rounds,\"results\":[${(j:,:)parts}]}" | jq '.' \
  > $root/bench/results/compare/$fixture.json
jq -r '.results[] | "\(.variant)\tmedian \(.median_ms|floor) ms\tp95 \(.p95_ms|floor) ms"' \
  $root/bench/results/compare/$fixture.json | column -t -s $'\t'
