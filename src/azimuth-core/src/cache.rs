//! Port of lib/cache.zsh: -dot-cache-create-file.
//!
//! -dot-cache-read-file and -dot-cache-update-file stay in zsh: one sources
//! into the shell, and the other evals in a subshell of the caller.

use crate::util;
use std::io::{self, Write};

/// -dot-cache-create-file NAME: print "$DOT_CACHE_DIR/NAME", creating the
/// file (and its parent directories) if it doesn't exist.
pub fn create_file(cache_dir: &str, name: &str, out: &mut dyn Write, err: &mut dyn Write) -> io::Result<i32> {
    let fh = util::join(cache_dir, name);
    if !util::exists(&fh) {
        util::mkdir_p(&util::dirname(&fh), err);
        util::touch(&fh, err);
    }
    writeln!(out, "{fh}")?;
    Ok(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn creates_nested_file_and_prints_path() {
        let d = util::tempdir();
        let (mut o, mut e) = (Vec::new(), Vec::new());
        assert_eq!(create_file(&d, "a/b.sh", &mut o, &mut e).unwrap(), 0);
        assert_eq!(String::from_utf8(o).unwrap(), format!("{d}/a/b.sh\n"));
        assert!(fs::metadata(format!("{d}/a/b.sh")).unwrap().is_file());
        assert!(e.is_empty());
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn keeps_existing_contents() {
        let d = util::tempdir();
        fs::write(format!("{d}/x.sh"), "keep").unwrap();
        let (mut o, mut e) = (Vec::new(), Vec::new());
        create_file(&d, "x.sh", &mut o, &mut e).unwrap();
        assert_eq!(fs::read_to_string(format!("{d}/x.sh")).unwrap(), "keep");
        let _ = fs::remove_dir_all(&d);
    }
}
