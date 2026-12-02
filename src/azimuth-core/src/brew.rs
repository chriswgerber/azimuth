//! Port of lib/brew.zsh: -dot-brew-bundle-install, -dot-brew-bundle-dump,
//! -dot-brew-upgrade.

use crate::util;
use std::io::{self, Write};

/// Environment the brew functions read.
pub struct BrewEnv<'a> {
    pub path: &'a str,
    pub brew_file: &'a str,
    pub zsh_debug: &'a str,
    pub cleanup_prune_days: &'a str,
}

/// argv for `${_brew} bundle ...`. When brew isn't found, `${_brew}` expands
/// to nothing and the baseline runs `bundle ...` as the command. That's
/// kept for parity.
fn brew_argv(brew: &str, rest: &[&str]) -> Vec<String> {
    let mut v: Vec<String> = Vec::new();
    if !brew.is_empty() {
        v.push(brew.into());
    }
    v.extend(rest.iter().map(|s| s.to_string()));
    v
}

/// -dot-brew-bundle-install [BREWFILE]
pub fn bundle_install(arg: &str, env: &BrewEnv, out: &mut dyn Write) -> io::Result<i32> {
    let brewfile = if arg.is_empty() { env.brew_file } else { arg };
    let brew = util::which("brew", env.path).unwrap_or_default();
    // `test -r ${_brewfile}` with an empty value is `test -r`, which is true.
    if !brewfile.is_empty() && !util::is_readable(brewfile) {
        writeln!(out, "Unable to find or read Brewfile.")?;
        return Ok(1);
    }
    writeln!(out, "Installing brew packages from {brewfile}")?;
    writeln!(out, "Executing: {brew} bundle install --file \"{brewfile}\" --verbose")?;
    out.flush()?;
    Ok(util::run(&brew_argv(&brew, &["bundle", "install", "--file", brewfile, "--verbose"])))
}

/// -dot-brew-bundle-dump [BREWFILE]
pub fn bundle_dump(arg: &str, env: &BrewEnv, out: &mut dyn Write) -> io::Result<i32> {
    let brewfile = if arg.is_empty() { env.brew_file } else { arg };
    let brew = util::which("brew", env.path).unwrap_or_default();
    writeln!(out, "Dumping brew packages to {brewfile}")?;
    writeln!(out, "Executing: {brew} bundle dump --file \"{brewfile}\" --force")?;
    out.flush()?;
    Ok(util::run(&brew_argv(&brew, &["bundle", "dump", "--file", brewfile, "--force"])))
}

/// `echo "$cmd"; eval "$cmd"` for a fixed command string: print it, split
/// on whitespace, and run it.
fn echo_eval(cmd: &str, out: &mut dyn Write) -> io::Result<i32> {
    writeln!(out, "{cmd}")?;
    out.flush()?;
    let argv: Vec<String> = cmd.split_whitespace().map(String::from).collect();
    Ok(util::run(&argv))
}

/// -dot-brew-upgrade: brew update, upgrade, bundle dump (if $BREW_FILE),
/// and cleanup. Returns the cleanup's status, like the baseline.
pub fn upgrade(env: &BrewEnv, out: &mut dyn Write) -> io::Result<i32> {
    let verbose = if env.zsh_debug.is_empty() { "" } else { "--verbose " };
    echo_eval(&format!("brew update {verbose}--force"), out)?;
    echo_eval(&format!("brew upgrade {verbose}--display-times"), out)?;
    if !env.brew_file.is_empty() {
        bundle_dump("", env, out)?;
    }
    echo_eval(&format!("brew cleanup --verbose --prune={}", env.cleanup_prune_days), out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unreadable_brewfile() {
        let env = BrewEnv { path: "/nonexistent", brew_file: "", zsh_debug: "", cleanup_prune_days: "" };
        let mut o = Vec::new();
        assert_eq!(bundle_install("/nonexistent/Brewfile", &env, &mut o).unwrap(), 1);
        assert_eq!(String::from_utf8(o).unwrap(), "Unable to find or read Brewfile.\n");
    }

    #[test]
    fn brew_argv_drops_missing_brew() {
        assert_eq!(brew_argv("", &["bundle", "dump"]), vec!["bundle", "dump"]);
        assert_eq!(brew_argv("/b/brew", &["bundle"]), vec!["/b/brew", "bundle"]);
    }
}
