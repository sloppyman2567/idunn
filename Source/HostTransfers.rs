//! Requests over HTTP for `Source/Frameworks/Foundation/URLSession.m`, with the host's libcurl.
//!
//! Each session of the guest has a thread here, which runs all of its transfers. The guest
//! traps with `svc #0x57` and an operation in x16. It starts and cancels transfers, and one of
//! its threads waits for what happens to them: headers, data and the end. A transfer stops
//! reading while the guest has much data that it did not use yet.
//!
//! Redirections, cookies and what a program sees of a request are Foundation's part. libcurl
//! has the connections, TLS with the certificates that the host trusts, proxies, compression
//! and passwords.
//!
//! Numbers are from libcurl's `curl.h` and `multi.h`. Which error of `NSURLErrorDomain` belongs to
//! one of libcurl follows swift-corelibs-foundation's `MultiHandle.swift`, except for TLS, which it
//! does not tell apart.

use std::cell::{Cell, RefCell};
use std::collections::{HashMap, VecDeque};
use std::ffi::{CStr, CString, c_char, c_int, c_long, c_void};
use std::fs::File;
use std::io::{Cursor, PipeReader, PipeWriter, Read, Seek, SeekFrom, Write, pipe};
use std::os::fd::AsRawFd;
use std::path::PathBuf;
use std::ptr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};

use crate::host_library::{BridgeError, HostLibrary};
use crate::machine::{Guest, POLLIN, PollFd, Polled, lock};
use crate::signals::block_host_signals;
use crate::threads::watched;

pub const SVC_IMMEDIATE: u16 = 0x57;
const LIBRARY: &str = "libcurl";
// Debian has two that can do the same, and not always the first one.
const LIBRARY_FILES: [&CStr; 2] = [c"libcurl.so.4", c"libcurl-gnutls.so.4"];

/// A transfer waits when the guest has this much data that it did not use yet.
const MOST_WAITING: u64 = 1 << 20;
const MOST_REQUEST: u64 = 1 << 30;

const CURLE_OK: c_int = 0;
const CURLMSG_DONE: c_int = 1;
const CURL_GLOBAL_ALL: c_long = 3;
const CURL_WRITEFUNC_PAUSE: usize = 0x1000_0001;
const CURL_READFUNC_ABORT: usize = 0x1000_0000;
const CURL_ERROR_SIZE: usize = 256;
const CURLPAUSE_CONT: c_int = 0;
const CURLAUTH_BASIC_AND_DIGEST: c_long = 3;
const CURLPROTO_HTTP_AND_HTTPS: c_long = 3;
const CURLINFO_SSL_VERIFYRESULT: c_int = 0x20_0000 + 13;
const CURLINFO_OS_ERRNO: c_int = 0x20_0000 + 25;
const CURLMOPT_MAX_HOST_CONNECTIONS: c_int = 7;

/// Options of a transfer. Those from 10000 on take a pointer, from 20000 a function and from
/// 30000 a number of 64 bits, like all others here.
mod option {
    use std::ffi::c_int;
    pub const LOW_SPEED_LIMIT: c_int = 19;
    pub const LOW_SPEED_TIME: c_int = 20;
    pub const NOPROGRESS: c_int = 43;
    pub const NOBODY: c_int = 44;
    pub const UPLOAD: c_int = 46;
    pub const NOSIGNAL: c_int = 99;
    pub const HTTPAUTH: c_int = 107;
    pub const TIMEOUT_MS: c_int = 155;
    pub const CONNECTTIMEOUT_MS: c_int = 156;
    pub const PROTOCOLS: c_int = 181;
    pub const PATH_AS_IS: c_int = 234;
    pub const SUPPRESS_CONNECT_HEADERS: c_int = 265;
    pub const QUICK_EXIT: c_int = 322;
    pub const WRITEDATA: c_int = 10001;
    pub const URL: c_int = 10002;
    pub const READDATA: c_int = 10009;
    pub const ERRORBUFFER: c_int = 10010;
    pub const HTTPHEADER: c_int = 10023;
    pub const HEADERDATA: c_int = 10029;
    pub const CUSTOMREQUEST: c_int = 10036;
    pub const XFERINFODATA: c_int = 10057;
    pub const ACCEPT_ENCODING: c_int = 10102;
    pub const SEEKDATA: c_int = 10168;
    pub const USERNAME: c_int = 10173;
    pub const PASSWORD: c_int = 10174;
    pub const WRITEFUNCTION: c_int = 20011;
    pub const READFUNCTION: c_int = 20012;
    pub const HEADERFUNCTION: c_int = 20079;
    pub const SEEKFUNCTION: c_int = 20167;
    pub const XFERINFOFUNCTION: c_int = 20219;
    pub const INFILESIZE_LARGE: c_int = 30115;
}

