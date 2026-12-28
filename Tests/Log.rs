#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, write_root};

// What printf gives for the formats in Fixtures/Log.m.
const MESSAGES: [&str; 11] = [
    "plain 100%",
    "-1    42|42   |00042 +7 005 -3 -300 -1099511627776 4611686018427387904",
    "4294967295 ffffffff 0XABC 10 ff ffffffffffffffff 9",
    "    12|3.14|   2.500|0.5|1.500000e+03",
    "one|       two|thr|fo|(null)",
    "(\n    1\n) né (null) masked",
    "x é wide é 0x1234 0102feff",
    "open: No such file or directory",
    "5 <missing> <missing>",
    "<missing>",
    "% %",
];

#[test]
fn shows_messages_when_asked() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Log.m");
    let dir = TestDir::new("log");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let link = ["-syslibroot", &root];
    let compile = ["-fobjc-arc", "-O2", "-Wno-format"];
    let Some(program) = build_with(&dir, &source, &[FOUNDATION, LIBSYSTEM], &compile, &link) else {
        return;
    };
    let run = |argument: &[&str], variables: &[(&str, &str)]| {
        let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .arg(&program)
            .args(argument)
            .env_remove("OS_ACTIVITY_DT_MODE")
            .env_remove("OS_ACTIVITY_MODE")
            .envs(variables.iter().copied())
            .output()
            .expect("run idunn");
        let text = String::from_utf8_lossy(&output.stderr).into_owned();
        assert_eq!(output.status.code(), Some(42), "{text}");
        text
    };
    assert_eq!(run(&["off"], &[("OS_ACTIVITY_MODE", "debug")]), "");

    let shown = [("OS_ACTIVITY_DT_MODE", ""), ("OS_ACTIVITY_MODE", "info")];
    let text = run(&[], &shown);
    let mut rest = text.as_str();
    for message in MESSAGES {
        let is_default = message.starts_with("open");
        let source = if is_default {
            ""
        } else {
            "[com.example:first] "
        };
        let start = rest.find("] ").expect("process") + 2;
        rest = &rest[start..];
        let line = format!("{source}{message}\n");
        assert!(rest.starts_with(&line), "{line:?} is not at {rest:?}");
        rest = &rest[line.len()..];
    }
    assert_eq!(rest, "");
}
