//! Helpers that reproduce zsh and BSD tool behavior the ported functions
//! depend on.

use std::cmp::Ordering;
use std::ffi::CString;
use std::fs;
use std::io;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

/// Join a directory and a name the way the zsh code does ("$dir/$name"),
/// without normalizing either side.
pub fn join(dir: &str, name: &str) -> String {
    format!("{dir}/{name}")
}

/// `dirname` for the absolute or relative paths the library builds.
pub fn dirname(p: &str) -> String {
    match Path::new(p).parent() {
        Some(d) if d.as_os_str().is_empty() => ".".to_string(),
        Some(d) => d.to_string_lossy().into_owned(),
        None => "/".to_string(),
    }
}

/// `test -e`: exists, following symlinks.
pub fn exists(p: &str) -> bool {
    fs::metadata(p).is_ok()
}

/// `test -d`: is a directory, following symlinks.
pub fn is_dir(p: &str) -> bool {
    fs::metadata(p).map(|m| m.is_dir()).unwrap_or(false)
}

/// `test -f`: is a regular file, following symlinks.
pub fn is_file(p: &str) -> bool {
    fs::metadata(p).map(|m| m.is_file()).unwrap_or(false)
}

/// `test -L`: is a symlink (dangling or not).
pub fn is_symlink(p: &str) -> bool {
    fs::symlink_metadata(p).map(|m| m.file_type().is_symlink()).unwrap_or(false)
}

/// `test -r`: readable by this process.
pub fn is_readable(p: &str) -> bool {
    match CString::new(p) {
        Ok(c) => unsafe { libc::access(c.as_ptr(), libc::R_OK) == 0 },
        Err(_) => false,
    }
}

/// `mkdir -p`, reporting errors the way the shell would.
pub fn mkdir_p(p: &str, err: &mut dyn io::Write) {
    if let Err(e) = fs::create_dir_all(p) {
        let _ = writeln!(err, "mkdir: {p}: {}", os_msg(&e));
    }
}

/// `touch` for a file that may not exist yet.
pub fn touch(p: &str, err: &mut dyn io::Write) {
    if let Err(e) = fs::OpenOptions::new().create(true).append(true).open(p) {
        let _ = writeln!(err, "touch: {p}: {}", os_msg(&e));
    }
}

/// The OS error message without Rust's " (os error N)" suffix.
pub fn os_msg(e: &io::Error) -> String {
    let s = e.to_string();
    match s.find(" (os error") {
        Some(i) => s[..i].to_string(),
        None => s,
    }
}

/// `command -v` for external commands: the first executable regular file
/// named `name` in `path` (a colon-separated PATH).
pub fn which(name: &str, path: &str) -> Option<String> {
    if name.contains('/') {
        return is_executable(name).then(|| name.to_string());
    }
    path.split(':')
        .map(|d| if d.is_empty() { "." } else { d })
        .map(|d| join(d, name))
        .find(|c| is_executable(c))
}

