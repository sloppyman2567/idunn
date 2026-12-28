use std::env;
use std::ffi::OsString;
use std::fs;
use std::os::unix::ffi::OsStringExt;
use std::path::Path;
use std::process::ExitCode;

use idunn::host_window;
use idunn::missing::Missing;
use idunn::runner::{RunMode, run_macho_file};
use idunn::signals;

const USAGE: &str = "usage: idunn [--allow-missing | --stub-missing] [--touch-keys] [--argv0 name] <mach-o-file> [arguments...]";
/// For UIKit: keys are touches.
const TOUCH_KEYS: &str = "IDUNN_TOUCH_KEYS";

fn main() -> ExitCode {
    let mut args = env::args_os().skip(1).peekable();
    let option = args.peek().and_then(|argument| argument.to_str());
    let missing = option.and_then(Missing::from_option);
    if missing.is_some() {
        args.next();
    }
    let missing = missing.unwrap_or(Missing::Refuse);
    let touch_keys = args.next_if(|argument| argument == "--touch-keys");
    let name = args
        .next_if(|argument| argument == "--argv0")
        .and_then(|_| args.next());
    let Some(path) = args.next() else {
        eprintln!("{USAGE}");
        return ExitCode::from(64);
    };
    let rest: Vec<OsString> = args.collect();

    if matches!(path.to_str(), Some("--version" | "-V")) {
        if !rest.is_empty() {
            eprintln!("{USAGE}");
            return ExitCode::from(64);
        }
        println!("idunn {}", env!("CARGO_PKG_VERSION"));
        return ExitCode::SUCCESS;
    }

    let bytes = match fs::read(&path) {
        Ok(bytes) => bytes,
        Err(error) => {
            eprintln!("idunn: cannot read {}: {error}", path.to_string_lossy());
            return ExitCode::from(1);
        }
    };

    // The guest sees the path as argv[0], unless there is another name, and the
    // rest of the command line as argv[1..].
    let guest_args: Vec<Vec<u8>> = std::iter::once(name.unwrap_or_else(|| path.clone()).into_vec())
        .chain(rest.into_iter().map(OsStringExt::into_vec))
        .collect();
    // It also sees the host's environment, and where the host describes terminals.
    let guest_env: Vec<Vec<u8>> = env::vars_os()
        .chain(terminal_folders())
        .chain(touch_keys.map(|_| (TOUCH_KEYS.into(), "1".into())))
        .map(|(key, value)| {
            let mut entry = key.into_vec();
            entry.push(b'=');
            entry.extend(value.into_vec());
            entry
        })
        .collect();

    let outcome = run_macho_file(
        path.as_ref(),
        &bytes,
        RunMode::Jit,
        missing,
        &guest_args,
        &guest_env,
    );
    host_window::stop();
    match outcome {
        Ok(result) => {
            if let Some(signal) = result.signal {
                signals::end_process_with(signal);
            }
            ExitCode::from((result.exit_code & 0xff) as u8)
        }
        Err(error) => {
            eprintln!("idunn: {}: {error}", path.to_string_lossy());
            ExitCode::from(1)
        }
    }
}

/// A program can bring its own ncurses, which only looks where Homebrew keeps
/// its files. `TERMINFO_DIRS` leads it to the host's descriptions of terminals.
fn terminal_folders() -> Option<(OsString, OsString)> {
    const FOLDERS: [&str; 3] = ["/etc/terminfo", "/lib/terminfo", "/usr/share/terminfo"];
    let is_set = |name| env::var_os(name).is_some();
    if !is_set("TERM") || is_set("TERMINFO") || is_set("TERMINFO_DIRS") {
        return None;
    }
    let folders = FOLDERS
        .into_iter()
        .filter(|folder| Path::new(folder).is_dir());
    let value = env::join_paths(folders).ok()?;
    Some(("TERMINFO_DIRS".into(), value))
}