type Easy = *mut c_void;
type Multi = *mut c_void;

/// `struct CURLMsg`
#[repr(C)]
struct Message {
    kind: c_int,
    easy: Easy,
    result: c_int,
}

/// `struct curl_slist`, a list of texts.
type TextList = *mut c_void;

struct Curl {
    global_init: unsafe extern "C" fn(c_long) -> c_int,
    easy_init: unsafe extern "C" fn() -> Easy,
    easy_setopt: unsafe extern "C" fn(Easy, c_int, ...) -> c_int,
    easy_getinfo: unsafe extern "C" fn(Easy, c_int, ...) -> c_int,
    easy_pause: unsafe extern "C" fn(Easy, c_int) -> c_int,
    easy_cleanup: unsafe extern "C" fn(Easy),
    easy_strerror: unsafe extern "C" fn(c_int) -> *const c_char,
    slist_append: unsafe extern "C" fn(TextList, *const c_char) -> TextList,
    slist_free_all: unsafe extern "C" fn(TextList),
    multi_init: unsafe extern "C" fn() -> Multi,
    multi_setopt: unsafe extern "C" fn(Multi, c_int, ...) -> c_int,
    multi_add_handle: unsafe extern "C" fn(Multi, Easy) -> c_int,
    multi_remove_handle: unsafe extern "C" fn(Multi, Easy) -> c_int,
    multi_perform: unsafe extern "C" fn(Multi, *mut c_int) -> c_int,
    multi_info_read: unsafe extern "C" fn(Multi, *mut c_int) -> *mut Message,
    multi_poll: unsafe extern "C" fn(Multi, *mut c_void, u32, c_int, *mut c_int) -> c_int,
    multi_wakeup: unsafe extern "C" fn(Multi) -> c_int,
    multi_cleanup: unsafe extern "C" fn(Multi) -> c_int,
    _library: HostLibrary,
}

// SAFETY: these are functions that any thread may call, and nobody uses the library's handle.
unsafe impl Send for Curl {}
unsafe impl Sync for Curl {}

impl Curl {
    fn open() -> Result<Self, BridgeError> {
        let library = HostLibrary::open(LIBRARY, LIBRARY_FILES[0])
            .or_else(|error| HostLibrary::open(LIBRARY, LIBRARY_FILES[1]).map_err(|_| error))?;
        macro_rules! function {
            ($name:literal) => {{
                let address = library.find($name);
                if address.is_null() {
                    return Err(BridgeError::FunctionMissing {
                        library: LIBRARY,
                        function: $name,
                    });
                }
                // SAFETY: the types above follow curl.h and multi.h, and the library stays open.
                unsafe { std::mem::transmute::<*mut c_void, _>(address) }
            }};
        }
        let curl = Self {
            global_init: function!("curl_global_init"),
            easy_init: function!("curl_easy_init"),
            easy_setopt: function!("curl_easy_setopt"),
            easy_getinfo: function!("curl_easy_getinfo"),
            easy_pause: function!("curl_easy_pause"),
            easy_cleanup: function!("curl_easy_cleanup"),
            easy_strerror: function!("curl_easy_strerror"),
            slist_append: function!("curl_slist_append"),
            slist_free_all: function!("curl_slist_free_all"),
            multi_init: function!("curl_multi_init"),
            multi_setopt: function!("curl_multi_setopt"),
            multi_add_handle: function!("curl_multi_add_handle"),
            multi_remove_handle: function!("curl_multi_remove_handle"),
            multi_perform: function!("curl_multi_perform"),
            multi_info_read: function!("curl_multi_info_read"),
            multi_poll: function!("curl_multi_poll"),
            multi_wakeup: function!("curl_multi_wakeup"),
            multi_cleanup: function!("curl_multi_cleanup"),
            _library: library,
        };
        // SAFETY: called once, before anything else of libcurl.
        unsafe { (curl.global_init)(CURL_GLOBAL_ALL) };
        Ok(curl)
    }
}

/// What happens to a transfer. The numbers are those of `enum event` in `URLSession.m`.
#[derive(Clone, Copy)]
enum EventKind {
    /// The first line of an answer and its headers, as they came.
    Headers = 1,
    Data = 2,
    /// Two numbers of 64 bits: how much of the body is sent, and its size.
    Sent = 3,
    /// An error of `NSURLErrorDomain` with 32 bits, or 0, and libcurl's text.
    End = 4,
}

struct Event {
    transfer: u64,
    kind: EventKind,
    bytes: Vec<u8>,
}

