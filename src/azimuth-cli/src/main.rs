//! azimuth: the binary behind the -dot-* zsh stubs.
//!
//! Arguments follow the zsh functions positionally. They're parsed by hand
//! because many are function names that start with '-', and a missing
//! argument reads as "" like an unset positional parameter in zsh.

use azimuth_core::{bootstrap, brew, cache, files, fpath, git, help, init, util, VERSION};
use std::io::{self, Write};

const USAGE: &str = "usage: azimuth <command> [args...]

Commands (each one is used by the -dot-* function of the same name):
  cache-create-file NAME
  cache-fnc-dir DIR
  cache-fnc-clear [TARGET]
  fpath-recompile [TARGET]
  fpath-completion-update CMD [ARGS...] [DIR]
  symlink-update SRC DEST
  github-repo-install REPO DIR [PROTOCOL]
  dir-repos-upgrade TARGET [IGNORE]
  brew-bundle-install [BREWFILE]
  brew-bundle-dump [BREWFILE]
  brew-upgrade
  help --src FILE [--cmd NAME] [--] NAMES...
  help-print-cmd NAME FILE

Build and setup:
  gen init [--template FILE]     print init.zsh (make init.zsh)
  init compile [--out FILE]      write the resolved startup list (-dot-init-compile)
  bootstrap zshenv|zprofile|zshrc [--templates DIR] [--dotfiles DIR] [--cache DIR]
                                 print one startup file to stdout (-dot-azimuth-bootstrap)

Environment: DOT_CACHE_DIR, DOTFILES_DIR, HOME, ZSH_COMPDUMP, GIT_PROTOCOL,
BREW_FILE, ZSH_DEBUG, BREW_CLEANUP_PRUNE_DAYS, AZIMUTH_ZSH (zsh used for zcompile).

  azimuth --version";

fn env(name: &str) -> String {
    std::env::var(name).unwrap_or_default()
}

fn arg(args: &[String], i: usize) -> &str {
    args.get(i).map(String::as_str).unwrap_or("")
}

fn read_src(path: &str) -> Result<String, i32> {
    std::fs::read(path).map(|b| String::from_utf8_lossy(&b).into_owned()).map_err(|e| {
        eprintln!("azimuth: {path}: {}", util::os_msg(&e));
        1
    })
}

