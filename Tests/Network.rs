#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::{Command, Output};

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM, NETWORK};
use support::{TestDir, build_with, write_root};

/// Runs commands in a network of their own, which has only the loopback.
fn in_own_network(commands: &str, program: &Path) -> Output {
    let commands = format!("set -e; mount -t sysfs none /sys; {commands}");
    Command::new("unshare")
        .args(["-rnm", "sh", "-c", &commands, "sh"])
        .arg(env!("CARGO_BIN_EXE_idunn"))
        .arg(program)
        .output()
        .expect("run unshare")
}

#[test]
fn a_path_monitor_follows_the_network() {
    let dir = TestDir::new("network");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let Some(program) = build_with(
        &dir,
        &Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Network.m"),
        &[NETWORK, FOUNDATION, LIBSYSTEM],
        &["-fobjc-arc", "-O2"],
        &["-syslibroot", &root],
    ) else {
        return;
    };
    // The computer's own network, whatever it is.
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg("1")
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout);
    assert_eq!(output.status.code(), Some(42), "{text}");

    let works =
        |command: &mut Command| command.output().is_ok_and(|output| output.status.success());
    let setup = "mount -t sysfs none /sys; ip link add d0 type dummy";
    if !works(Command::new("unshare").args(["-rnm", "sh", "-ec", setup])) {
        eprintln!("skipped: no network for tests, which needs unshare, ip and user namespaces");
        return;
    }
    // Two interfaces, of which the second is better. One route goes, then the other.
    let commands = "ip link add d0 type dummy; ip link add d1 type dummy; \
         ip address add 10.0.0.2/24 dev d0; ip address add 10.0.1.2/24 dev d1; \
         ip link set d0 up; ip link set d1 up; \
         ip route add default via 10.0.0.1 metric 200; ip route add default via 10.0.1.1 metric 100; \
         \"$1\" \"$2\" 3 & sleep 1; ip route delete default via 10.0.1.1; \
         sleep 3; ip route delete default via 10.0.0.1; wait $!";
    let output = in_own_network(commands, &program);
    let text = String::from_utf8_lossy(&output.stdout);
    let errors = String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}{errors}");
    assert_eq!(text, "online ipv4 d1:0 d0:0\nonline ipv4 d0:0\noffline\n");
}
