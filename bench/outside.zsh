#!/bin/zsh -f
# Startup costs outside azimuth, measured on APFS clones of the real
# dotfiles with the current library (no binary).
#
#   files     self time per sourced file, from xtrace timestamps (median of 3).
#             xtrace adds overhead, so use these for ranking, not absolute ms.
#   hooks     mean time of each precmd/preexec function (runs on every command)
#   ablations warm startup (hyperfine) with one change to the cloned dotfiles:
#               as-is, ZSH_DEBUG off, no extra compinit in init.zsh,
#               no plugin/repo installs at startup, no pyenv/rbenv rehash,
#               all of them
#   brew      `brew shellenv` alone (what templates/zprofile.tmpl runs)
#
# Output: bench/results/outside/real.json
# Usage:  zsh bench/outside.zsh [--runs 30]

emulate -L zsh
setopt extended_glob pipe_fail
zmodload zsh/datetime

local root=${0:A:h:h}
AZ_REPO=$root
source $root/bench/lib/sandbox.zsh
source $root/bench/lib/startup.zsh

local runs=30
[[ $1 == --runs ]] && runs=$2

local B=$root/bench/.build out_dir=$root/bench/results/outside
local lib=$(az_variant_build new $B/variants/outside) || exit 1
rm -f -- $lib/libexec/azimuth
local env=$B/env.noindex/outside-real tmp=$B/tmp-outside
rm -rf -- $tmp && mkdir -p -- $tmp $out_dir
az_env_new_real $env $lib || exit 1
az_env_precompile $env
cp -cR $env/dotfiles $tmp/dotfiles.pristine
az_env_run $env zsh -i -c exit >/dev/null 2>&1   # first start (links, compdump)
print -r -- "== outside: $env"

# ---- files: xtrace self time ----------------------------------------------------
mkdir -p -- $env/xtrace
print -r -- "zmodload zsh/datetime
ZDOTDIR=${(q)env}/home
PS4=\$'+%D{%s.%9.}\t%x\t> '
exec 3>&2 2>${(q)tmp}/xtrace.\$AZ_XT_RUN
setopt xtrace
source ${(q)env}/home/.zshrc
unsetopt xtrace
exec 2>&3 3>&-" > $env/xtrace/.zshrc
local i
for i in 1 2 3; do
  az_env_run $env env ZDOTDIR=$env/xtrace AZ_XT_RUN=$i zsh -i -c exit >/dev/null 2>&1
  # Self time: the gap to the next trace line belongs to the current line's file.
  awk -F'\t' -v env="$env" '
    /^\++[0-9]+\.[0-9]+\t/ {
      ts = $1; sub(/^\++/, "", ts)
      if (prev_ts != "") self[prev_f] += ts - prev_ts
      prev_ts = ts; prev_f = $2
    }
    END { for (f in self) { g = f; gsub(env, "", g); printf "%s\t%.3f\n", g, self[f] * 1000 } }
  ' $tmp/xtrace.$i > $tmp/files.$i.tsv
done
cat $tmp/files.*.tsv | jq -R -s -c '
  split("\n") | map(select(length > 0) | split("\t")) | group_by(.[0])
  | map({file: .[0][0], self_ms: (map(.[1] | tonumber) | sort | .[(length / 2 | floor)])})
  | sort_by(-.self_ms)' > $tmp/files.json
print -r -- "   files: $(jq 'length' $tmp/files.json) traced; top: $(jq -r '.[0:3] | map("\(.file|split("/")|.[-2:]|join("/")) \(.self_ms|floor)ms") | join(", ")' $tmp/files.json)"