fn run(args: &[String]) -> io::Result<i32> {
    let (cmd, rest) = match args.split_first() {
        Some((c, r)) => (c.as_str(), r),
        None => {
            eprintln!("{USAGE}");
            return Ok(2);
        }
    };
    let stdout = io::stdout();
    let mut out = stdout.lock();
    let mut err = io::stderr();
    let brew_env = || (env("PATH"), env("BREW_FILE"), env("ZSH_DEBUG"), env("BREW_CLEANUP_PRUNE_DAYS"));

    let code = match cmd {
        "--version" | "-V" | "version" => {
            writeln!(out, "azimuth {VERSION}")?;
            0
        }
        "--help" | "-h" => {
            writeln!(out, "{USAGE}")?;
            0
        }
        "cache-create-file" => cache::create_file(&env("DOT_CACHE_DIR"), arg(rest, 0), &mut out, &mut err)?,
        "cache-fnc-dir" => fpath::cache_fnc_dir(arg(rest, 0), &mut out)?,
        "cache-fnc-clear" => {
            let t = if arg(rest, 0).is_empty() { env("DOTFILES_DIR") } else { arg(rest, 0).to_string() };
            fpath::cache_fnc_clear(&t, &env("ZSH_COMPDUMP"))?
        }
        "fpath-recompile" => {
            let t = if arg(rest, 0).is_empty() { env("DOTFILES_DIR") } else { arg(rest, 0).to_string() };
            fpath::fpath_recompile(&t, &mut out)?
        }
        "fpath-completion-update" => fpath::completion_update(rest, &env("PATH"), &mut err)?,
        "symlink-update" => files::symlink_update(&env("DOTFILES_DIR"), &env("HOME"), arg(rest, 0), arg(rest, 1), &mut out)?,
        "github-repo-install" => git::repo_install(arg(rest, 0), arg(rest, 1), arg(rest, 2), &env("GIT_PROTOCOL"))?,
        "dir-repos-upgrade" => {
            drop(out);
            return git::dir_repos_upgrade(arg(rest, 0), arg(rest, 1));
        }
        "brew-bundle-install" | "brew-bundle-dump" | "brew-upgrade" => {
            let (path, file, debug, prune) = brew_env();
            let e = brew::BrewEnv { path: &path, brew_file: &file, zsh_debug: &debug, cleanup_prune_days: &prune };
            match cmd {
                "brew-bundle-install" => brew::bundle_install(arg(rest, 0), &e, &mut out)?,
                "brew-bundle-dump" => brew::bundle_dump(arg(rest, 0), &e, &mut out)?,
                _ => brew::upgrade(&e, &mut out)?,
            }
        }
        "help" => {
            let (mut src, mut one, mut names) = (String::new(), String::new(), Vec::new());
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--src" => {
                        src = arg(rest, i + 1).to_string();
                        i += 2;
                    }
                    "--cmd" => {
                        one = arg(rest, i + 1).to_string();
                        i += 2;
                    }
                    "--" => {
                        names.extend(rest[i + 1..].iter().cloned());
                        break;
                    }
                    other => {
                        names.push(other.to_string());
                        i += 1;
                    }
                }
            }
            match read_src(&src) {
                Ok(text) => help::help(&names, &one, &text, &mut out)?,
                Err(c) => c,
            }
        }
        "gen" if arg(rest, 0) == "init" => {
            // gen init [--template FILE]: print init.zsh
            let tmpl = if arg(rest, 1) == "--template" {
                match read_src(arg(rest, 2)) {
                    Ok(t) => t,
                    Err(c) => return Ok(c),
                }
            } else {
                init::INIT_TEMPLATE.to_string()
            };
            match init::gen_init(&tmpl) {
                Ok(s) => {
                    out.write_all(s.as_bytes())?;
                    0
                }
                Err(e) => {
                    eprintln!("azimuth: {e}");
                    1
                }
            }
        }
        "init" if arg(rest, 0) == "compile" => {
            // init compile [--out FILE]: write the resolved startup list
            let dot = env("DOTFILES_DIR");
            let out_file = if arg(rest, 1) == "--out" {
                arg(rest, 2).to_string()
            } else {
                let f = env("AZIMUTH_RESOLVED_FILE");
                if f.is_empty() { format!("{dot}/.azimuth/init.resolved.zsh") } else { f }
            };
            init::compile(&dot, &out_file, &mut err)?
        }
        "bootstrap" => {
            // bootstrap zshenv|zprofile|zshrc [--templates DIR] [--dotfiles DIR] [--cache DIR]
            let home = env("HOME");
            let mut name = String::new();
            let mut templates: Option<String> = None;
            let mut dotfiles = env("DOTFILES_DIR");
            let mut cache = env("DOT_CACHE_DIR");
            let mut i = 0;
            while i < rest.len() {
                let val = || arg(rest, i + 1).to_string();
                match rest[i].as_str() {
                    "--templates" => { templates = Some(val()); i += 2; }
                    "--dotfiles" => { dotfiles = val(); i += 2; }
                    "--cache" => { cache = val(); i += 2; }
                    n @ ("zshenv" | "zprofile" | "zshrc") => {
                        if !name.is_empty() {
                            eprintln!("azimuth bootstrap: one file at a time (got {name} and {n})\n{}", bootstrap::USAGE);
                            return Ok(2);
                        }
                        name = n.to_string();
                        i += 1;
                    }
                    other => {
                        eprintln!("azimuth bootstrap: unknown argument: {other}\n{}", bootstrap::USAGE);
                        return Ok(2);
                    }
                }
            }
            if name.is_empty() {
                eprintln!("{}", bootstrap::USAGE);
                return Ok(2);
            }
            if dotfiles.is_empty() {
                dotfiles = format!("{home}/.dotfiles");
            }
            if cache.is_empty() {
                cache = format!("{dotfiles}/.cache");
            }
            let v = bootstrap::Vars {
                dotfiles_dir: dotfiles,
                dot_cache_dir: cache,
                azimuth_dir: env("AZIMUTH_DIR"),
                brew_prefix: bootstrap::brew_prefix(&env("HOMEBREW_PREFIX")),
            };
            if v.azimuth_dir.is_empty() {
                eprintln!("azimuth bootstrap: AZIMUTH_DIR is not set (run -dot-azimuth-bootstrap from a shell that sourced main.zsh)");
                return Ok(2);
            }
            bootstrap::bootstrap(&name, &v, templates.as_deref(), &mut out, &mut err)?
        }
        "help-print-cmd" => match read_src(arg(rest, 1)) {
            Ok(text) => {
                out.write_all(help::print_cmd(arg(rest, 0), &text).as_bytes())?;
                0
            }
            Err(c) => c,
        },
        other => {
            eprintln!("azimuth: unknown command: {other}\n{USAGE}");
            2
        }
    };
    out.flush()?;
    Ok(code)
}

fn main() {
    util::init_locale();
    let args: Vec<String> = std::env::args().skip(1).collect();
    let code = match run(&args) {
        Ok(c) => c,
        // A closed stdout (for example `| head`) isn't an error worth reporting.
        Err(e) if e.kind() == io::ErrorKind::BrokenPipe => 0,
        Err(e) => {
            eprintln!("azimuth: {}", util::os_msg(&e));
            1
        }
    };
    std::process::exit(code);
}
