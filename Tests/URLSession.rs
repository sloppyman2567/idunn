#[path = "Support/mod.rs"]
mod support;

use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::Path;
use std::process::Command;
use std::thread;
use std::time::Duration;

use idunn::host_transfers::HostTransfers;
use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, write_root};

/// "unpacked", from Python's `gzip.compress`.
const GZIP: [u8; 28] = [
    0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xff, 0x2b, 0xcd, 0x2b, 0x48, 0x4c, 0xce,
    0x4e, 0x4d, 0x01, 0x00, 0x96, 0x62, 0x2f, 0xca, 0x08, 0x00, 0x00, 0x00,
];

/// Answers the requests of one connection.
fn serve(stream: TcpStream, address: &str, second: &str) {
    let mut reader = BufReader::new(stream.try_clone().expect("clone stream"));
    let mut out = stream;
    loop {
        let mut lines = Vec::new();
        for line in reader.by_ref().lines() {
            match line {
                Ok(line) if line.is_empty() => break,
                Ok(line) => lines.push(line),
                Err(_) => return,
            }
        }
        let Some(first) = lines.first() else { return };
        let mut words = first.split(' ');
        let (method, path) = (words.next().unwrap(), words.next().unwrap());
        let header = |name: &str| {
            let line = lines[1..].iter().find_map(|line| {
                let (key, value) = line.split_once(": ")?;
                key.eq_ignore_ascii_case(name).then_some(value)
            });
            line.unwrap_or("")
        };
        let mut body = vec![0; header("content-length").parse().unwrap_or(0)];
        if reader.read_exact(&mut body).is_err() {
            return;
        }
        let mut answer = |status: &str, headers: &str, bytes: &[u8]| {
            let length = bytes.len();
            let head = format!("HTTP/1.1 {status}\r\nContent-Length: {length}\r\n{headers}\r\n");
            let _ = out.write_all(head.as_bytes());
            if method != "HEAD" {
                let _ = out.write_all(bytes);
            }
        };
        let page = format!("{method} {path}");
        let segments: Vec<&str> = path[1..].split(['/', '?']).collect();
        match segments[..] {
            ["hello", ..] => answer(
                "200 OK",
                "content-type: Text/Plain; charset=\"UTF-8\"\r\nx-Own: 1\r\nX-own: 2\r\n",
                page.as_bytes(),
            ),
            ["file"] => answer(
                "200 OK",
                "Content-Disposition: attachment; filename=\"a/b.txt\"\r\n",
                b"",
            ),
            ["gzip"] => answer("200 OK", "Content-Encoding: gzip\r\n", &GZIP),
            ["chunks"] => {
                let head = b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n";
                let _ = out.write_all(head);
                let _ = out.write_all(b"4\r\none \r\n3\r\ntwo\r\n0\r\n\r\n");
            }
            ["echo"] => {
                let headers: Vec<String> = lines[1..]
                    .iter()
                    .map(|line| {
                        let (name, value) = line.split_once(':').unwrap();
                        format!("{}:{value}\n", name.to_lowercase())
                    })
                    .collect();
                let text = format!(
                    "{page}\n{}\n{}",
                    headers.concat(),
                    String::from_utf8_lossy(&body)
                );
                answer("200 OK", "", text.as_bytes());
            }
            ["count"] => answer("200 OK", "", format!("{method} {}", body.len()).as_bytes()),
            ["redirect", status, ref rest @ ..] => {
                let to = rest.first().unwrap_or(&"hello");
                let headers = format!("Location: /{to}\r\n");
                answer(&format!("{status} Moved"), &headers, b"moved");
            }
            ["loop"] => answer("302 Found", "Location: /loop\r\n", b""),
            // The same server under another name
            ["elsewhere"] => {
                let other = address.replace("127.0.0.1", "localhost");
                answer("302 Found", &format!("Location: {other}/echo\r\n"), b"");
            }
            ["port"] => answer("302 Found", &format!("Location: {second}/echo\r\n"), b""),
            ["cookies", "set"] => answer(
                "200 OK",
                "Set-Cookie: one=1; Path=/; HttpOnly; Expires=Fri, 01 Jan 2100 00:00:00 GMT\r\n\
                 Set-Cookie: two=a=b\r\nSet-Cookie: safe=1; Secure\r\n\
                 Set-Cookie: other=1; Domain=example.com\r\n",
                b"",
            ),
            ["cookies", "remove"] => answer(
                "302 Found",
                "Location: /hello\r\n\
                 Set-Cookie: one=; Path=/; Expires=Thu, 01-Jan-1970 00:00:00 GMT\r\n",
                b"",
            ),
            ["cookies", "show"] | ["show"] => answer("200 OK", "", header("cookie").as_bytes()),
            ["big"] => {
                let bytes: Vec<u8> = (0..3_000_000).map(|i| (i % 251) as u8).collect();
                answer("200 OK", "", &bytes);
            }
            // "me:right"
            ["password"] if header("authorization") == "Basic bWU6cmlnaHQ=" => {
                answer("200 OK", "", b"welcome");
            }
            ["password"] => {
                let headers = "WWW-Authenticate: Basic realm=\"the realm\"\r\n";
                answer("401 Unauthorized", headers, b"who?");
            }
            ["cut"] => {
                let _ = out.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nshort");
                return;
            }
            ["close"] => return,
            ["slow"] => {
                let _ = out.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nstart");
                thread::sleep(Duration::from_secs(20));
                return;
            }
            ["ticks"] => {
                let _ = out.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 30\r\n\r\n");
                for _ in 0..30 {
                    let _ = out.write_all(b".");
                    thread::sleep(Duration::from_millis(40));
                }
            }
            _ => answer("404 Not Found", "", b"nothing"),
        }
    }
}

#[test]
fn loads_from_servers() {
    if let Err(error) = HostTransfers::open() {
        eprintln!("skipped: {error}");
        return;
    }
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/URLSession.m");
    let dir = TestDir::new("url-session");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let libraries = [FOUNDATION, LIBSYSTEM];
    let compile = ["-fobjc-arc", "-fobjc-exceptions", "-O2"];
    let link = ["-syslibroot", &root];
    let Some(program) = build_with(&dir, &source, &libraries, &compile, &link) else {
        return;
    };

    // Two ports, which are two servers for a program.
    let listeners = [(); 2].map(|()| TcpListener::bind("127.0.0.1:0").expect("listen"));
    let addresses =
        [0, 1].map(|i| format!("http://{}", listeners[i].local_addr().expect("address")));
    let address = addresses[0].clone();
    for listener in listeners {
        let addresses = addresses.clone();
        thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let [first, second] = addresses.clone();
                thread::spawn(move || serve(stream, &first, &second));
            }
        });
    }
    // Nobody listens there after this.
    let free = TcpListener::bind("127.0.0.1:0").expect("listen");
    let nobody = format!("http://{}/", free.local_addr().expect("address"));
    drop(free);

    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .args([&address, &nobody])
        .env_remove("http_proxy")
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}");
}