struct Events {
    waiting: Mutex<VecDeque<Event>>,
    /// Has a byte for each event.
    reader: PipeReader,
    writer: Mutex<PipeWriter>,
}

impl Events {
    fn add(&self, transfer: u64, kind: EventKind, bytes: Vec<u8>) {
        lock(&self.waiting).push_back(Event {
            transfer,
            kind,
            bytes,
        });
        let _ = lock(&self.writer).write_all(&[1]);
    }
}

enum Body {
    Bytes(Cursor<Vec<u8>>, u64),
    File(File, u64),
}

impl Body {
    fn size(&self) -> u64 {
        match self {
            Self::Bytes(_, size) | Self::File(_, size) => *size,
        }
    }
    fn read(&mut self, out: &mut [u8]) -> std::io::Result<usize> {
        match self {
            Self::Bytes(bytes, _) => bytes.read(out),
            Self::File(file, _) => file.read(out),
        }
    }
    fn seek(&mut self, to: u64) -> std::io::Result<u64> {
        match self {
            Self::Bytes(bytes, _) => bytes.seek(SeekFrom::Start(to)),
            Self::File(file, _) => file.seek(SeekFrom::Start(to)),
        }
    }
}

/// What the guest asks for. It comes as fields with a number, a size and bytes.
#[derive(Default)]
struct Request {
    url: CString,
    method: CString,
    headers: Vec<CString>,
    body: Option<Vec<u8>>,
    body_file: Option<PathBuf>,
    /// Seconds without any data.
    idle_limit: u64,
    /// Milliseconds for everything.
    limit: u64,
    user: Option<CString>,
    password: Option<CString>,
}

impl Request {
    /// `None` if something is wrong with it.
    fn read(mut bytes: &[u8]) -> Option<Self> {
        let mut request = Self::default();
        while !bytes.is_empty() {
            let field = u32::from_le_bytes(bytes.get(..4)?.try_into().ok()?);
            let size = u32::from_le_bytes(bytes.get(4..8)?.try_into().ok()?) as usize;
            let value = bytes.get(8..)?.get(..size)?;
            let text = || CString::new(value).ok();
            let number = || Some(u64::from_le_bytes(value.try_into().ok()?));
            match field {
                1 => request.url = text()?,
                2 => request.method = text()?,
                3 => request.headers.push(text()?),
                4 => request.body = Some(value.to_vec()),
                5 => {
                    use std::os::unix::ffi::OsStringExt;
                    let path = std::ffi::OsString::from_vec(value.to_vec());
                    request.body_file = Some(path.into());
                }
                6 => request.idle_limit = number()?,
                7 => request.limit = number()?,
                8 => request.user = Some(text()?),
                9 => request.password = Some(text()?),
                _ => return None,
            }
            bytes = &bytes[8 + size..];
        }
        Some(request)
    }
}

/// Only the session's thread uses it. libcurl calls back in the middle of its functions, so
/// everything that can change is in cells.
struct Transfer {
    number: u64,
    curl: Arc<Curl>,
    events: Arc<Events>,
    easy: Easy,
    headers: TextList,
    /// libcurl reads the file name and the rest while it runs.
    request: Request,
    body: RefCell<Option<Body>>,
    sent: Cell<u64>,
    /// The headers of the last answer, until they are complete.
    answer: RefCell<Vec<u8>>,
    is_answer_open: Cell<bool>,
    /// A refused password, which libcurl may still answer.
    refused: RefCell<Option<Vec<u8>>>,
    /// How much data the guest did not use yet.
    waiting: Cell<u64>,
    is_held: Cell<bool>,
    is_paused: Cell<bool>,
    error: Box<[u8; CURL_ERROR_SIZE]>,
}

impl Transfer {
    /// The error is one of `NSURLErrorDomain`.
    fn new(
        number: u64,
        request: Request,
        curl: &Arc<Curl>,
        events: &Arc<Events>,
    ) -> Result<Box<Self>, i32> {
        let body = match (&request.body_file, &request.body) {
            (Some(path), _) => {
                let file = File::open(path).map_err(|_| CANNOT_OPEN_FILE)?;
                let size = file.metadata().map_err(|_| CANNOT_OPEN_FILE)?.len();
                Some(Body::File(file, size))
            }
            (_, Some(bytes)) => Some(Body::Bytes(Cursor::new(bytes.clone()), bytes.len() as u64)),
            _ => None,
        };
        // SAFETY: takes nothing.
        let easy = unsafe { (curl.easy_init)() };
        if easy.is_null() {
            return Err(UNKNOWN);
        }
        let mut transfer = Box::new(Self {
            number,
            curl: Arc::clone(curl),
            events: Arc::clone(events),
            easy,
            headers: ptr::null_mut(),
            request,
            body: RefCell::new(body),
            sent: Cell::new(0),
            answer: RefCell::default(),
            is_answer_open: Cell::new(false),
            refused: RefCell::default(),
            waiting: Cell::new(0),
            is_held: Cell::new(false),
            is_paused: Cell::new(false),
            error: Box::new([0; CURL_ERROR_SIZE]),
        });
        for header in &transfer.request.headers {
            // SAFETY: the list copies the text. It is the old list if there is no memory.
            let longer = unsafe { (curl.slist_append)(transfer.headers, header.as_ptr()) };
            if !longer.is_null() {
                transfer.headers = longer;
            }
        }
        transfer.set_up()?;
        Ok(transfer)
    }

