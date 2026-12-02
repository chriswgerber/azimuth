//! Port of lib/files.zsh: -dot-symlink-update.
//!
//! -dot-file-source, -dot-dir-glob-source, and -dot-dir-projects-upgrade
//! stay in zsh (they source files). -dot-dir-repos-upgrade is in git.rs.

use crate::util;
use std::io::{self, Write};

/// -dot-symlink-update SRC DEST: link $HOME/DEST to $DOTFILES_DIR/SRC.
/// Either argument may already carry its prefix. Does nothing if DEST is
/// already a symlink. Otherwise it runs `stat DEST` (the baseline prints
/// that output too), explains what it's doing, and creates the link if SRC
/// exists and DEST doesn't.
pub fn symlink_update(dotfiles: &str, home: &str, src: &str, dest: &str, out: &mut dyn Write) -> io::Result<i32> {
    let src = format!("{dotfiles}/{}", src.strip_prefix(&format!("{dotfiles}/")).unwrap_or(src));
    let dest = format!("{home}/{}", dest.strip_prefix(&format!("{home}/")).unwrap_or(dest));
    if util::is_symlink(&dest) {
        return Ok(0);
    }
    out.flush()?;
    util::run(&["stat".to_string(), dest.clone()]);
    write!(out, "\n\nLinking config file\n\tsrc: {src}\n\tdest: {dest}\n\n")?;
    if util::exists(&dest) {
        writeln!(out, "Unable to create symlink for {src}; dest file {dest} already exists.")?;
        return Ok(0);
    }
    let dest_dir = util::dirname(&dest);
    writeln!(out, "Creating link for file {src} at {dest}")?;
    if !util::exists(&src) {
        writeln!(out, "Unable to create symlink for {dest}; src file {src} does not exist.")?;
        return Ok(0);
    }
    writeln!(out, "Creating target directory {dest_dir}")?;
    let mut err = io::stderr();
    util::mkdir_p(&dest_dir, &mut err);
    match std::os::unix::fs::symlink(&src, &dest) {
        Ok(()) => Ok(0),
        Err(e) => {
            writeln!(err, "ln: {dest}: {}", util::os_msg(&e))?;
            Ok(1)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn creates_link_with_nested_dir() {
        let d = util::tempdir();
        let (dot, home) = (format!("{d}/dot"), format!("{d}/home"));
        fs::create_dir_all(format!("{dot}/p")).unwrap();
        fs::create_dir_all(&home).unwrap();
        fs::write(format!("{dot}/p/rc"), "x").unwrap();
        let mut o = Vec::new();
        assert_eq!(symlink_update(&dot, &home, "p/rc", ".config/p/rc", &mut o).unwrap(), 0);
        assert_eq!(fs::read_link(format!("{home}/.config/p/rc")).unwrap().to_string_lossy(), format!("{dot}/p/rc"));
        let s = String::from_utf8(o).unwrap();
        assert!(s.contains(&format!("Creating target directory {home}/.config/p\n")));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn existing_link_is_silent_and_prefixes_are_stripped() {
        let d = util::tempdir();
        let (dot, home) = (format!("{d}/dot"), format!("{d}/home"));
        fs::create_dir_all(&home).unwrap();
        std::os::unix::fs::symlink("/nowhere", format!("{home}/.rc")).unwrap();
        let mut o = Vec::new();
        symlink_update(&dot, &home, &format!("{dot}/p/rc"), &format!("{home}/.rc"), &mut o).unwrap();
        assert!(o.is_empty());
        let _ = fs::remove_dir_all(&d);
    }
}