fn is_executable(p: &str) -> bool {
    fs::metadata(p)
        .map(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
        .unwrap_or(false)
}

/// Run a command with inherited stdio and return its exit status like a
/// shell: 127 if not found, 126 if it can't be run, 128+N if signaled.
pub fn run(argv: &[String]) -> i32 {
    let Some((prog, args)) = argv.split_first() else { return 0 };
    status_of(Command::new(prog).args(args).status(), prog)
}

/// Run a command with stdout and stderr redirected to `file` (truncated),
/// like `cmd &> file`.
pub fn run_to_file(argv: &[String], file: &str) -> i32 {
    let Some((prog, args)) = argv.split_first() else { return 0 };
    let f = match fs::File::create(file) {
        Ok(f) => f,
        Err(e) => {
            eprintln!("azimuth: {file}: {}", os_msg(&e));
            return 1;
        }
    };
    let f2 = match f.try_clone() {
        Ok(f2) => f2,
        Err(_) => return 1,
    };
    status_of(Command::new(prog).args(args).stdout(f).stderr(f2).status(), prog)
}

/// Run a command silently and report whether it succeeded.
pub fn run_quiet(argv: &[&str]) -> bool {
    let Some((prog, args)) = argv.split_first() else { return true };
    Command::new(prog)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

/// Run a command and capture stdout, with trailing newlines removed (like
/// `$(...)`). stderr is inherited.
pub fn capture(argv: &[&str]) -> String {
    let Some((prog, args)) = argv.split_first() else { return String::new() };
    let out = Command::new(prog).args(args).stderr(Stdio::inherit()).output();
    match out {
        Ok(o) => {
            let mut s = String::from_utf8_lossy(&o.stdout).into_owned();
            while s.ends_with('\n') {
                s.pop();
            }
            s
        }
        Err(_) => String::new(),
    }
}

fn status_of(r: io::Result<std::process::ExitStatus>, prog: &str) -> i32 {
    use std::os::unix::process::ExitStatusExt;
    match r {
        Ok(s) => s.code().unwrap_or_else(|| 128 + s.signal().unwrap_or(0)),
        Err(e) if e.kind() == io::ErrorKind::NotFound => {
            eprintln!("azimuth: command not found: {prog}");
            127
        }
        Err(e) => {
            eprintln!("azimuth: {prog}: {}", os_msg(&e));
            126
        }
    }
}

/// Every regular file and symlink under `dir`, recursive and including
/// hidden entries, without following symlinked directories. This is the
/// set `find dir \( -type f -o -type l \)` prints. Paths are "dir/rel".
pub fn fnc_files(dir: &str) -> Vec<String> {
    let mut out = Vec::new();
    walk(dir, &mut out, &mut |ft| ft.is_file() || ft.is_symlink());
    out
}

/// Regular files only (`find dir -type f`), recursive, no symlink following.
pub fn regular_files(dir: &str) -> Vec<String> {
    let mut out = Vec::new();
    walk(dir, &mut out, &mut |ft| ft.is_file());
    out
}

fn walk(dir: &str, out: &mut Vec<String>, keep: &mut dyn FnMut(&fs::FileType) -> bool) {
    let Ok(rd) = fs::read_dir(dir) else { return };
    for entry in rd.flatten() {
        let Ok(ft) = entry.file_type() else { continue };
        let p = join(dir, &entry.file_name().to_string_lossy());
        if ft.is_dir() {
            walk(&p, out, keep);
        } else if keep(&ft) {
            out.push(p);
        }
    }
}

/// Entries directly in `dir` (one level), as "dir/name", with their file
/// type (not following symlinks).
pub fn list_dir(dir: &str) -> Vec<(String, fs::FileType)> {
    let Ok(rd) = fs::read_dir(dir) else { return Vec::new() };
    rd.flatten()
        .filter_map(|e| {
            let ft = e.file_type().ok()?;
            Some((e.file_name().to_string_lossy().into_owned(), ft))
        })
        .collect()
}

/// Use the collation from the environment (LC_ALL, LC_COLLATE, LANG), as zsh
/// and ls do.
pub fn init_locale() {
    unsafe {
        libc::setlocale(libc::LC_COLLATE, c"".as_ptr());
    }
}

/// Compare with strcoll(3). zsh sorts glob results with strcoll, so this
/// gives the same order as `dir/*/file` in the shell.
pub fn strcoll(a: &str, b: &str) -> Ordering {
    match (CString::new(a), CString::new(b)) {
        (Ok(ca), Ok(cb)) => unsafe { libc::strcoll(ca.as_ptr(), cb.as_ptr()) }.cmp(&0),
        _ => a.cmp(b),
    }
}

/// Sort paths the way a zsh glob does.
pub fn sort_like_glob(v: &mut [String]) {
    v.sort_by(|a, b| strcoll(a, b));
}

/// Process escape sequences the way zsh's `echo` does (no -E, no BSD_ECHO).
/// Returns the text and whether `\c` stopped the output early.
pub fn echo_escapes(s: &str) -> (String, bool) {
    let b = s.as_bytes();
    let mut out: Vec<u8> = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] != b'\\' || i + 1 >= b.len() {
            out.push(b[i]);
            i += 1;
            continue;
        }
        let c = b[i + 1];
        i += 2;
        match c {
            b'a' => out.push(0x07),
            b'b' => out.push(0x08),
            b'c' => return (String::from_utf8_lossy(&out).into_owned(), true),
            b'e' | b'E' => out.push(0x1b),
            b'f' => out.push(0x0c),
            b'n' => out.push(b'\n'),
            b'r' => out.push(b'\r'),
            b't' => out.push(b'\t'),
            b'v' => out.push(0x0b),
            b'\\' => out.push(b'\\'),
            b'0' => {
                // \0NNN: up to three octal digits.
                let mut v: u32 = 0;
                let mut n = 0;
                while n < 3 && i < b.len() && (b'0'..=b'7').contains(&b[i]) {
                    v = v * 8 + (b[i] - b'0') as u32;
                    i += 1;
                    n += 1;
                }
                out.push(v as u8);
            }
            b'x' => {
                let mut v: u32 = 0;
                let mut n = 0;
                while n < 2 && i < b.len() && b[i].is_ascii_hexdigit() {
                    v = v * 16 + (b[i] as char).to_digit(16).unwrap();
                    i += 1;
                    n += 1;
                }
                if n == 0 {
                    out.extend_from_slice(b"\\x");
                } else {
                    out.push(v as u8);
                }
            }
            other => {
                out.push(b'\\');
                out.push(other);
            }
        }
    }
    (String::from_utf8_lossy(&out).into_owned(), false)
}