    fn set_up(&mut self) -> Result<(), i32> {
        let this: *const Self = self;
        let error = self.error.as_mut_ptr();
        let body_size = self.body.borrow().as_ref().map(Body::size);
        let request = &self.request;
        let is_head = request.method.as_bytes() == b"HEAD";
        let setopt = self.curl.easy_setopt;
        let easy = self.easy;
        // SAFETY: the kinds of values match the options, and what the pointers lead to lives as
        // long as the transfer, which is in a box.
        let number = |option: c_int, value: i64| unsafe { setopt(easy, option, value) };
        let pointer = |option: c_int, value: *const c_void| unsafe { setopt(easy, option, value) };
        let text = |option: c_int, value: &CStr| pointer(option, value.as_ptr().cast());

        if text(option::URL, &request.url) != CURLE_OK {
            return Err(BAD_URL);
        }
        pointer(option::ERRORBUFFER, error.cast());
        number(option::NOSIGNAL, 1);
        number(option::PROTOCOLS, CURLPROTO_HTTP_AND_HTTPS);
        number(option::PATH_AS_IS, 1);
        number(option::SUPPRESS_CONNECT_HEADERS, 1);
        text(option::CUSTOMREQUEST, &request.method);
        number(option::NOBODY, is_head.into());
        if let Some(size) = body_size {
            number(option::UPLOAD, 1);
            number(option::INFILESIZE_LARGE, size as i64);
            number(option::NOPROGRESS, 0);
        }
        // All that libcurl can decode.
        text(option::ACCEPT_ENCODING, c"");
        pointer(option::HTTPHEADER, self.headers);
        if let (Some(user), Some(password)) = (&request.user, &request.password) {
            text(option::USERNAME, user);
            text(option::PASSWORD, password);
            number(option::HTTPAUTH, CURLAUTH_BASIC_AND_DIGEST);
        }
        if request.idle_limit != 0 {
            number(option::LOW_SPEED_LIMIT, 1);
            number(option::LOW_SPEED_TIME, request.idle_limit as i64);
            let milliseconds = request.idle_limit.saturating_mul(1000);
            number(option::CONNECTTIMEOUT_MS, milliseconds as i64);
        }
        number(option::TIMEOUT_MS, request.limit as i64);
        for (data, function, address) in [
            (
                option::WRITEDATA,
                option::WRITEFUNCTION,
                take_data as *const c_void,
            ),
            (
                option::HEADERDATA,
                option::HEADERFUNCTION,
                take_header as *const c_void,
            ),
            (
                option::READDATA,
                option::READFUNCTION,
                give_body as *const c_void,
            ),
            (
                option::SEEKDATA,
                option::SEEKFUNCTION,
                seek_body as *const c_void,
            ),
            (
                option::XFERINFODATA,
                option::XFERINFOFUNCTION,
                note_progress as *const c_void,
            ),
        ] {
            pointer(data, this.cast());
            pointer(function, address);
        }
        Ok(())
    }

    fn add(&self, kind: EventKind, bytes: Vec<u8>) {
        self.events.add(self.number, kind, bytes);
    }

    /// The headers of an answer are complete.
    fn end_answer(&self) {
        let answer = self.answer.take();
        // "HTTP/1.1 200 OK" or "HTTP/2 200"
        let status = answer
            .split(|byte| *byte == b' ')
            .nth(1)
            .unwrap_or_default();
        match status {
            // The real answer follows.
            [b'1', _, _] if status != b"101" => {}
            [b'4', b'0', b'1'] if self.request.user.is_some() => {
                *self.refused.borrow_mut() = Some(answer);
            }
            _ => {
                self.refused.take();
                self.add(EventKind::Headers, answer);
            }
        }
    }

    /// libcurl has no other answer to a refused password.
    fn give_refused(&self) {
        if let Some(answer) = self.refused.take() {
            self.add(EventKind::Headers, answer);
        }
    }

