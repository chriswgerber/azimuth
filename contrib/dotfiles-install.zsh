#!/bin/zsh -f
#===============================================================================
# Set up a Mac with the dotfiles, Azimuth, and the azimuth binary.
#
# Copy this file into the dotfiles repo as `install`. Then, either:
#
#   From a clone:     zsh ~/.dotfiles/install [options]
#   Before cloning:   zsh -c "$(curl -fsSL <raw URL of install>)" install [options]
#
# Use `zsh -c "$(curl ...)"`, not `curl ... | zsh`: piping takes over stdin,
# so the Homebrew installer can't ask for your password.
#
# Steps (each is skipped when already done, so it's safe to run again):
#   1. Xcode Command Line Tools (git).
#   2. Homebrew.                                     (skip: --no-brew)
#   3. The dotfiles: use this clone, or clone DOTFILES_REPO.
#   4. Azimuth: clone, or fast-forward, ${DOT_CACHE_DIR}/azimuth.
#   5. The azimuth binary: download the release; build it with cargo
#      if that fails; otherwise continue without it (every command has a zsh
#      fallback).                                    (skip: --no-bin)
#   6. ~/.zshenv, ~/.zprofile, ~/.zshrc from -dot-azimuth-bootstrap. A file
#      that differs is kept as FILE.bak.EPOCH first.
#   7. Brewfile packages.                            (only with --bundle)
#   8. First shell start (clones plugins, builds the completion dump), then
#      -dot-init-compile.
#
# Options:
#   --dotfiles DIR  Dotfiles location (default: this script's clone, or ~/.dotfiles)
#   --cache DIR     DOT_CACHE_DIR (default ~/Library/Caches/com.chriswgerber.dotfiles)
#   --bundle        Also run `brew bundle install` on DIR/brew/Brewfile
#   --no-brew       Don't install Homebrew
#   --no-bin        Don't install the azimuth binary
#
# Environment:
#   DOTFILES_REPO        default https://github.com/chriswgerber/dotfiles.git
#   AZIMUTH_REPO_URL     default https://github.com/chriswgerber/azimuth.git
#   AZIMUTH_RELEASE_URL  passed to -dot-azimuth-bin-install
#===============================================================================

emulate zsh
setopt extended_glob
zmodload zsh/datetime

local repo_dotfiles=${DOTFILES_REPO:-https://github.com/chriswgerber/dotfiles.git}
local repo_azimuth=${AZIMUTH_REPO_URL:-https://github.com/chriswgerber/azimuth.git}
local cache=${HOME}/Library/Caches/com.chriswgerber.dotfiles
local dot="" bundle=0 brew=1 bin=1
local -a backups notes

function say()  { print -r -- "==> $*" }
function note() { notes+=("$*"); print -r -- "    note: $*" }
function die()  { print -u2 -r -- "install: $*"; exit 1 }

# A clone this script runs from (zsh install, not zsh -c or a pipe).
local self=${${(%):-%x}:A}
[[ -f $self && -f ${self:h}/config.zsh ]] && dot=${self:h}

while (( $# )); do
  case $1 in
    --dotfiles) dot=${2:A}; shift 2 ;;
    --cache)    cache=${2:A}; shift 2 ;;
    --bundle)   bundle=1; shift ;;
    --no-brew)  brew=0; shift ;;
    --no-bin)   bin=0; shift ;;
    -h|--help)  sed -n '2,/^#====/p' ${self:-/dev/null} 2>/dev/null | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option: $1 (see the comment at the top of this script)" ;;
  esac
done
[[ -n $dot ]] || dot=$HOME/.dotfiles
local az=$cache/azimuth

# ---- 1. Command Line Tools --------------------------------------------------
say "Command Line Tools"
if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install 2>/dev/null
  die "finish installing the Command Line Tools in the dialog, then run this again"
fi

# ---- 2. Homebrew --------------------------------------------------------------
local brew_bin=""
for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do [[ -x $b ]] && { brew_bin=$b; break }; done
if (( brew )); then
  say "Homebrew"
  if [[ -z $brew_bin ]]; then
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" \
      || die "the Homebrew installer failed"
    for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do [[ -x $b ]] && { brew_bin=$b; break }; done
    [[ -n $brew_bin ]] || die "Homebrew installed, but no brew in /opt/homebrew or /usr/local"
  else
    print -r -- "    already installed: $brew_bin"
  fi
fi
[[ -n $brew_bin ]] && eval "$($brew_bin shellenv)"