# ---- hooks ------------------------------------------------------------------------
az_env_run $env zsh -i -c '
  zmodload zsh/datetime
  local f t0 i n=20
  for f in $precmd_functions $preexec_functions; do
    (( ${+functions[$f]} )) || continue
    t0=$EPOCHREALTIME
    for (( i = 0; i < n; i++ )); do $f "true" "true" "true" >/dev/null 2>&1; done
    printf "{\"hook\":\"%s\",\"kind\":\"%s\",\"mean_ms\":%.3f}\n" $f \
      ${${precmd_functions[(Ie)$f]:#0}:+precmd}${${${precmd_functions[(Ie)$f]}:#<1->}:+preexec} \
      $(( (EPOCHREALTIME - t0) * 1000 / n ))
  done' 2>/dev/null | grep '^{' | jq -s -c 'sort_by(-.mean_ms)' > $tmp/hooks.json
print -r -- "   hooks: $(jq -r 'map("\(.hook) \(.mean_ms*10|floor/10)ms") | join(", ")' $tmp/hooks.json)"

# ---- ablations ----------------------------------------------------------------------
function _reset() { rm -rf -- $env/dotfiles && cp -cR $tmp/dotfiles.pristine $env/dotfiles }
function _no_debug()    { sed -i '' 's/^export ZSH_DEBUG=1/# &/' $env/dotfiles/config.zsh }
function _no_compinit() { sed -i '' 's/^compinit$/# &/' $env/dotfiles/init.zsh }
function _no_installs() {
  # Installs belong in setup and upgrade scripts. Keep the plugins list the
  # same by replacing -dot-github-plugin-add with the append it did.
  local f
  for f in $env/dotfiles/config.zsh $env/dotfiles/*/init.zsh(N); do
    sed -i '' -E \
      -e 's|^-dot-github-plugin-add [^/ ]+/([^ ]+)$|plugins=($plugins \1)|' \
      -e 's|^(-dot-github-repo-install .*)$|# \1|' \
      -e 's|^(-dot-omz-install)$|# \1|' $f
  done
}
local cache_dir=$env/home/Library/Caches/$AZ_REAL_CACHE_NAME
cp -c $cache_dir/*.sh(N) $tmp/ 2>/dev/null
function _no_rehash() {
  # What `pyenv init - --no-rehash zsh` and `rbenv init - --no-rehash zsh`
  # would write: the same scripts without the rehash on every startup.
  sed -i '' -E 's/^(command (pyenv|rbenv|jenv) rehash.*)$/# \1/; s/^((pyenv|rbenv|jenv) rehash.*)$/# \1/' \
    $cache_dir/{pyenv,rbenv,jenv}.sh(N)
}
function _reset_cache() { cp -c $tmp/*.sh(N) $cache_dir/ }
function _all() { _no_debug; _no_compinit; _no_installs; _no_rehash }

local -a ab_rows
local ab
for ab in as-is no-debug no-compinit no-installs no-rehash all; do
  _reset; _reset_cache
  case $ab in
    no-debug)    _no_debug ;;
    no-compinit) _no_compinit ;;
    no-installs) _no_installs ;;
    no-rehash)   _no_rehash ;;
    all)         _all ;;
  esac
  az_env_run $env zsh -i -c exit >/dev/null 2>&1
  local cmd="${(j: :)${(qq@)${(@f)$(az_env_cmd $env)}}} zsh -i -c exit"
  hyperfine -N --warmup 3 --runs $runs --export-json $tmp/ab-$ab.json "$cmd" >/dev/null 2>&1 || { print -u2 "hyperfine failed: $ab"; exit 1 }
  ab_rows+=( "$(jq -c --arg n $ab '.results[0].summary | {name: $n, mean_ms: (.time_wall_clock.mean * 1000), stddev_ms: (.time_wall_clock.stddev * 1000), system_ms: (.time_system.mean * 1000)}' $tmp/ab-$ab.json)" )
  print -r -- "   ablation $ab: $(jq -r '.mean_ms|floor' <<< ${ab_rows[-1]}) ms"
done
_reset; _reset_cache
print -r -- "[${(j:,:)ab_rows}]" > $tmp/ablations.json

# ---- brew shellenv ------------------------------------------------------------------
print -r -- 'null' > $tmp/brew.json
local brew_bin=/opt/homebrew/bin/brew
[[ -x $brew_bin ]] || brew_bin=/usr/local/bin/brew
if [[ -x $brew_bin ]]; then
  hyperfine -N --warmup 2 --runs 10 --export-json $tmp/brew-hf.json "$brew_bin shellenv" >/dev/null 2>&1 \
    && jq -c '.results[0].summary.time_wall_clock | {mean_ms: (.mean * 1000)}' $tmp/brew-hf.json > $tmp/brew.json
  print -r -- "   brew shellenv: $(jq -r '.mean_ms|floor' $tmp/brew.json) ms"
fi

jq -n --arg date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --slurpfile files $tmp/files.json --slurpfile hooks $tmp/hooks.json \
  --slurpfile ab $tmp/ablations.json --slurpfile brew $tmp/brew.json \
  '{schema: 1, date: $date, files: $files[0], hooks: $hooks[0], ablations: $ab[0], brew_shellenv: $brew[0]}' \
  > $out_dir/real.json
print -r -- "   wrote ${out_dir#$root/}/real.json"
