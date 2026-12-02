//! Generators for the startup path:
//!
//! - `gen_init` renders init.zsh (committed, the same on every machine) from
//!   templates/init.zsh.tmpl.
//! - `resolve` writes the per-machine startup list,
//!   $DOTFILES_DIR/.azimuth/init.resolved.zsh, used by -dot-init-compile.
//!
//! Both use the same phase list, so the discovery code in init.zsh and the
//! resolved list always source files in the same order. The zsh fallback
//! -dot-init-compile-zsh writes byte-identical output (tested).

use crate::util;
use std::io::{self, Write};

/// Startup phases, in order. For each phase P, -dot-main sources P.zsh,
/// then */P.zsh, then post-P.zsh.
pub const PHASES: &[&str] = &["config", "init"];

/// The template compiled into the binary. `make init.zsh` passes the repo's
/// copy explicitly, so a stale binary can't render an old template.
pub const INIT_TEMPLATE: &str = include_str!("../../../templates/init.zsh.tmpl");

fn title(s: &str) -> String {
    let mut c = s.chars();
    match c.next() {
        Some(f) => f.to_uppercase().collect::<String>() + c.as_str(),
        None => String::new(),
    }
}

/// zsh `${(qq)s}`: single quotes, embedded quotes as '\''.
pub fn qq(s: &str) -> String {
    format!("'{}'", s.replace('\'', r"'\''"))
}

/// The discovery block for init.zsh (indented inside its `if`).
pub fn discovery_block() -> String {
    let mut s = String::new();
    for p in PHASES {
        s.push_str(&format!(
            "  # {t}\n  # --------------------------------------\n  -dot-dir-glob-source \"{p}.zsh\"\n  -dot-file-source \"post-{p}.zsh\"\n\n",
            t = title(p)
        ));
    }
    s.push_str("  # Finish Autocomplete Setup\n  # --------------------------------------\n  -dot-compinit-reload");
    s
}

/// Render init.zsh from a template containing `{{DISCOVERY}}`.
pub fn gen_init(template: &str) -> Result<String, String> {
    if !template.contains("{{DISCOVERY}}") {
        return Err("template has no {{DISCOVERY}} placeholder".into());
    }
    Ok(template.replace("{{DISCOVERY}}", &discovery_block()))
}

/// Matches of `$dotfiles/*/<name>` in zsh glob order: entries that aren't
/// hidden and contain <name> (checked with lstat, like the glob), sorted
/// with strcoll.
pub fn glob_children(dotfiles: &str, name: &str) -> Vec<String> {
    let mut v: Vec<String> = util::list_dir(dotfiles)
        .into_iter()
        .filter(|(n, _)| !n.starts_with('.'))
        .map(|(n, _)| format!("{}/{name}", util::join(dotfiles, &n)))
        .filter(|p| std::fs::symlink_metadata(p).is_ok())
        .collect();
    util::sort_like_glob(&mut v);
    v
}

/// Contents of init.resolved.zsh for `dotfiles`.
///
/// Root and post-* files stay relative ("config.zsh"), the way discovery
/// passes them to -dot-file-source, which also checks the current
/// directory. Project files are absolute, as the glob returns them.
pub fn resolve(dotfiles: &str) -> String {
    let mut s = String::new();
    s.push_str("# DO NOT EDIT. Written by -dot-init-compile for the dotfiles in:\n");
    s.push_str(&format!("#   {dotfiles}\n"));
    s.push_str("# Run -dot-init-compile again after adding or removing startup files.\n");
    s.push_str(&format!("[[ \"${{DOTFILES_DIR}}\" == {} ]] || return 2\n", qq(dotfiles)));
    s.push_str("_az_resolved_ok=1\n");
    for p in PHASES {
        s.push_str(&format!("\n# {}\n", title(p)));
        s.push_str(&format!("-dot-file-source \"{p}.zsh\"\n"));
        for f in glob_children(dotfiles, &format!("{p}.zsh")) {
            s.push_str(&format!("-dot-file-source {}\n", qq(&f)));
        }
        s.push_str(&format!("-dot-file-source \"post-{p}.zsh\"\n"));
    }
    s.push_str("\n-dot-compinit-reload\n");
    s
}

/// Write the resolved list to `out` (atomically) and zcompile it.
pub fn compile(dotfiles: &str, out: &str, err: &mut dyn Write) -> io::Result<i32> {
    if dotfiles.is_empty() || !util::is_dir(dotfiles) {
        writeln!(err, "azimuth: DOTFILES_DIR is not a directory: {dotfiles:?}")?;
        return Ok(1);
    }
    let text = resolve(dotfiles);
    util::mkdir_p(&util::dirname(out), err);
    let tmp = format!("{out}.tmp.{}", std::process::id());
    std::fs::write(&tmp, text.as_bytes())?;
    std::fs::rename(&tmp, out)?;
    let zsh = crate::fpath::zsh_bin();
    let rc = util::run(&[zsh, "-fc".into(), r#"zcompile -- "$1""#.into(), "zsh".into(), out.into()]);
    Ok(if rc == 0 { 0 } else { 1 })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn gen_init_fills_discovery() {
        let s = gen_init(INIT_TEMPLATE).unwrap();
        assert!(!s.contains("{{"));
        assert!(s.contains("  -dot-dir-glob-source \"config.zsh\"\n  -dot-file-source \"post-config.zsh\"\n"));
        let c = s.find("glob-source \"config.zsh\"").unwrap();
        let i = s.find("glob-source \"init.zsh\"").unwrap();
        let z = s.find("-dot-compinit-reload").unwrap();
        assert!(c < i && i < z, "config, then init, then compinit");
        assert!(gen_init("no placeholder").is_err());
    }

    #[test]
    fn resolve_orders_and_quotes() {
        util::init_locale();
        let d = util::tempdir();
        for p in ["b", "a", ".hidden", "it's"] {
            fs::create_dir(format!("{d}/{p}")).unwrap();
            fs::write(format!("{d}/{p}/config.zsh"), "").unwrap();
        }
        fs::create_dir(format!("{d}/noconf")).unwrap();
        fs::write(format!("{d}/a/init.zsh"), "").unwrap();
        let r = resolve(&d);
        let a = r.find(&format!("'{d}/a/config.zsh'")).unwrap();
        let b = r.find(&format!("'{d}/b/config.zsh'")).unwrap();
        assert!(a < b);
        assert!(!r.contains(".hidden"));
        assert!(!r.contains("noconf"));
        assert!(r.contains(&format!("'{d}/it'\\''s/config.zsh'")));
        assert!(r.contains(&format!("-dot-file-source \"init.zsh\"\n-dot-file-source '{d}/a/init.zsh'\n-dot-file-source \"post-init.zsh\"\n")));
        assert!(r.ends_with("\n-dot-compinit-reload\n"));
        let _ = fs::remove_dir_all(&d);
    }
}