# ---- 3. Dotfiles --------------------------------------------------------------
say "Dotfiles: $dot"
local -a dot_entries=( $dot/*(DN[1]) )   # no globbing inside [[ ]]
if [[ -f $dot/config.zsh ]]; then
  # A working copy may have local changes, so it's never pulled here.
  print -r -- "    already present"
elif (( $#dot_entries )); then
  die "$dot exists and isn't empty, but has no config.zsh"
else
  git clone "$repo_dotfiles" "$dot" || die "could not clone $repo_dotfiles"
fi
export DOTFILES_DIR=$dot DOT_CACHE_DIR=$cache

# ---- 4. Azimuth ---------------------------------------------------------------
say "Azimuth: $az"
if [[ -d $az/.git ]]; then
  git -C "$az" pull --ff-only --quiet || note "could not fast-forward $az; using it as it is"
elif [[ -e $az ]]; then
  die "$az exists but isn't a git checkout; move it away and run this again"
else
  mkdir -p -- "$cache" && git clone --quiet "$repo_azimuth" "$az" || die "could not clone $repo_azimuth"
fi
source "$az/main.zsh" || die "could not load $az/main.zsh"
(( ${+functions[-dot-azimuth-bootstrap]} )) \
  || die "$az ($(git -C $az log -1 --format='%h %cs' 2>/dev/null)) has no -dot-azimuth-bootstrap; it needs a newer Azimuth"

# ---- 5. Binary ----------------------------------------------------------------
if (( bin )); then
  say "azimuth binary"
  if -dot-azimuth-bin-install; then
    :
  elif (( ${+commands[cargo]} )); then
    print -r -- "    no release to download; building with cargo"
    make -C "$az" rust >/dev/null || note "cargo build failed; continuing without the binary"
  else
    note "no release and no cargo; continuing without the binary (commands use their zsh versions)"
  fi
  [[ -x $az/libexec/azimuth ]] && print -r -- "    $($az/libexec/azimuth --version)"
fi

# ---- 6. Shell startup files ---------------------------------------------------
say "Shell startup files"
local name dest new
for name in zshenv zprofile zshrc; do
  dest=$HOME/.$name new=$HOME/.$name.azimuth-new
  -dot-azimuth-bootstrap $name --dotfiles "$dot" --cache "$cache" > $new \
    || { rm -f -- $new; die "-dot-azimuth-bootstrap $name failed" }
  if [[ -f $dest && ! -L $dest ]] && cmp -s $new $dest; then
    rm -f -- $new
    print -r -- "    unchanged: ~/.$name"
    continue
  fi
  if [[ -e $dest || -L $dest ]]; then
    # Renaming keeps a symlinked dotfile as the link it was.
    mv -- $dest $dest.bak.$EPOCHSECONDS || die "could not back up $dest"
    backups+=($dest.bak.$EPOCHSECONDS)
  fi
  mv -- $new $dest || die "could not write $dest"
  print -r -- "    wrote: ~/.$name"
done

# ---- 7. Brewfile --------------------------------------------------------------
if (( bundle )); then
  say "Brewfile packages"
  [[ -n $brew_bin ]] || die "--bundle needs Homebrew"
  -dot-brew-bundle-install "$dot/brew/Brewfile" || note "brew bundle install reported errors"
fi

# ---- 8. First start -----------------------------------------------------------
say "First shell start"
# A clean login shell reads the new files, as a new terminal would.
local -a shell_env=(env -i HOME=$HOME USER=$USER LOGNAME=${LOGNAME:-$USER} SHELL=/bin/zsh
  TERM=${TERM:-xterm-256color} LANG=${LANG:-en_US.UTF-8} TMPDIR=${TMPDIR:-/tmp}
  PATH=/usr/bin:/bin:/usr/sbin:/sbin
  ${AZIMUTH_RELEASE_URL:+AZIMUTH_RELEASE_URL=$AZIMUTH_RELEASE_URL})
$shell_env AZIMUTH_NO_HINT=1 zsh -l -i -c 'true; -dot-init-compile' \
  || note "the first start reported errors; open a new terminal to see them"

if [[ -d $dot/.git ]] && ! git -C "$dot" check-ignore -q .azimuth/init.resolved.zsh; then
  note "add '.azimuth/' to $dot/.gitignore (machine-specific startup list)"
fi
if [[ "$(dscl . -read /Users/$USER UserShell 2>/dev/null)" != *zsh ]]; then
  note "your login shell isn't zsh; change it with: chsh -s /bin/zsh"
fi

# ---- Summary ------------------------------------------------------------------
say "Done. Open a new terminal."
if (( $#backups )); then
  print -r -- "    Replaced files were kept; copy anything you still need from them:"
  print -rl -- "      "${^backups}
fi
(( $#notes )) && print -rl -- "    Notes:" "      - "${^notes}
exit 0