    /// Go on reading if nothing is against it any more.
    fn go_on(&self) {
        if self.is_paused.get() && !self.is_held.get() && self.waiting.get() <= MOST_WAITING / 2 {
            self.is_paused.set(false);
            // SAFETY: the handle is open. This can call `take_data`.
            unsafe { (self.curl.easy_pause)(self.easy, CURLPAUSE_CONT) };
        }
    }

    fn end(&self, result: c_int) {
        self.give_refused();
        let information = |name| {
            let mut value: c_long = 0;
            // SAFETY: both of the names that are used give a long.
            unsafe { (self.curl.easy_getinfo)(self.easy, name, &mut value as *mut c_long) };
            value
        };
        let error = match result {
            CURLE_OK => 0,
            _ => foundation_error(
                result,
                information(CURLINFO_OS_ERRNO),
                information(CURLINFO_SSL_VERIFYRESULT),
            ),
        };
        let mut bytes = error.to_le_bytes().to_vec();
        if error != 0 {
            let text = CStr::from_bytes_until_nul(&self.error[..]).unwrap_or_default();
            let text = if text.is_empty() {
                // SAFETY: the text stays forever.
                unsafe { CStr::from_ptr((self.curl.easy_strerror)(result)) }
            } else {
                text
            };
            bytes.extend_from_slice(text.to_bytes());
        }
        self.add(EventKind::End, bytes);
    }
}

impl Drop for Transfer {
    fn drop(&mut self) {
        // SAFETY: the handle is in no list any more, and nothing uses it or its headers.
        unsafe {
            (self.curl.easy_cleanup)(self.easy);
            (self.curl.slist_free_all)(self.headers);
        }
    }
}

// SAFETY of the five functions: libcurl passes the transfer that `set_up` gave it, which lives
// longer than the handle, and `size * count` bytes.
unsafe extern "C" fn take_data(
    bytes: *const u8,
    size: usize,
    count: usize,
    t: *const Transfer,
) -> usize {
    let transfer = unsafe { &*t };
    if transfer.is_held.get() || transfer.waiting.get() > MOST_WAITING {
        transfer.is_paused.set(true);
        return CURL_WRITEFUNC_PAUSE;
    }
    transfer.give_refused();
    let bytes = unsafe { std::slice::from_raw_parts(bytes, size * count) }.to_vec();
    transfer
        .waiting
        .set(transfer.waiting.get() + bytes.len() as u64);
    transfer.add(EventKind::Data, bytes);
    size * count
}

unsafe extern "C" fn take_header(
    bytes: *const u8,
    size: usize,
    count: usize,
    t: *const Transfer,
) -> usize {
    let transfer = unsafe { &*t };
    let line = unsafe { std::slice::from_raw_parts(bytes, size * count) };
    if line.starts_with(b"HTTP/") {
        transfer.answer.borrow_mut().clear();
        transfer.is_answer_open.set(true);
    }
    // Headers after the data belong to no answer.
    if transfer.is_answer_open.get() {
        if line == b"\r\n" || line == b"\n" {
            transfer.is_answer_open.set(false);
            transfer.end_answer();
        } else {
            transfer.answer.borrow_mut().extend_from_slice(line);
        }
    }
    line.len()
}

unsafe extern "C" fn give_body(
    out: *mut u8,
    size: usize,
    count: usize,
    t: *const Transfer,
) -> usize {
    let transfer = unsafe { &*t };
    // The memory is libcurl's own and was written before.
    let out = unsafe { std::slice::from_raw_parts_mut(out, size * count) };
    match transfer.body.borrow_mut().as_mut() {
        Some(body) => body.read(out).unwrap_or(CURL_READFUNC_ABORT),
        None => 0,
    }
}

/// libcurl sends the body again after a refused password or a lost connection.
unsafe extern "C" fn seek_body(t: *const Transfer, offset: i64, origin: c_int) -> c_int {
    const CURL_SEEKFUNC_FAIL: c_int = 1;
    let transfer = unsafe { &*t };
    let mut body = transfer.body.borrow_mut();
    let moved = match (body.as_mut(), u64::try_from(offset), origin) {
        (Some(body), Ok(offset), 0) => body.seek(offset).is_ok(),
        _ => false,
    };
    if moved { 0 } else { CURL_SEEKFUNC_FAIL }
}

unsafe extern "C" fn note_progress(t: *const Transfer, _: i64, _: i64, _: i64, sent: i64) -> c_int {
    let transfer = unsafe { &*t };
    let sent = sent as u64;
    if sent > transfer.sent.get() {
        transfer.sent.set(sent);
        let size = transfer.body.borrow().as_ref().map_or(0, Body::size);
        transfer.add(EventKind::Sent, [sent, size].map(u64::to_le_bytes).concat());
    }
    0
}

