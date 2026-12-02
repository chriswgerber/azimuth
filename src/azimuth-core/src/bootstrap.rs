//! -dot-azimuth-bootstrap: print one zsh startup file (zshenv, zprofile, or
//! zshrc) rendered from the committed templates (templates/*.tmpl). The
//! caller redirects it to disk; nothing is written here.
//!
//! The rendered files are per machine and are never committed. The zsh
//! fallback -dot-azimuth-bootstrap-zsh prints identical bytes (tested).

use crate::init::qq;
use crate::util;
use std::io::{self, Write};

/// (name, template text built in). The template file is templates/<name>.tmpl.
pub const FILES: &[(&str, &str)] = &[
    ("zshenv", include_str!("../../../templates/zshenv.tmpl")),
    ("zprofile", include_str!("../../../templates/zprofile.tmpl")),
    ("zshrc", include_str!("../../../templates/zshrc.tmpl")),
];

pub const USAGE: &str = "usage: -dot-azimuth-bootstrap zshenv|zprofile|zshrc [--dotfiles DIR] [--cache DIR]";

/// Values substituted into the templates (as zsh single-quoted words).
pub struct Vars {
    pub dotfiles_dir: String,
    pub dot_cache_dir: String,
    pub azimuth_dir: String,
    pub brew_prefix: String,
}

/// Homebrew's prefix: $HOMEBREW_PREFIX, else the first of /opt/homebrew and
/// /usr/local that has bin/brew, else /opt/homebrew. The rendered
/// .zprofile checks that brew exists, so a missing one is harmless.
pub fn brew_prefix(env_prefix: &str) -> String {
    if !env_prefix.is_empty() {
        return env_prefix.to_string();
    }
    ["/opt/homebrew", "/usr/local"]
        .iter()
        .find(|p| util::is_file(&format!("{p}/bin/brew")))
        .unwrap_or(&"/opt/homebrew")
        .to_string()
}

/// Replace {{NAME}} placeholders. Fails on an unknown placeholder.
pub fn render(tmpl: &str, v: &Vars) -> Result<String, String> {
    let s = tmpl
        .replace("{{DOTFILES_DIR}}", &qq(&v.dotfiles_dir))
        .replace("{{DOT_CACHE_DIR}}", &qq(&v.dot_cache_dir))
        .replace("{{AZIMUTH_DIR}}", &qq(&v.azimuth_dir))
        .replace("{{BREW_PREFIX}}", &qq(&v.brew_prefix));
    if s.contains("{{") {
        return Err("unknown template placeholder".into());
    }
    Ok(s)
}

/// Print the rendered file `name` to `out`. Templates come from
/// `templates_dir` when given, otherwise from the copies built into the
/// binary. Returns 2 for an unknown name, 1 for a template error.
pub fn bootstrap(name: &str, v: &Vars, templates_dir: Option<&str>, out: &mut dyn Write, err: &mut dyn Write) -> io::Result<i32> {
    let Some((_, builtin)) = FILES.iter().find(|(n, _)| *n == name) else {
        writeln!(err, "azimuth bootstrap: unknown argument: {name}\n{USAGE}")?;
        return Ok(2);
    };
    let tmpl = match templates_dir {
        Some(d) => {
            let path = util::join(d, &format!("{name}.tmpl"));
            match std::fs::read_to_string(&path) {
                Ok(t) => t,
                Err(e) => {
                    writeln!(err, "azimuth: {path}: {}", util::os_msg(&e))?;
                    return Ok(1);
                }
            }
        }
        None => builtin.to_string(),
    };
    match render(&tmpl, v) {
        Ok(text) => {
            out.write_all(text.as_bytes())?;
            Ok(0)
        }
        Err(e) => {
            writeln!(err, "azimuth: {name}.tmpl: {e}")?;
            Ok(1)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn vars() -> Vars {
        Vars {
            dotfiles_dir: "/x/dot files".into(),
            dot_cache_dir: "/x/cache".into(),
            azimuth_dir: "/az".into(),
            brew_prefix: "/opt/homebrew".into(),
        }
    }

    #[test]
    fn prints_each_file_with_quoted_values() {
        let (mut o, mut e) = (Vec::new(), Vec::new());
        assert_eq!(bootstrap("zshenv", &vars(), None, &mut o, &mut e).unwrap(), 0);
        let s = String::from_utf8(o).unwrap();
        assert!(s.contains("export DOTFILES_DIR='/x/dot files'\n"));
        assert!(e.is_empty());

        let mut o = Vec::new();
        bootstrap("zshrc", &vars(), None, &mut o, &mut e).unwrap();
        assert!(String::from_utf8(o).unwrap().contains("source '/az'/main.zsh\n"));
    }

    #[test]
    fn unknown_name_and_placeholder() {
        let (mut o, mut e) = (Vec::new(), Vec::new());
        assert_eq!(bootstrap(".zshrc", &vars(), None, &mut o, &mut e).unwrap(), 2);
        assert!(o.is_empty());
        assert!(String::from_utf8(e).unwrap().contains(USAGE));
        assert!(render("{{NOPE}}", &vars()).is_err());
    }

    #[test]
    fn missing_templates_dir() {
        let (mut o, mut e) = (Vec::new(), Vec::new());
        assert_eq!(bootstrap("zshenv", &vars(), Some("/nonexistent"), &mut o, &mut e).unwrap(), 1);
        assert!(o.is_empty());
    }
}
