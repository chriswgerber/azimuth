//! Port of -dot-help and -dot-help-print-cmd (lib/azimuth.zsh).
//!
//! The baseline runs one awk process per command inside a `$(...)` subshell.
//! Here the source file is read once.

use crate::util;
use std::io::{self, Write};

/// The comment block awk prints for `name`, as lines (without newlines).
///
/// Reproduces:
/// ```awk
/// $0 ~ "function " fncname { getline; while ($0 ~ /#/) { gsub(/#/, ""); print "    " $0; getline } }
/// ```
/// - The name matches as a substring ("function -dot-help" also matches
///   "function -dot-help-print-cmd"). Function names only use
///   [A-Za-z0-9-], so the regex is literal.
/// - Lines consumed by `getline`, including the first line without '#'
///   that ends the block, are not checked against the pattern again.
/// - `getline` at end of file stops the block.
pub fn block_lines(src: &str, name: &str) -> Vec<String> {
    let needle = format!("function {name}");
    let lines: Vec<&str> = src.split('\n').collect();
    // awk doesn't see an empty record after a trailing newline.
    let n = if src.ends_with('\n') { lines.len() - 1 } else { lines.len() };
    let mut out = Vec::new();
    let mut i = 0;
    while i < n {
        if lines[i].contains(&needle) {
            i += 1;
            while i < n && lines[i].contains('#') {
                out.push(format!("    {}", lines[i].replace('#', "")));
                i += 1;
            }
            // The line that ended the block was consumed by getline.
            i += 1;
            continue;
        }
        i += 1;
    }
    out
}

/// -dot-help-print-cmd NAME SRC: exact stdout bytes.
pub fn print_cmd(name: &str, src_text: &str) -> String {
    // echo "${_fncname}()\n" -> name()\n\n (echo also processes escapes)
    let mut s = util::echo_escapes(&format!("{name}()\\n")).0;
    s.push('\n');
    for l in block_lines(src_text, name) {
        s.push_str(&l);
        s.push('\n');
    }
    s.push('\n'); // echo ""
    s
}

/// -dot-help [CMD]: list every command in `names` with its help block,
/// skipping blocks that mention @DEPRECATED.
///
/// Kept from the baseline: with CMD set, the filter pattern becomes `**`,
/// which matches every block, so only the leading blank line is printed.
pub fn help(names: &[String], cmd: &str, src_text: &str, out: &mut dyn Write) -> io::Result<i32> {
    let ignore = if cmd.is_empty() { "@DEPRECATED" } else { "" };
    let list: Vec<String> = if cmd.is_empty() {
        util::zsh_echo(out, "Available Commands:\\n")?;
        // cmdArray=( $(echo "$_cmds") ): echo, then split on whitespace.
        let joined = util::echo_escapes(&names.join("\n")).0;
        joined.split_whitespace().map(String::from).collect()
    } else {
        util::zsh_echo(out, "")?;
        vec![cmd.to_string()]
    };
    for name in &list {
        // _out=$(-dot-help-print-cmd ...): trailing newlines are removed.
        let mut text = print_cmd(name, src_text);
        while text.ends_with('\n') {
            text.pop();
        }
        // case "$_out" in *${ignore}*) skip
        if text.contains(ignore) {
            continue;
        }
        util::zsh_echo(out, &format!("{text}\\n"))?;
    }
    Ok(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    const SRC: &str = "function -dot-x() {\n  # Line one.\n  #   indented \\t tab\n  :\n}\n\nfunction -dot-x-more() {\n  # More.\n}\n";

    #[test]
    fn print_cmd_matches_baseline_bytes() {
        // Captured from the baseline zsh implementation.
        let want = "-dot-x()\n\n       Line one.\n         indented \\t tab\n       More.\n\n";
        assert_eq!(print_cmd("-dot-x", SRC), want);
    }

    #[test]
    fn consumed_lines_are_not_rematched() {
        let src = "function -dot-a() {\n  # doc\n  # function -dot-a() old\n  # tail\n}\n";
        // Each line is "    " + "  " + " text" (the '#' removed): 7 spaces.
        // The commented "function -dot-a()" line is printed once, not
        // treated as a new match.
        assert_eq!(block_lines(src, "-dot-a"), vec!["       doc", "       function -dot-a() old", "       tail"]);
    }

    #[test]
    fn help_filters_deprecated_and_echoes_escapes() {
        let src = "function -dot-a() {\n  # A \\t doc\n}\nfunction -dot-old() {\n  # @DEPRECATED\n}\n";
        let mut o = Vec::new();
        help(&["-dot-a".into(), "-dot-old".into()], "", src, &mut o).unwrap();
        assert_eq!(String::from_utf8(o).unwrap(), "Available Commands:\n\n-dot-a()\n\n       A \t doc\n\n");
    }

    #[test]
    fn help_with_command_prints_blank_line() {
        let mut o = Vec::new();
        help(&[], "-dot-a", "function -dot-a() {\n  # x\n}\n", &mut o).unwrap();
        assert_eq!(o, b"\n");
    }
}