/// Write `s` like zsh `echo "$s"`: escapes processed, newline appended
/// unless `\c` cut the output short.
pub fn zsh_echo(out: &mut dyn io::Write, s: &str) -> io::Result<()> {
    let (text, stopped) = echo_escapes(s);
    out.write_all(text.as_bytes())?;
    if !stopped {
        out.write_all(b"\n")?;
    }
    Ok(())
}

/// Remove a file or empty path silently (`rm -f`).
pub fn rm_f(p: &str) {
    let _ = fs::remove_file(p);
}

/// Owned path helper for tests and callers.
pub fn pb(p: &str) -> PathBuf {
    PathBuf::from(p)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn echo_escapes_like_zsh() {
        assert_eq!(echo_escapes("a\\nb\\tc").0, "a\nb\tc");
        assert_eq!(echo_escapes("x\\\\y").0, "x\\y");
        assert_eq!(echo_escapes("\\0101").0, "A");
        assert_eq!(echo_escapes("\\x41\\q").0, "A\\q");
        assert_eq!(echo_escapes("stop\\chere"), ("stop".to_string(), true));
        assert_eq!(echo_escapes("trailing\\").0, "trailing\\");
    }

    #[test]
    fn zsh_echo_appends_newline() {
        let mut v = Vec::new();
        zsh_echo(&mut v, "name()\\n").unwrap();
        assert_eq!(v, b"name()\n\n");
    }

    #[test]
    fn dirname_matches_shell() {
        assert_eq!(dirname("/a/b/c"), "/a/b");
        assert_eq!(dirname("c"), ".");
        assert_eq!(dirname("/c"), "/");
    }

    #[test]
    fn fnc_files_recurses_and_includes_hidden_and_links() {
        let d = tempdir();
        fs::create_dir_all(format!("{d}/sub/.hid")).unwrap();
        fs::write(format!("{d}/a"), "").unwrap();
        fs::write(format!("{d}/.h"), "").unwrap();
        fs::write(format!("{d}/sub/.hid/b"), "").unwrap();
        std::os::unix::fs::symlink("/etc/hosts", format!("{d}/l")).unwrap();
        std::os::unix::fs::symlink(&d, format!("{d}/sub/loop")).unwrap();
        let mut got = fnc_files(&d);
        got.sort();
        let mut want = vec![
            format!("{d}/.h"),
            format!("{d}/a"),
            format!("{d}/l"),
            format!("{d}/sub/.hid/b"),
            format!("{d}/sub/loop"),
        ];
        want.sort();
        assert_eq!(got, want);
        let _ = fs::remove_dir_all(&d);
    }

    pub(crate) fn tempdir() -> String {
        // Tests run in parallel threads of one process: a counter keeps
        // names unique when two calls land on the same nanosecond.
        static SEQ: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        let seq = SEQ.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let base = std::env::temp_dir();
        let n = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let p = base.join(format!("azimuth-core-{}-{n}-{seq}", std::process::id()));
        fs::create_dir_all(&p).unwrap();
        p.canonicalize().unwrap().to_string_lossy().into_owned()
    }
}

#[cfg(test)]
pub(crate) use tests::tempdir;
