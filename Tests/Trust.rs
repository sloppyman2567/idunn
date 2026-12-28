#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::path::Path;
use std::process::Command;

use idunn::host_certificates::HostCertificates;
use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM, SECURITY};
use support::{TestDir, build_with, run_tool, tool_available, write_root};

const NAMES: &str = "subjectAltName=DNS:www.example.test,DNS:*.wild.test,DNS:foo*.part.test,\
                     IP:192.0.2.7,IP:2001:db8::7";
const SERVER: &str = "extendedKeyUsage=serverAuth";
const EC: &[&str] = &["ec", "-pkeyopt", "ec_paramgen_curve:P-256"];

struct Certificate {
    name: &'static str,
    owner: &'static str,
    issuer: &'static str,
    key: &'static [&'static str],
    hash: &'static str,
    days: &'static str,
    extensions: &'static [&'static str],
}

const LEAF: Certificate = Certificate {
    name: "good",
    owner: "/O=Test/CN=Good Ünit",
    issuer: "middle",
    key: EC,
    hash: "-sha256",
    days: "300",
    extensions: &["basicConstraints=critical,CA:false", NAMES, SERVER],
};
const ROOT: Certificate = Certificate {
    name: "root",
    owner: "/CN=Root",
    issuer: "root",
    days: "9000",
    extensions: &["basicConstraints=critical,CA:true"],
    ..LEAF
};

/// Each issuer is before those that it signs. The root lasts longer than the dates that
/// `Fixtures/Trust.m` checks, but does not begin earlier.
const CERTIFICATES: [Certificate; 13] = [
    ROOT,
    Certificate {
        name: "system",
        owner: "/CN=System",
        issuer: "system",
        ..ROOT
    },
    // It has the name of the middle one, but another key.
    Certificate {
        name: "false",
        owner: "/CN=Middle",
        issuer: "false",
        ..ROOT
    },
    Certificate {
        name: "middle",
        owner: "/CN=Middle",
        ..ROOT
    },
    LEAF,
    Certificate {
        name: "bysystem",
        issuer: "system",
        ..LEAF
    },
    Certificate {
        name: "forged",
        issuer: "false",
        ..LEAF
    },
    Certificate {
        name: "own",
        issuer: "own",
        ..LEAF
    },
    Certificate {
        name: "bynobody",
        owner: "/CN=Nobody",
        issuer: "good",
        ..LEAF
    },
    Certificate {
        name: "common",
        owner: "/CN=common.test",
        extensions: &["basicConstraints=critical,CA:false", SERVER],
        ..LEAF
    },
    Certificate {
        name: "long",
        days: "900",
        ..LEAF
    },
    Certificate {
        name: "client",
        extensions: &[
            "basicConstraints=critical,CA:false",
            NAMES,
            "extendedKeyUsage=clientAuth",
        ],
        ..LEAF
    },
    Certificate {
        name: "short",
        key: &["rsa:1024"],
        ..LEAF
    },
];
const WEAK: [Certificate; 2] = [
    Certificate {
        name: "tiny",
        key: &["rsa:512"],
        ..LEAF
    },
    Certificate {
        name: "sha1",
        hash: "-sha1",
        ..LEAF
    },
];

/// Make a certificate and its key with the `openssl` program.
fn make(folder: &Path, certificate: &Certificate) {
    let file = |name: &str, kind: &str| folder.join(format!("{name}.{kind}"));
    let openssl = || {
        let mut command = Command::new("openssl");
        command.env("OPENSSL_CONF", folder.join("openssl.cnf"));
        command
    };
    let Certificate { name, issuer, .. } = *certificate;
    run_tool(
        openssl()
            .args([
                "req",
                "-new",
                "-nodes",
                "-utf8",
                "-subj",
                certificate.owner,
                "-newkey",
            ])
            .args(certificate.key)
            .arg("-keyout")
            .arg(file(name, "key"))
            .arg("-out")
            .arg(file(name, "csr")),
    );
    let extensions = certificate.extensions.join("\n");
    fs::write(file(name, "ext"), extensions).expect("write extensions");
    let mut sign = openssl();
    sign.args([
        "x509",
        "-req",
        certificate.hash,
        "-days",
        certificate.days,
        "-in",
    ])
    .arg(file(name, "csr"))
    .arg("-extfile")
    .arg(file(name, "ext"));
    if issuer == name {
        sign.arg("-signkey").arg(file(name, "key"));
    } else {
        sign.arg("-CA").arg(file(issuer, "pem"));
        sign.arg("-CAkey")
            .arg(file(issuer, "key"))
            .arg("-CAcreateserial");
    }
    run_tool(sign.arg("-out").arg(file(name, "pem")));
    run_tool(
        openssl()
            .args(["x509", "-outform", "DER", "-in"])
            .arg(file(name, "pem"))
            .arg("-out")
            .arg(file(name, "der")),
    );
}

#[test]
fn trusts_only_good_certificates() {
    if let Err(error) = HostCertificates::open() {
        eprintln!("skipped: {error}");
        return;
    }
    if !tool_available("openssl") {
        eprintln!("skipped: openssl is not installed");
        return;
    }
    let dir = TestDir::new("trust");
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Trust.m");
    let libraries = [LIBSYSTEM, LIBOBJC, CORE_FOUNDATION, FOUNDATION, SECURITY];
    let root = write_root(&dir, &libraries);
    let options = ["-O1", "-fobjc-arc", "-fblocks", "-Wno-everything"];
    let link = ["-syslibroot", &root];
    let Some(program) = build_with(&dir, &source, &libraries, &options, &link) else {
        return;
    };
    // The settings of this computer may forbid keys that this test needs.
    let settings = "[req]\ndistinguished_name=name\n[name]\n";
    fs::write(dir.path().join("openssl.cnf"), settings).expect("write settings");
    for certificate in CERTIFICATES.iter().chain(&WEAK) {
        make(dir.path(), certificate);
    }
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(dir.path())
        .env("SSL_CERT_FILE", dir.path().join("system.pem"))
        .env("SSL_CERT_DIR", dir.path().join("none"))
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout);
    let errors = String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}{errors}");
}