// NSURLErrorDomain. The numbers for TLS are Apple's as in dotnet/macios, `Enum.cs`, because
// swift-corelibs-foundation has other ones.
const UNKNOWN: i32 = -1;
const BAD_URL: i32 = -1000;
const TIMED_OUT: i32 = -1001;
const UNSUPPORTED_URL: i32 = -1002;
const CANNOT_FIND_HOST: i32 = -1003;
const CANNOT_CONNECT: i32 = -1004;
const CONNECTION_LOST: i32 = -1005;
const NOT_CONNECTED: i32 = -1009;
const BAD_ANSWER: i32 = -1011;
const CANNOT_DECODE: i32 = -1016;
const CANNOT_PARSE: i32 = -1017;
const NOT_SECURE: i32 = -1200;
const CERTIFICATE_EXPIRED: i32 = -1201;
const CERTIFICATE_UNTRUSTED: i32 = -1202;
const CERTIFICATE_NOT_YET_VALID: i32 = -1204;
const CLIENT_CERTIFICATE_REQUIRED: i32 = -1206;
const CANNOT_OPEN_FILE: i32 = -3001;

fn foundation_error(result: c_int, os_error: c_long, certificate: c_long) -> i32 {
    const LINUX_ENETUNREACH: c_long = 101;
    const LINUX_ETIMEDOUT: c_long = 110;
    // Results of OpenSSL's check, from x509_vfy.h.
    const NOT_YET_VALID: c_long = 9;
    const HAS_EXPIRED: c_long = 10;
    match (result, os_error) {
        (1, _) => UNSUPPORTED_URL,         // CURLE_UNSUPPORTED_PROTOCOL
        (3, _) => BAD_URL,                 // CURLE_URL_MALFORMAT
        (5 | 6, _) => CANNOT_FIND_HOST,    // CURLE_COULDNT_RESOLVE_PROXY and _HOST
        (7, LINUX_ETIMEDOUT) => TIMED_OUT, // CURLE_COULDNT_CONNECT
        (7, LINUX_ENETUNREACH) => NOT_CONNECTED,
        (7, _) => CANNOT_CONNECT,
        (8, _) => CANNOT_PARSE,                    // CURLE_WEIRD_SERVER_REPLY
        (18 | 55 | 56 | 92, _) => CONNECTION_LOST, // _PARTIAL_FILE, _SEND, _RECV, _HTTP2_STREAM
        (28, _) => TIMED_OUT,                      // CURLE_OPERATION_TIMEDOUT
        (35, _) => NOT_SECURE,                     // CURLE_SSL_CONNECT_ERROR
        (52, _) => BAD_ANSWER,                     // CURLE_GOT_NOTHING
        (60, _) => match certificate {
            // CURLE_PEER_FAILED_VERIFICATION
            NOT_YET_VALID => CERTIFICATE_NOT_YET_VALID,
            HAS_EXPIRED => CERTIFICATE_EXPIRED,
            _ => CERTIFICATE_UNTRUSTED,
        },
        (61, _) => CANNOT_DECODE, // CURLE_BAD_CONTENT_ENCODING
        (98, _) => CLIENT_CERTIFICATE_REQUIRED, // CURLE_SSL_CLIENTCERT
        _ => UNKNOWN,
    }
}

enum Command {
    Start(u64, Request),
    Cancel(u64),
    /// The guest used some of the data.
    Used(u64, u64),
    Hold(u64, bool),
    /// End. All transfers are over.
    Finish,
    /// End now, because the process does.
    Quit,
}

struct Session {
    commands: Arc<Mutex<Vec<Command>>>,
    multi: Arc<MultiHandle>,
    thread: JoinHandle<()>,
}

/// Cleaned up by the last one who has it: the session's thread or the one that talks to it.
struct MultiHandle(Multi, Arc<Curl>);
// SAFETY: only the session's thread uses it, except for curl_multi_wakeup, which any thread may
// call.
unsafe impl Send for MultiHandle {}
unsafe impl Sync for MultiHandle {}

impl Drop for MultiHandle {
    fn drop(&mut self) {
        // SAFETY: nobody else has it, and it has no transfers.
        unsafe { (self.1.multi_cleanup)(self.0) };
    }
}

