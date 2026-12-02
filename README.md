# Azimuth

ZSH Dotfile library.

```zsh
# Clone repo into cache or lib directory
source "~/Library/Caches/com.chriswgerber.azimuth/main.zsh"

# Set directory that has dotfiles
DOTFILES_DIR="${HOME}/.dotfiles"

# Run main
-dot-main ${DOTFILES_DIR}"
```

## New machine

Only `git` and zsh are needed. The Rust binary is optional.

```zsh
git clone https://github.com/chriswgerber/azimuth.git ~/Library/Caches/com.chriswgerber.azimuth
source ~/Library/Caches/com.chriswgerber.azimuth/main.zsh
export DOTFILES_DIR=~/.dotfiles            # or pass --dotfiles DIR to each call
-dot-azimuth-bootstrap zshenv   > ~/.zshenv
-dot-azimuth-bootstrap zprofile > ~/.zprofile
-dot-azimuth-bootstrap zshrc    > ~/.zshrc
-dot-azimuth-bin-install                   # optional: faster -dot-help and maintenance commands
```

`-dot-azimuth-bootstrap <name>` prints one file per zsh startup phase, rendered from `templates/`, and writes nothing itself:

| File | Read by | Contents |
|---|---|---|
| `.zshenv` | every zsh, including scripts | `DOTFILES_DIR`, `DOT_CACHE_DIR`, `ZSH_CACHE_DIR`, `ZSH_COMPDUMP` |
| `.zprofile` | login shells | `brew shellenv` |
| `.zshrc` | interactive shells | `source main.zsh`, then `-dot-main` |

### One-step install from the dotfiles repo

`contrib/dotfiles-install.zsh` does all of the above. Copy it into the dotfiles repo as `install`; it replaces the older script there. It installs the Command Line Tools and Homebrew if missing, clones the dotfiles (or uses the clone it's run from), clones Azimuth into `$DOT_CACHE_DIR/azimuth`, installs the binary (release download, else `cargo` build, else the zsh fallbacks), writes the three startup files with backups of any that differ, and starts a shell once to finish setup. Running it again changes nothing.

```zsh
zsh ~/.dotfiles/install                          # from a clone
zsh -c "$(curl -fsSL <raw URL>/install)" install # before cloning (not `curl | zsh`)
```

Options: `--dotfiles DIR`, `--cache DIR`, `--bundle` (also install the Brewfile), `--no-brew`, `--no-bin`.

The shell truncates the target before the command runs, so on an error (exit status 1 or 2, message on stderr) the file is left empty. To keep the old file until the new one is ready, render to a temporary file first: `-dot-azimuth-bootstrap zshrc > ~/.zshrc.new && mv ~/.zshrc.new ~/.zshrc`. These files are per machine and aren't committed.

## Faster startup (optional)

`-dot-init-compile` writes `$DOTFILES_DIR/.azimuth/init.resolved.zsh`, the list of startup files for this machine. `-dot-main` uses it while it's newer than every project directory, and otherwise finds the files itself and prints a hint (set `AZIMUTH_NO_HINT=1` to hide it). Add `.azimuth/` to your dotfiles `.gitignore`. `-dot-azimuth-update` runs it for you.

## The `azimuth` binary

Ported commands (`-dot-help`, `-dot-symlink-update`, the cache, fpath, git, and brew commands) run `libexec/azimuth` when it's installed, and their zsh bodies (`-dot-<name>-zsh`) otherwise. Set `AZIMUTH_IMPL=zsh` to force the zsh bodies.

- Install a release: `-dot-azimuth-bin-install [tag]` (checks the SHA-256 and that the binary runs; keeps the old one on any failure)
- Build from source: `make rust`
- Release: push a `v*` tag matching `src/Cargo.toml`; `.github/workflows/release.yml` publishes a universal macOS binary.

## Development

```zsh
make main.zsh init.zsh     # regenerate the committed generated files
make check-generated       # fail if they're out of date (CI runs this)
make test IMPL=zsh         # tests: zsh (pre-port baseline), zsh-opt, fallback, rust
make rust-test             # Rust unit tests
make bench VARIANT=gen FIXTURE=synth
make bench-all report      # all benchmarks, then docs/perf-report.md
```

`AZ_TEST_REAL=1 make test IMPL=fallback` also compares startup on APFS clones of `~/.dotfiles`.

## Docs

```Zsh
man azimuth
```
