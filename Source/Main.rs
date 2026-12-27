use std::env;
use std::ffi::OsString;
use std::fs;
use std::os::unix::ffi::OsStringExt;
use std::process::ExitCode;

use idunn::loader::Missing;
use idunn::runner::{RunMode, run_macho_file};
use idunn::signals;

const USAGE: &str = "usage: idunn [--allow-missing] [--argv0 name] <mach-o-file> [arguments...]";

fn main() -> ExitCode {
    let mut args = env::args_os().skip(1).peekable();
    let missing = match args.next_if(|argument| argument == "--allow-missing") {
        Some(_) => Missing::StopWhenUsed,
        None => Missing::Refuse,
    };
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
    // rest of the command line as argv[1..]. The host environment is passed through unchanged.
    let guest_args: Vec<Vec<u8>> = std::iter::once(name.unwrap_or_else(|| path.clone()).into_vec())
        .chain(rest.into_iter().map(OsStringExt::into_vec))
        .collect();
    let guest_env: Vec<Vec<u8>> = env::vars_os()
        .map(|(key, value)| {
            let mut entry = key.into_vec();
            entry.push(b'=');
            entry.extend(value.into_vec());
            entry
        })
        .collect();

    match run_macho_file(
        path.as_ref(),
        &bytes,
        RunMode::Jit,
        missing,
        &guest_args,
        &guest_env,
    ) {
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