impl Session {
    fn new(curl: &Arc<Curl>, events: &Arc<Events>, connections: u64) -> Option<Self> {
        // SAFETY: takes nothing.
        let multi = unsafe { (curl.multi_init)() };
        if multi.is_null() {
            return None;
        }
        let multi = Arc::new(MultiHandle(multi, Arc::clone(curl)));
        let name = CURLMOPT_MAX_HOST_CONNECTIONS;
        // SAFETY: the option takes a long.
        unsafe { (curl.multi_setopt)(multi.0, name, connections as c_long) };
        let commands = Arc::new(Mutex::new(Vec::new()));
        let worker = Worker {
            curl: Arc::clone(curl),
            events: Arc::clone(events),
            commands: Arc::clone(&commands),
            multi: Arc::clone(&multi),
        };
        let blocked = block_host_signals();
        let thread = thread::Builder::new()
            .name("transfers".into())
            .spawn(watched(move || worker.run()));
        drop(blocked);
        Some(Self {
            commands,
            multi,
            thread: thread.ok()?,
        })
    }

    fn send(&self, command: Command) {
        lock(&self.commands).push(command);
        // SAFETY: this session has the handle.
        unsafe { (self.multi.1.multi_wakeup)(self.multi.0) };
    }
}

struct Worker {
    curl: Arc<Curl>,
    events: Arc<Events>,
    commands: Arc<Mutex<Vec<Command>>>,
    multi: Arc<MultiHandle>,
}

impl Worker {
    fn run(self) {
        let (curl, multi) = (Arc::clone(&self.curl), self.multi.0);
        let mut transfers: HashMap<u64, Box<Transfer>> = HashMap::new();
        loop {
            for command in std::mem::take(&mut *lock(&self.commands)) {
                match command {
                    Command::Start(number, request) => self.start(&mut transfers, number, request),
                    Command::Cancel(number) => {
                        if let Some(transfer) = transfers.remove(&number) {
                            // SAFETY: the transfer is in the list of this handle.
                            unsafe { (curl.multi_remove_handle)(multi, transfer.easy) };
                        }
                    }
                    Command::Used(number, count) => {
                        if let Some(transfer) = transfers.get(&number) {
                            transfer
                                .waiting
                                .set(transfer.waiting.get().saturating_sub(count));
                            transfer.go_on();
                        }
                    }
                    Command::Hold(number, is_held) => {
                        if let Some(transfer) = transfers.get(&number) {
                            transfer.is_held.set(is_held);
                            transfer.go_on();
                        }
                    }
                    Command::Finish => return,
                    Command::Quit => {
                        // Nothing is cleaned up. libcurl could wait for a slow name server.
                        std::mem::forget((transfers, self.multi));
                        return;
                    }
                }
            }
            let (mut running, mut left) = (0, 0);
            // SAFETY: the pointers lead to numbers.
            unsafe { (curl.multi_perform)(multi, &mut running) };
            loop {
                // SAFETY: the message is there until the next call of the library.
                let message = unsafe { (curl.multi_info_read)(multi, &mut left).as_ref() };
                let Some(message) = message else { break };
                let (easy, result) = (message.easy, message.result);
                if message.kind != CURLMSG_DONE {
                    continue;
                }
                let number = transfers
                    .values()
                    .find(|t| t.easy == easy)
                    .map(|t| t.number);
                if let Some(transfer) = number.and_then(|number| transfers.remove(&number)) {
                    transfer.end(result);
                    // SAFETY: the transfer is in the list of this handle.
                    unsafe { (curl.multi_remove_handle)(multi, easy) };
                }
            }
            // SAFETY: there are no other descriptors. A command wakes it up.
            unsafe { (curl.multi_poll)(multi, ptr::null_mut(), 0, 60_000, ptr::null_mut()) };
        }
    }

    fn start(&self, transfers: &mut HashMap<u64, Box<Transfer>>, number: u64, request: Request) {
        match Transfer::new(number, request, &self.curl, &self.events) {
            Ok(transfer) => {
                // Do not wait for a slow name server after a cancellation. Older ones do.
                // SAFETY: the option takes a long, and the handle is new.
                unsafe {
                    (self.curl.easy_setopt)(transfer.easy, option::QUICK_EXIT, 1 as c_long);
                    (self.curl.multi_add_handle)(self.multi.0, transfer.easy);
                }
                transfers.insert(number, transfer);
            }
            Err(error) => {
                (self.events).add(number, EventKind::End, error.to_le_bytes().to_vec());
            }
        }
    }
}

pub struct HostTransfers {
    curl: Arc<Curl>,
    events: Arc<Events>,
    sessions: Mutex<HashMap<u64, Session>>,
    /// Threads of sessions that are over.
    ending: Mutex<Vec<JoinHandle<()>>>,
    /// The bytes of the event that the guest looks at.
    current: Mutex<Vec<u8>>,
    last: AtomicU64,
    /// The threads are not in a forked child.
    process: u32,
}

