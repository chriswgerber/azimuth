//! Port of lib/fpath.zsh: -dot-cache-fnc-dir, -dot-cache-fnc-clear,
//! -dot-fpath-recompile, -dot-fpath-completion-update.
//!
//! -dot-fpath-add stays in zsh (it changes fpath and autoloads).
//! -dot-cache-repos-update stays a zsh wrapper around the
//! -dot-dir-repos-upgrade stub (it assigns DOT_CACHE_DIR in the caller).

use crate::util;
use std::io::{self, Write};
use std::process::{Command, Stdio};

/// The zsh that writes .zwc files. Compiled files depend on the zsh version,
/// so the stubs pass the running shell's zsh in AZIMUTH_ZSH.
pub fn zsh_bin() -> String {
    std::env::var("AZIMUTH_ZSH").ok().filter(|s| !s.is_empty()).unwrap_or_else(|| "zsh".into())
}

/// Compile `files` into `zwc` with `zcompile -Uz`, passing the files as an
/// argv list. (The baseline joined them into one word, so zcompile always
/// failed; this is the one baseline bug fixed in the port.)
pub fn zcompile(zwc: &str, files: &[String]) -> i32 {
    let mut argv = vec![zsh_bin(), "-fc".into(), r#"zcompile -Uz -- "$@""#.into(), "zsh".into(), zwc.into()];
    argv.extend(files.iter().cloned());
    util::run(&argv)
}

/// -dot-cache-fnc-dir DIR: print the fpath entry for DIR (DIR.zwc, or DIR
/// itself when it has no files), compiling DIR.zwc if it's missing.
/// Prints nothing for a missing DIR. No trailing newline (printf "%s").
pub fn cache_fnc_dir(dir: &str, out: &mut dyn Write) -> io::Result<i32> {
    if !util::is_dir(dir) {
        return Ok(0);
    }
    let files = util::fnc_files(dir);
    if files.is_empty() {
        write!(out, "{dir}")?;
        return Ok(0);
    }
    let zwc = format!("{dir}.zwc");
    if !util::is_file(&zwc) {
        util::rm_f(&zwc);
        zcompile(&zwc, &files);
    }
    write!(out, "{zwc}")?;
    Ok(0)
}

/// -dot-cache-fnc-clear [TARGET]: delete every regular *.zwc file under
/// TARGET (default $DOTFILES_DIR) and the compdump.
pub fn cache_fnc_clear(target: &str, compdump: &str) -> io::Result<i32> {
    for f in util::regular_files(target) {
        if f.rsplit('/').next().is_some_and(|n| n.ends_with(".zwc")) {
            util::rm_f(&f);
        }
    }
    util::rm_f(compdump);
    Ok(0)
}

/// Quote a path for a zsh script (single quotes).
fn zq(s: &str) -> String {
    format!("'{}'", s.replace('\'', r"'\''"))
}

/// Paths under `root` with depth <= `max_depth` (root is depth 0), not
/// following symlinks, like `find root -maxdepth N`.
fn find_depth(root: &str, max_depth: usize, out: &mut Vec<(String, std::fs::FileType, usize)>) {
    fn go(p: &str, depth: usize, max: usize, out: &mut Vec<(String, std::fs::FileType, usize)>) {
        if depth >= max {
            return;
        }
        for (name, ft) in util::list_dir(p) {
            let child = util::join(p, &name);
            out.push((child.clone(), ft, depth + 1));
            if ft.is_dir() {
                go(&child, depth + 1, max, out);
            }
        }
    }
    if let Ok(m) = std::fs::symlink_metadata(root) {
        out.push((root.to_string(), m.file_type(), 0));
        if m.file_type().is_dir() {
            go(root, 0, max_depth, out);
        }
    }
}

fn base(p: &str) -> &str {
    p.rsplit('/').next().unwrap_or(p)
}

/// The zrecompile targets -dot-fpath-recompile finds under `target`.
pub fn recompile_targets(target: &str) -> Vec<String> {
    let mut entries = Vec::new();
    find_depth(target, 2, &mut entries);
    let mut v: Vec<String> = Vec::new();
    // find target -type f -maxdepth 2 \( -name "*config.zsh" -o -name "*init.zsh" \)
    for (p, ft, _) in &entries {
        let n = base(p);
        if ft.is_file() && (n.ends_with("config.zsh") || n.ends_with("init.zsh")) {
            v.push(p.clone());
        }
    }
    // find target -type d -maxdepth 2 \( -name functions -o -name completions \)
    for (p, ft, _) in &entries {
        let n = base(p);
        if ft.is_dir() && (n == "functions" || n == "completions") {
            v.push(p.clone());
        }
    }
    // find target/.cache -type f -depth 1 -name "*.sh"
    let cache = util::join(target, ".cache");
    if util::is_dir(&cache) {
        for (name, ft) in util::list_dir(&cache) {
            if ft.is_file() && name.ends_with(".sh") {
                v.push(util::join(&cache, &name));
            }
        }
    }
    v
}

/// -dot-fpath-recompile [TARGET]: run zrecompile on the config/init files,
/// functions/completions directories, and .cache/*.sh under TARGET (it
/// only refreshes .zwc files that already exist), then delete *.zwc.old and
/// print their paths.
///
/// The baseline also ran `set -v` in the calling shell and left it on. A
/// separate process can't change the caller, so that leak isn't reproduced.
pub fn fpath_recompile(target: &str, out: &mut dyn Write) -> io::Result<i32> {
    let targets = recompile_targets(target);
    if !targets.is_empty() {
        // Same script the baseline piped into `zsh -v`, with quoted paths.
        let mut script = String::new();
        for t in &targets {
            script.push_str(&format!("autoload -U zrecompile; zrecompile {}\n", zq(t)));
        }
        out.flush()?;
        let mut child = Command::new(zsh_bin()).arg("-v").stdin(Stdio::piped()).spawn()?;
        child.stdin.take().expect("piped stdin").write_all(script.as_bytes())?;
        child.wait()?;
    }
    // find "${_target_dir}" -name "*.zwc.old" -print -delete
    let mut old = Vec::new();
    find_all(target, &mut old);
    for p in old.iter().filter(|p| base(p).ends_with(".zwc.old")) {
        writeln!(out, "{p}")?;
        let _ = std::fs::remove_file(p).or_else(|_| std::fs::remove_dir(p));
    }
    Ok(0)
}

fn find_all(p: &str, out: &mut Vec<String>) {
    for (name, ft) in util::list_dir(p) {
        let child = util::join(p, &name);
        if ft.is_dir() {
            find_all(&child, out);
        }
        out.push(child);
    }
}

/// -dot-fpath-completion-update CMD [ARGS...] [DIR]
///
/// If the last argument is an existing directory, run `CMD ARGS` with
/// stdout and stderr written to DIR/_CMD. Otherwise run `CMD ARGS...`
/// (including the last argument) to stdout. Returns 1 when CMD isn't found,
/// otherwise 0 whatever CMD returns (the baseline's subshell ends with
/// `set +x`).
///
/// The stub only calls this for external commands. Shell functions and
/// aliases use the zsh body.
pub fn completion_update(args: &[String], path_env: &str, err: &mut dyn Write) -> io::Result<i32> {
    let Some(cmd) = args.first() else {
        writeln!(err, "command not found: . Skipping")?;
        return Ok(1);
    };
    if util::which(cmd, path_env).is_none() {
        writeln!(err, "command not found: {cmd}. Skipping")?;
        return Ok(1);
    }
    let last = args.last().expect("non-empty");
    // Unquoted array expansion in zsh drops empty elements.
    let keep = |v: &[String]| v.iter().filter(|s| !s.is_empty()).cloned().collect::<Vec<_>>();
    if util::is_dir(last) {
        let arggs = keep(if args.len() >= 2 { &args[1..args.len() - 1] } else { &[] });
        write!(
            err,
            "Upgrading completion\n\tCommand:\t{cmd}\n\tArguments:\t{}\n\tDirectory:\t{last}/\n",
            arggs.join(" ")
        )?;
        util::mkdir_p(last, err);
        let mut argv = vec![cmd.clone()];
        argv.extend(arggs);
        util::run_to_file(&argv, &util::join(last, &format!("_{cmd}")));
    } else {
        let arggs = keep(&args[1..]);
        write!(err, "Upgrading completion\n\tCommand:\t{cmd}\n\tArguments:\t{}\n", arggs.join(" "))?;
        let mut argv = vec![cmd.clone()];
        argv.extend(arggs);
        util::run(&argv);
    }
    Ok(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn fnc_dir_missing_and_empty() {
        let d = util::tempdir();
        let mut o = Vec::new();
        cache_fnc_dir(&format!("{d}/nope"), &mut o).unwrap();
        assert!(o.is_empty());
        fs::create_dir(format!("{d}/empty")).unwrap();
        cache_fnc_dir(&format!("{d}/empty"), &mut o).unwrap();
        assert_eq!(String::from_utf8(o).unwrap(), format!("{d}/empty"));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn fnc_dir_compiles_when_zsh_available() {
        if util::which("zsh", &std::env::var("PATH").unwrap_or_default()).is_none() {
            return;
        }
        let d = util::tempdir();
        fs::create_dir(format!("{d}/fns")).unwrap();
        fs::write(format!("{d}/fns/fa"), "print a\n").unwrap();
        fs::write(format!("{d}/fns/fb"), "print b\n").unwrap();
        let mut o = Vec::new();
        cache_fnc_dir(&format!("{d}/fns"), &mut o).unwrap();
        assert_eq!(String::from_utf8(o).unwrap(), format!("{d}/fns.zwc"));
        assert!(util::is_file(&format!("{d}/fns.zwc")));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn clear_removes_only_regular_zwc() {
        let d = util::tempdir();
        fs::create_dir_all(format!("{d}/a/b")).unwrap();
        fs::write(format!("{d}/x.zwc"), "").unwrap();
        fs::write(format!("{d}/a/b/y.zwc"), "").unwrap();
        fs::write(format!("{d}/a/keep.zsh"), "").unwrap();
        fs::write(format!("{d}/dump"), "").unwrap();
        cache_fnc_clear(&d, &format!("{d}/dump")).unwrap();
        assert!(!util::exists(&format!("{d}/x.zwc")));
        assert!(!util::exists(&format!("{d}/a/b/y.zwc")));
        assert!(!util::exists(&format!("{d}/dump")));
        assert!(util::exists(&format!("{d}/a/keep.zsh")));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn recompile_targets_match_find() {
        let d = util::tempdir();
        fs::create_dir_all(format!("{d}/p/functions")).unwrap();
        fs::create_dir_all(format!("{d}/p/deep/functions")).unwrap();
        fs::create_dir_all(format!("{d}/.cache")).unwrap();
        fs::write(format!("{d}/config.zsh"), "").unwrap();
        fs::write(format!("{d}/p/post-init.zsh"), "").unwrap();
        fs::write(format!("{d}/p/deep/config.zsh"), "").unwrap();
        fs::write(format!("{d}/.cache/a.sh"), "").unwrap();
        fs::write(format!("{d}/.cache/b.txt"), "").unwrap();
        let mut t = recompile_targets(&d);
        t.sort();
        let mut want = vec![
            format!("{d}/config.zsh"),
            format!("{d}/p/post-init.zsh"),
            format!("{d}/p/functions"),
            format!("{d}/.cache/a.sh"),
        ];
        want.sort();
        assert_eq!(t, want, "depth > 2 excluded, .cache/*.sh included");
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn completion_update_unknown_command() {
        let mut e = Vec::new();
        let args = vec!["no-such-cmd-xyz".to_string(), "zsh".to_string()];
        assert_eq!(completion_update(&args, "/usr/bin:/bin", &mut e).unwrap(), 1);
        assert_eq!(String::from_utf8(e).unwrap(), "command not found: no-such-cmd-xyz. Skipping\n");
    }

    #[test]
    fn completion_update_writes_file_and_drops_empty_args() {
        let d = util::tempdir();
        fs::create_dir(format!("{d}/comps")).unwrap();
        let args: Vec<String> = ["echo", "a", "", "b", &format!("{d}/comps")].iter().map(|s| s.to_string()).collect();
        let mut e = Vec::new();
        assert_eq!(completion_update(&args, "/usr/bin:/bin", &mut e).unwrap(), 0);
        assert_eq!(fs::read_to_string(format!("{d}/comps/_echo")).unwrap(), "a b\n");
        assert!(String::from_utf8(e).unwrap().contains("Arguments:\ta b\n\tDirectory:"));
        let _ = fs::remove_dir_all(&d);
    }
}
