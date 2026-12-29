mod features;
mod nse_isolation;
mod nse_size;
mod swift_scaffold;

use std::env;
use std::path::{Path, PathBuf};
use std::process::ExitCode;

fn repo_root() -> PathBuf {
    // Compiled inside `<workspace>/crates/xtask`, so two parents up is the root.
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .and_then(Path::parent)
        .expect("crates/xtask must live two levels under workspace root")
        .to_path_buf()
}

fn usage() {
    eprintln!(
        "Usage:
  cargo xtask check [--skip-js-tests]
  cargo xtask check-features [--manifest <path>]
  cargo xtask check-nse-isolation [--root <path>]
  cargo xtask check-swift-scaffold [--root <path>] [--skip-js-tests]
  cargo xtask check-nse-size <path> [--max-bytes <N>]"
    );
}

fn run() -> Result<(), String> {
    let args: Vec<String> = env::args().skip(1).collect();
    let Some(cmd) = args.first().map(String::as_str) else {
        usage();
        return Err("missing subcommand".to_owned());
    };
    let rest = &args[1..];
    let root = repo_root();

    match cmd {
        "check" => {
            let mut skip_js_tests = false;
            for arg in rest {
                if arg == "--skip-js-tests" {
                    skip_js_tests = true;
                } else {
                    return Err(format!("unknown argument for check: {arg}"));
                }
            }
            features::check_all(&root.join("Cargo.toml"))?;
            nse_isolation::check(&root)?;
            swift_scaffold::check(&root, skip_js_tests)?;
            Ok(())
        }
        "check-features" => {
            let mut manifest = root.join("Cargo.toml");
            let mut i = 0;
            while i < rest.len() {
                if rest[i] == "--manifest" {
                    let val = rest
                        .get(i + 1)
                        .ok_or_else(|| "missing path after --manifest".to_owned())?;
                    manifest = PathBuf::from(val);
                    i += 2;
                } else {
                    return Err(format!("unknown argument for check-features: {}", rest[i]));
                }
            }
            features::check_all(&manifest)
        }
        "check-nse-isolation" => {
            let mut target_root = root;
            let mut i = 0;
            while i < rest.len() {
                if rest[i] == "--root" {
                    let val = rest
                        .get(i + 1)
                        .ok_or_else(|| "missing path after --root".to_owned())?;
                    target_root = PathBuf::from(val);
                    i += 2;
                } else {
                    return Err(format!(
                        "unknown argument for check-nse-isolation: {}",
                        rest[i]
                    ));
                }
            }
            nse_isolation::check(&target_root)
        }
        "check-swift-scaffold" => {
            let mut target_root = root;
            let mut skip_js_tests = false;
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--root" => {
                        let val = rest
                            .get(i + 1)
                            .ok_or_else(|| "missing path after --root".to_owned())?;
                        target_root = PathBuf::from(val);
                        i += 2;
                    }
                    "--skip-js-tests" => {
                        skip_js_tests = true;
                        i += 1;
                    }
                    other => {
                        return Err(format!(
                            "unknown argument for check-swift-scaffold: {other}"
                        ));
                    }
                }
            }
            swift_scaffold::check(&target_root, skip_js_tests)
        }
        "check-nse-size" => {
            let mut target_path: Option<PathBuf> = None;
            let mut max_bytes: Option<u64> = None;
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--max-bytes" => {
                        let val = rest
                            .get(i + 1)
                            .ok_or_else(|| "missing number after --max-bytes".to_owned())?;
                        max_bytes = Some(
                            val.parse::<u64>()
                                .map_err(|_| format!("invalid --max-bytes value: {val}"))?,
                        );
                        i += 2;
                    }
                    other if !other.starts_with('-') && target_path.is_none() => {
                        target_path = Some(PathBuf::from(other));
                        i += 1;
                    }
                    other => {
                        return Err(format!("unknown argument for check-nse-size: {other}"));
                    }
                }
            }
            let path = target_path
                .ok_or_else(|| "check-nse-size requires a <path> argument".to_owned())?;
            let budget = max_bytes.unwrap_or_else(nse_size::default_max_bytes);
            nse_size::check(&path, budget)
        }
        "-h" | "--help" | "help" => {
            usage();
            Ok(())
        }
        other => {
            usage();
            Err(format!("unknown subcommand: {other}"))
        }
    }
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("[xtask] error: {err}");
            ExitCode::FAILURE
        }
    }
}