impl HostTransfers {
    pub fn open() -> Result<Self, BridgeError> {
        let (reader, writer) = pipe().map_err(|error| BridgeError::LibraryMissing {
            library: LIBRARY,
            reason: error.to_string(),
        })?;
        Ok(Self {
            curl: Arc::new(Curl::open()?),
            events: Arc::new(Events {
                waiting: Mutex::default(),
                reader,
                writer: Mutex::new(writer),
            }),
            sessions: Mutex::default(),
            ending: Mutex::default(),
            current: Mutex::default(),
            last: AtomicU64::new(0),
            process: std::process::id(),
        })
    }

    /// The new x0 and x1, or `None` if a signal came first and the guest has to make the call
    /// again. x0 is a session, except in the calls about events.
    pub fn call(&self, guest: &Guest, operation: u64) -> Result<Option<(u64, u64)>, BridgeError> {
        if std::process::id() != self.process {
            return Ok(Some((0, 0)));
        }
        let [x0, x1, x2] = [0, 1, 2].map(|x| guest.x(x));
        let send = |command| {
            if let Some(session) = lock(&self.sessions).get(&x0) {
                session.send(command);
            }
            Ok(Some((0, 0)))
        };
        let next = || self.last.fetch_add(1, Ordering::Relaxed) + 1;
        match operation {
            // A session with a limit of connections to one host.
            0 => {
                let Some(session) = Session::new(&self.curl, &self.events, x0) else {
                    return Ok(Some((0, 0)));
                };
                let number = next();
                lock(&self.sessions).insert(number, session);
                Ok(Some((number, 0)))
            }
            // The request is at x1 with x2 bytes. The result is the transfer's number.
            1 => {
                let mut bytes = vec![0; x2.min(MOST_REQUEST) as usize];
                if x2 > MOST_REQUEST || !guest.read(x1, &mut bytes) {
                    return Err(BridgeError::BadPointer {
                        function: "curl_multi_add_handle",
                        address: x1,
                    });
                }
                let Some(request) = Request::read(&bytes) else {
                    return Ok(Some((0, 0)));
                };
                let number = next();
                send(Command::Start(number, request))?;
                Ok(Some((number, 0)))
            }
            2 => send(Command::Cancel(x1)),
            3 => send(Command::Used(x1, x2)),
            4 => send(Command::Hold(x1, x2 != 0)),
            // The guest has no transfers in the session any more.
            5 => {
                if let Some(session) = lock(&self.sessions).remove(&x0) {
                    session.send(Command::Finish);
                    lock(&self.ending).push(session.thread);
                }
                Ok(Some((0, 0)))
            }
            6 => Ok(self.wait(guest)),
            7 => {
                let bytes = std::mem::take(&mut *lock(&self.current));
                if !bytes.is_empty() && !guest.write(x0, &bytes) {
                    return Err(BridgeError::BadPointer {
                        function: "curl_multi_info_read",
                        address: x0,
                    });
                }
                Ok(Some((0, 0)))
            }
            _ => Err(BridgeError::UnknownFunction {
                library: LIBRARY,
                number: operation,
            }),
        }
    }

    /// The next event: the transfer in x0, and in x1 the kind and, from bit 8 on, the size.
    /// Only one thread of the guest asks.
    fn wait(&self, guest: &Guest) -> Option<(u64, u64)> {
        let mut fds = [PollFd::new(self.events.reader.as_raw_fd(), POLLIN)];
        match guest.poll(&mut fds, None) {
            Ok(Polled::Done) => {}
            Ok(Polled::Ended | Polled::Interrupted) => return None,
            Err(_) => return Some((0, 0)),
        }
        let _ = (&self.events.reader).read_exact(&mut [0]);
        let Some(event) = lock(&self.events.waiting).pop_front() else {
            return Some((0, 0));
        };
        let what = event.kind as u64 | (event.bytes.len() as u64) << 8;
        *lock(&self.current) = event.bytes;
        Some((event.transfer, what))
    }
}

/// The threads must be gone before the host's libraries clean up at the end of the process.
impl Drop for HostTransfers {
    fn drop(&mut self) {
        if std::process::id() != self.process {
            return;
        }
        let sessions = std::mem::take(&mut *lock(&self.sessions));
        for session in sessions.values() {
            session.send(Command::Quit);
        }
        let threads = sessions.into_values().map(|session| session.thread);
        for thread in threads.chain(std::mem::take(&mut *lock(&self.ending))) {
            let _ = thread.join();
        }
    }
}
