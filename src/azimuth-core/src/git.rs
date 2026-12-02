//! Ports of the git-based functions: -dot-github-repo-install (plugins.zsh)
//! and -dot-dir-repos-upgrade (files.zsh).
//!
//! -dot-github-plugin-add (appends to $plugins), -dot-omz-install (assigns
//! $ZSH), -dot-zsh-plugins-upgrade, and -dot-cache-repos-update stay as zsh
//! wrappers around these stubs.

use crate::util;
use std::io::{self, Write};
use std::sync::Mutex;

/// -dot-github-repo-install REPO DIR [PROTOCOL]: clone github.com/REPO into
/// DIR unless DIR is already a working repository. PROTOCOL (or
/// $GIT_PROTOCOL, default ssh) picks the URL form. Returns the clone's exit
/// status, or 0 when nothing needed doing.
pub fn repo_install(repo: &str, dir: &str, protocol_arg: &str, git_protocol: &str) -> io::Result<i32> {
    let mut err = io::stderr();
    if !util::is_dir(dir) {
        util::mkdir_p(dir, &mut err);
    }
    let remote_ok = util::run_quiet(&["git", "-C", dir, "remote", "-v"]);
    let has_git = util::is_dir(&format!("{dir}/.git"));
    if remote_ok && has_git {
        return Ok(0);
    }
    // Safety change from the baseline: never delete a directory that has
    // .git. The baseline ran `rm -r` whenever `git remote -v` failed (for
    // example git broken after an Xcode update), which can delete
    // /opt/homebrew when a startup file passes it on every shell start.
    if has_git {
        writeln!(err, "azimuth: {dir} has a .git directory, but 'git -C {dir} remote -v' failed; not deleting it")?;
        return Ok(1);
    }
    let protocol = if !protocol_arg.is_empty() {
        protocol_arg
    } else if !git_protocol.is_empty() {
        git_protocol
    } else {
        "ssh"
    };
    let url = match protocol {
        "https" | "HTTPS" => format!("https://github.com/{repo}.git"),
        _ => format!("git@github.com:{repo}.git"),
    };
    // `rm -r ${__dir} || true`
    if let Err(e) = std::fs::remove_dir_all(dir) {
        writeln!(err, "rm: {dir}: {}", util::os_msg(&e))?;
    }
    Ok(util::run(&["git".into(), "clone".into(), "--depth".into(), "10".into(), url, dir.into()]))
}

/// Directories -dot-dir-repos-upgrade visits: the subdirectories of TARGET
/// (depth 1, not symlinks), minus the ones named IGNORE.
///
/// Parity with the baseline, kept on purpose:
/// - Only one ignore name is used (the baseline reads only $2, so
///   DOT_UPGRADE_IGNORE=(a b c) skips only "a").
/// - The `__ignore_dirs` typo makes the "no ignores" branch dead code; the
///   live branch also excludes directories literally named `""`.
pub fn repos_to_upgrade(target: &str, ignore: &str) -> Vec<String> {
    util::list_dir(target)
        .into_iter()
        .filter(|(_, ft)| ft.is_dir())
        .filter(|(name, _)| (ignore.is_empty() || name != ignore) && name != "\"\"")
        .map(|(name, _)| util::join(target, &name))
        .collect()
}

/// -dot-dir-repos-upgrade TARGET [IGNORE]: `git pull origin master` in each
/// repository directory under TARGET, in parallel. Returns 0 (like `wait`).
pub fn dir_repos_upgrade(target: &str, ignore: &str) -> io::Result<i32> {
    let dirs = repos_to_upgrade(target, ignore);
    let lock = Mutex::new(());
    std::thread::scope(|s| {
        for d in &dirs {
            let lock = &lock;
            s.spawn(move || {
                let url = util::capture(&["git", "-C", d, "config", "remote.origin.url"]);
                {
                    let _g = lock.lock();
                    let mut o = io::stdout().lock();
                    let _ = write!(o, "=> Upgrading directory {d} from origin {url}.\n=> git -C {d} pull origin master\n");
                    let _ = o.flush();
                }
                util::run(&["git".into(), "-C".into(), d.clone(), "pull".into(), "origin".into(), "master".into()]);
            });
        }
    });
    Ok(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn repos_to_upgrade_honors_single_ignore_and_quote_quirk() {
        let d = util::tempdir();
        for n in ["a", "b", "c", "\"\""] {
            fs::create_dir(format!("{d}/{n}")).unwrap();
        }
        fs::write(format!("{d}/file"), "").unwrap();
        std::os::unix::fs::symlink(format!("{d}/a"), format!("{d}/link")).unwrap();
        let mut got: Vec<String> = repos_to_upgrade(&d, "b").into_iter().map(|p| p[d.len() + 1..].to_string()).collect();
        got.sort();
        assert_eq!(got, vec!["a", "c"]);
        let mut all: Vec<String> = repos_to_upgrade(&d, "").into_iter().map(|p| p[d.len() + 1..].to_string()).collect();
        all.sort();
        assert_eq!(all, vec!["a", "b", "c"]);
        let _ = fs::remove_dir_all(&d);
    }
}
