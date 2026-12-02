//! azimuth-core: ports of the azimuth zsh library functions that can run
//! as a separate process, plus the build-time generators (init.zsh, the
//! resolved startup list, and the bootstrap shell files).
//!
//! Each function follows the zsh original's observable behavior (stdout,
//! exit status, files touched, commands run). bench/test/*.test.zsh checks
//! that for both implementations. Known differences are documented on the
//! function.

pub mod bootstrap;
pub mod brew;
pub mod cache;
pub mod files;
pub mod fpath;
pub mod git;
pub mod help;
pub mod init;
pub mod util;

pub const VERSION: &str = env!("CARGO_PKG_VERSION");
