//! Checks certificates for `Source/Frameworks/Security/Trust.m`, with the host's OpenSSL and the
//! roots that this computer trusts.
//!
//! The guest traps with `svc #0x58` and an operation in x16. It sends certificates as bytes and gets
//! bytes back, so nothing of OpenSSL is ever visible to it. Whatever goes wrong here counts as
//! "not trusted".
//!
//! What a policy asks for is from `SecPolicy.c` and `SecPolicyLeafCallbacks.c` in Apple's Security,
//! results and their order are from `SecPolicyChecks.list` and `SecTrustInternal.h`, and numbers from
//! `SecBase.h` and `SecTrust.h`. Those of OpenSSL are from its `x509_vfy.h` and `x509v3.h`.

use std::ffi::{CStr, CString, c_char, c_int, c_long, c_uint, c_ulong, c_void};
use std::net::IpAddr;
use std::ptr;
use std::sync::OnceLock;

use crate::host_library::{BridgeError, HostLibrary};
use crate::machine::Guest;

pub const SVC_IMMEDIATE: u16 = 0x58;
const LIBRARY: &str = "OpenSSL";
const LIBRARY_FILES: [&CStr; 2] = [c"libcrypto.so.4", c"libcrypto.so.3"];
/// More than any program has in one chain.
const MOST_BYTES: u64 = 1 << 24;

const RESULT_UNSPECIFIED: u32 = 4;
const RESULT_RECOVERABLE: u32 = 5;
const RESULT_FATAL: u32 = 6;

const POLICY_SERVER: u32 = 1;
const POLICY_CLIENT: u32 = 2;
/// A policy that wants an answer about revocation, which nothing here can get.
const POLICY_NEEDS_REVOCATION: u32 = 3;
const NO_NAME: u32 = u32::MAX;
const ANCHORS_ONLY: u32 = 1;

const FLAG_PARTIAL_CHAIN: c_ulong = 0x8_0000;
const PURPOSE_CLIENT: c_int = 1;
const PURPOSE_SERVER: c_int = 2;
/// No partial wildcards, and never the common name.
const NAME_FLAGS: c_uint = 0x4 | 0x20;
const ERROR_HOST_NAME: c_int = 62;

/// `NID_commonName`, `NID_organizationalUnitName` and `NID_organizationName`
const NAME_PARTS: [c_int; 3] = [13, 18, 17];

/// Apple's limit for certificates of servers from 1 July 2019 on: 825 days and an hour. The time
/// is that of `set_ssl_validity_periods`.
const LONG_VALIDITY_FROM: i64 = 1_561_935_600;
const MOST_DAYS: c_int = 825;
const SLIP: c_int = 3600;

type Certificate = *mut c_void;
type Store = *mut c_void;
type Context = *mut c_void;
type Stack = *mut c_void;
type Asn1 = *const c_void;
type Callback = unsafe extern "C" fn(c_int, Context) -> c_int;

/// The functions of libcrypto, which have the same names and types in OpenSSL 3 and 4.
macro_rules! functions {
    ($($name:ident($($argument:ty),*) $(-> $result:ty)?;)*) => {
        #[allow(non_snake_case)]
        struct Crypto {
            $($name: unsafe extern "C" fn($($argument),*) $(-> $result)?,)*
        }

        impl Crypto {
            fn open(library: &HostLibrary) -> Result<Self, BridgeError> {
                Ok(Self {
                    $($name: {
                        let function = stringify!($name);
                        let address = library.find(function);
                        if address.is_null() {
                            return Err(BridgeError::FunctionMissing { library: LIBRARY, function });
                        }
                        // SAFETY: the types are those of OpenSSL's headers, and the library stays open.
                        unsafe {
                            std::mem::transmute::<
                                *mut c_void,
                                unsafe extern "C" fn($($argument),*) $(-> $result)?,
                            >(address)
                        }
                    },)*
                })
            }
        }
    };
}

functions! {
    d2i_X509(*mut Certificate, *mut *const u8, c_long) -> Certificate;
    i2d_X509(Certificate, *mut *mut u8) -> c_int;
    X509_free(Certificate);
    X509_get_subject_name(Certificate) -> *const c_void;
    X509_get0_notBefore(Certificate) -> Asn1;
    X509_get0_notAfter(Certificate) -> Asn1;
    X509_NAME_get_index_by_NID(*const c_void, c_int, c_int) -> c_int;
    X509_NAME_get_entry(*const c_void, c_int) -> *const c_void;
    X509_NAME_ENTRY_get_data(*const c_void) -> Asn1;
    ASN1_STRING_to_UTF8(*mut *mut u8, Asn1) -> c_int;
    ASN1_TIME_diff(*mut c_int, *mut c_int, Asn1, Asn1) -> c_int;
    ASN1_TIME_cmp_time_t(Asn1, i64) -> c_int;
    X509_STORE_new() -> Store;
    X509_STORE_free(Store);
    X509_STORE_set_default_paths(Store) -> c_int;
    X509_STORE_add_cert(Store, Certificate) -> c_int;
    X509_STORE_CTX_new() -> Context;
    X509_STORE_CTX_free(Context);
    X509_STORE_CTX_init(Context, Store, Certificate, Stack) -> c_int;
    X509_STORE_CTX_set_verify_cb(Context, Callback);
    X509_STORE_CTX_set_ex_data(Context, c_int, *mut c_void) -> c_int;
    X509_STORE_CTX_get_error(Context) -> c_int;
    X509_STORE_CTX_get_error_depth(Context) -> c_int;
    X509_STORE_CTX_get_ex_data(Context, c_int) -> *mut c_void;
    X509_STORE_CTX_get0_chain(Context) -> Stack;
    X509_STORE_CTX_get0_param(Context) -> *mut c_void;
    X509_VERIFY_PARAM_set_time(*mut c_void, i64);
    X509_VERIFY_PARAM_set_flags(*mut c_void, c_ulong) -> c_int;
    X509_VERIFY_PARAM_set_purpose(*mut c_void, c_int) -> c_int;
    X509_VERIFY_PARAM_set_auth_level(*mut c_void, c_int);
    X509_VERIFY_PARAM_set_hostflags(*mut c_void, c_uint);
    X509_VERIFY_PARAM_set1_host(*mut c_void, *const c_char, usize) -> c_int;
    X509_VERIFY_PARAM_set1_ip_asc(*mut c_void, *const c_char) -> c_int;
    X509_verify_cert(Context) -> c_int;
    OPENSSL_sk_new_null() -> Stack;
    OPENSSL_sk_push(Stack, *const c_void) -> c_int;
    OPENSSL_sk_num(Stack) -> c_int;
    OPENSSL_sk_value(Stack, c_int) -> *mut c_void;
    OPENSSL_sk_free(Stack);
    CRYPTO_free(*mut c_void, *const c_char, c_int);
    ERR_clear_error();
}

/// Frees what it holds with the function next to it.
struct Owned(*mut c_void, unsafe extern "C" fn(*mut c_void));

impl Drop for Owned {
    fn drop(&mut self) {
        // SAFETY: this owns the object, and the function is the one for its type.
        unsafe { (self.1)(self.0) }
    }
}

// SAFETY: only the store of this computer's roots is shared, and OpenSSL locks stores itself.
unsafe impl Send for Owned {}
// SAFETY: as above
unsafe impl Sync for Owned {}

/// Why a certificate is not trusted, in the order of `SecTrustErrorSubType`: the first counts.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Kind {
    KeySize,
    WeakHash,
    Compliance,
    Pinning,
    Trust,
    Usage,
    Name,
    Expired,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
struct Problem {
    kind: Kind,
    /// Place in the chain.
    index: u32,
    status: i32,
    is_fatal: bool,
}

impl Problem {
    fn new(kind: Kind, index: u32, status: i32) -> Self {
        Self {
            kind,
            index,
            status,
            is_fatal: false,
        }
    }

    /// The check of Apple's that finds what OpenSSL's error says.
    fn from_error(error: c_int, index: u32, is_server: bool) -> Self {
        let (kind, status) = match error {
            9 | 10 | 13 | 14 => (Kind::Expired, -67818), // TemporalValidity, also if not valid yet
            2 | 20 | 21 => (Kind::Trust, -25318),        // MissingIntermediate
            25 => (Kind::Compliance, -67611),            // BasicConstraintsPathLen
            26 => (Kind::Usage, -67609),                 // ExtendedKeyUsage
            32 | 37 | 79 => (Kind::Compliance, -67605),  // BasicConstraintsCA
            34 => (Kind::Compliance, -67603),            // CriticalExtensions
            47..=49 | 51..=53 => (Kind::Compliance, -67689), // NameConstraints
            ERROR_HOST_NAME | 64 => (Kind::Name, -67602), // SSLHostname
            66 | 67 => (Kind::KeySize, -67735),          // KeySize or WeakKeySize
            68 => (Kind::WeakHash, -67815),              // SignatureHashAlgorithms or WeakSignature
            _ => (Kind::Trust, -67843),                  // AnchorTrusted
        };
        // Servers need more than others, and what is only too weak for them is not fatal.
        let is_fatal = matches!(kind, Kind::KeySize | Kind::WeakHash) && !is_server;
        Self {
            is_fatal,
            ..Self::new(kind, index, status)
        }
    }
}

struct Policy {
    kind: u32,
    name: Option<Vec<u8>>,
}

struct Question {
    anchors_only: bool,
    time: i64,
    policies: Vec<Policy>,
    /// The first one is the one to check.
    certificates: Vec<Owned>,
    anchors: Vec<Owned>,
}

/// The bytes of a question, whose parts begin with their length.
struct Parts<'a>(&'a [u8]);

impl<'a> Parts<'a> {
    fn take(&mut self, length: usize) -> Option<&'a [u8]> {
        let (part, rest) = self.0.split_at_checked(length)?;
        self.0 = rest;
        Some(part)
    }

    fn number(&mut self) -> Option<u32> {
        Some(u32::from_le_bytes(self.take(4)?.try_into().ok()?))
    }
}

pub struct HostCertificates {
    crypto: Crypto,
    roots: OnceLock<Option<Owned>>,
}

impl HostCertificates {
    pub fn open() -> Result<Self, BridgeError> {
        let library = HostLibrary::open(LIBRARY, LIBRARY_FILES[0])
            .or_else(|_| HostLibrary::open(LIBRARY, LIBRARY_FILES[1]))?;
        Ok(Self {
            crypto: Crypto::open(&library)?,
            roots: OnceLock::new(),
        })
    }

    /// x0 and x1 are the bytes and their length, x2 and x3 the room for the answer. Return the
    /// length of the answer, which is only there if it fits, and in x1 if there is one.
    pub fn call(&self, guest: &Guest, number: u64) -> Result<(u64, u64), BridgeError> {
        let (address, length) = (guest.x(0), guest.x(1));
        if length > MOST_BYTES {
            return Ok((0, 0));
        }
        let mut bytes = vec![0; length as usize];
        let bad_pointer = |address| BridgeError::BadPointer {
            function: "Security",
            address,
        };
        if length != 0 && !guest.read(address, &mut bytes) {
            return Err(bad_pointer(address));
        }
        let answer = match number {
            0 => self
                .certificate(&bytes)
                .map(|certificate| self.summary(&certificate).unwrap_or_default()),
            1 => self
                .question(&bytes)
                .and_then(|question| self.evaluate(&question)),
            _ => {
                return Err(BridgeError::UnknownFunction {
                    library: LIBRARY,
                    number,
                });
            }
        };
        // SAFETY: only empties this thread's list of errors.
        unsafe { (self.crypto.ERR_clear_error)() };
        let Some(answer) = answer else {
            return Ok((0, 0));
        };
        let fits = answer.len() as u64 <= guest.x(3);
        if fits && !answer.is_empty() && !guest.write(guest.x(2), &answer) {
            return Err(bad_pointer(guest.x(2)));
        }
        Ok((answer.len() as u64, 1))
    }

    fn certificate(&self, bytes: &[u8]) -> Option<Owned> {
        let mut at = bytes.as_ptr();
        // SAFETY: OpenSSL reads at most the given length and copies it. Bytes after the
        // certificate are fine, as in Apple's SecCertificateParse.
        let certificate =
            unsafe { (self.crypto.d2i_X509)(ptr::null_mut(), &mut at, bytes.len() as c_long) };
        (!certificate.is_null()).then_some(Owned(certificate, self.crypto.X509_free))
    }

    /// The name that people know the owner by.
    fn summary(&self, certificate: &Owned) -> Option<Vec<u8>> {
        let crypto = &self.crypto;
        // SAFETY: the name and its parts belong to the certificate. The text is copied and freed.
        unsafe {
            let name = (crypto.X509_get_subject_name)(certificate.0);
            let place = NAME_PARTS
                .into_iter()
                .map(|part| (crypto.X509_NAME_get_index_by_NID)(name, part, -1))
                .find(|place| *place >= 0)?;
            let data = (crypto.X509_NAME_ENTRY_get_data)((crypto.X509_NAME_get_entry)(name, place));
            let mut text = ptr::null_mut();
            let length = (crypto.ASN1_STRING_to_UTF8)(&mut text, data);
            if length < 0 {
                return None;
            }
            let copy = std::slice::from_raw_parts(text, length as usize).to_vec();
            (crypto.CRYPTO_free)(text.cast(), c"".as_ptr(), 0);
            Some(copy)
        }
    }

    /// `struct question` in `Trust.m` and what follows it.
    fn question(&self, bytes: &[u8]) -> Option<Question> {
        let mut parts = Parts(bytes);
        let time = i64::from_le_bytes(parts.take(8)?.try_into().ok()?);
        let flags = parts.number()?;
        let counts = [parts.number()?, parts.number()?, parts.number()?];
        let mut policies = Vec::new();
        for _ in 0..counts[0] {
            let kind = parts.number()?;
            let name = match parts.number()? {
                NO_NAME => None,
                length => Some(parts.take(length as usize)?.to_vec()),
            };
            policies.push(Policy { kind, name });
        }
        let mut certificates = |count| {
            let mut list = Vec::new();
            for _ in 0..count {
                let length = parts.number()? as usize;
                list.push(self.certificate(parts.take(length)?)?);
            }
            Some(list)
        };
        let question = Question {
            anchors_only: flags & ANCHORS_ONLY != 0,
            time,
            certificates: certificates(counts[1])?,
            anchors: certificates(counts[2])?,
            policies,
        };
        (!question.policies.is_empty() && !question.certificates.is_empty()).then_some(question)
    }

    /// Result, status, place of the problem, number of certificates in the chain, and these.
    fn evaluate(&self, question: &Question) -> Option<Vec<u8>> {
        let own;
        let store = if question.anchors.is_empty() && !question.anchors_only {
            self.roots.get_or_init(|| self.store(&[], true)).as_ref()?
        } else {
            own = self.store(&question.anchors, !question.anchors_only)?;
            &own
        };
        let mut problems = Vec::new();
        let mut chain = Vec::new();
        for policy in &question.policies {
            let of_policy = self.verify(store, question, policy, &mut problems)?;
            if chain.is_empty() {
                chain = of_policy;
            }
        }
        let first = problems.iter().min();
        let result = match first {
            None => RESULT_UNSPECIFIED,
            Some(_) if problems.iter().any(|problem| problem.is_fatal) => RESULT_FATAL,
            Some(_) => RESULT_RECOVERABLE,
        };
        let mut answer = Vec::new();
        answer.extend(result.to_le_bytes());
        answer.extend(first.map_or(0, |problem| problem.status).to_le_bytes());
        answer.extend(first.map_or(0, |problem| problem.index).to_le_bytes());
        answer.extend((chain.len() as u32).to_le_bytes());
        for certificate in chain {
            answer.extend((certificate.len() as u32).to_le_bytes());
            answer.extend(certificate);
        }
        Some(answer)
    }

    fn store(&self, anchors: &[Owned], with_roots: bool) -> Option<Owned> {
        let crypto = &self.crypto;
        // SAFETY: the store takes its own references to the anchors.
        unsafe {
            let store = (crypto.X509_STORE_new)();
            let store = (!store.is_null()).then_some(Owned(store, crypto.X509_STORE_free))?;
            if with_roots && (crypto.X509_STORE_set_default_paths)(store.0) != 1 {
                return None;
            }
            for anchor in anchors {
                if (crypto.X509_STORE_add_cert)(store.0, anchor.0) != 1 {
                    return None;
                }
            }
            Some(store)
        }
    }

    /// Check one policy, add what is wrong to `problems` and return the chain.
    fn verify(
        &self,
        store: &Owned,
        question: &Question,
        policy: &Policy,
        problems: &mut Vec<Problem>,
    ) -> Option<Vec<Vec<u8>>> {
        let crypto = &self.crypto;
        let is_server = policy.kind == POLICY_SERVER;
        let leaf = &question.certificates[0];
        let mut found = Found {
            error: crypto.X509_STORE_CTX_get_error,
            depth: crypto.X509_STORE_CTX_get_error_depth,
            errors: Vec::new(),
        };
        // SAFETY: the context and the list are freed at the end, before what they lead to:
        // the store, the certificates and `found`, which the callback gets through ex_data. The
        // place of ex_data is not used otherwise, because no TLS connection has this context.
        let (is_good, chain) = unsafe {
            GET_EX_DATA.get_or_init(|| crypto.X509_STORE_CTX_get_ex_data);
            let others = (crypto.OPENSSL_sk_new_null)();
            let others = (!others.is_null()).then_some(Owned(others, crypto.OPENSSL_sk_free))?;
            for certificate in &question.certificates[1..] {
                if (crypto.OPENSSL_sk_push)(others.0, certificate.0) <= 0 {
                    return None;
                }
            }
            let context = (crypto.X509_STORE_CTX_new)();
            let context =
                (!context.is_null()).then_some(Owned(context, crypto.X509_STORE_CTX_free))?;
            if (crypto.X509_STORE_CTX_init)(context.0, store.0, leaf.0, others.0) != 1
                || (crypto.X509_STORE_CTX_set_ex_data)(context.0, 0, (&raw mut found).cast()) != 1
            {
                return None;
            }
            (crypto.X509_STORE_CTX_set_verify_cb)(context.0, remember);

            let options = (crypto.X509_STORE_CTX_get0_param)(context.0);
            (crypto.X509_VERIFY_PARAM_set_time)(options, question.time);
            // Any certificate can be an anchor, not only a root.
            if !question.anchors.is_empty() {
                (crypto.X509_VERIFY_PARAM_set_flags)(options, FLAG_PARTIAL_CHAIN);
            }
            // Level 1 refuses RSA keys below 1024 bits and SHA-1, and level 2 RSA below 2048.
            let level = if is_server { 2 } else { 1 };
            (crypto.X509_VERIFY_PARAM_set_auth_level)(options, level);
            let purpose = match policy.kind {
                POLICY_SERVER => Some(PURPOSE_SERVER),
                POLICY_CLIENT => Some(PURPOSE_CLIENT),
                _ => None,
            };
            if purpose.is_some_and(|it| (crypto.X509_VERIFY_PARAM_set_purpose)(options, it) != 1) {
                return None;
            }
            if let Some(name) = &policy.name
                && !self.expect_name(options, name)
            {
                problems.push(Problem::from_error(ERROR_HOST_NAME, 0, is_server));
            }

            let is_good = (crypto.X509_verify_cert)(context.0) == 1;
            let list = (crypto.X509_STORE_CTX_get0_chain)(context.0);
            let count = if list.is_null() {
                0
            } else {
                (crypto.OPENSSL_sk_num)(list)
            };
            let mut chain = Vec::new();
            for index in 0..count {
                chain.push(self.bytes((crypto.OPENSSL_sk_value)(list, index))?);
            }
            if chain.is_empty() {
                chain.push(self.bytes(leaf.0)?);
            }
            (is_good, chain)
        };
        let errors = found.errors.iter();
        problems.extend(errors.map(|&(error, index)| Problem::from_error(error, index, is_server)));
        if !is_good && found.errors.is_empty() {
            problems.push(Problem::new(Kind::Trust, 0, -67843));
        }
        if is_server && self.is_valid_too_long(leaf) {
            problems.push(Problem::new(Kind::Compliance, 0, -67901)); // OtherTrustValidityPeriod
        }
        if policy.kind == POLICY_NEEDS_REVOCATION {
            problems.push(Problem::new(Kind::Pinning, 0, -67635)); // RevocationResponseRequired
        }
        Some(chain)
    }

    /// Let the certificate be for this computer alone. False if there is no such name.
    ///
    /// # Safety
    /// `options` belongs to a context that is still there.
    unsafe fn expect_name(&self, options: *mut c_void, name: &[u8]) -> bool {
        let crypto = &self.crypto;
        let name = name.strip_suffix(b".").unwrap_or(name);
        // To OpenSSL, no name means any computer, and a dot at the start all below a name.
        if name.is_empty() || name[0] == b'.' {
            return false;
        }
        let Ok(text) = CString::new(name) else {
            return false;
        };
        let is_address = text
            .to_str()
            .is_ok_and(|text| text.parse::<IpAddr>().is_ok());
        // SAFETY: OpenSSL copies the name, which ends with a NUL.
        unsafe {
            (crypto.X509_VERIFY_PARAM_set_hostflags)(options, NAME_FLAGS);
            if is_address {
                (crypto.X509_VERIFY_PARAM_set1_ip_asc)(options, text.as_ptr()) == 1
            } else {
                (crypto.X509_VERIFY_PARAM_set1_host)(options, text.as_ptr(), name.len()) == 1
            }
        }
    }

    /// Apple allows less for roots that it ships. Which ones are the user's own is not
    /// known here, so all get the limit of those.
    fn is_valid_too_long(&self, certificate: &Owned) -> bool {
        let crypto = &self.crypto;
        let (mut days, mut seconds) = (0, 0);
        // SAFETY: the times belong to the certificate.
        unsafe {
            let start = (crypto.X509_get0_notBefore)(certificate.0);
            let end = (crypto.X509_get0_notAfter)(certificate.0);
            (crypto.ASN1_TIME_cmp_time_t)(start, LONG_VALIDITY_FROM) >= 0
                && ((crypto.ASN1_TIME_diff)(&mut days, &mut seconds, start, end) != 1
                    || (days, seconds) > (MOST_DAYS, SLIP))
        }
    }

    /// # Safety
    /// This is a certificate that is still there.
    unsafe fn bytes(&self, certificate: Certificate) -> Option<Vec<u8>> {
        // SAFETY: the first call only counts, and the second fills that much.
        unsafe {
            let length = (self.crypto.i2d_X509)(certificate, ptr::null_mut());
            let mut bytes = vec![0; usize::try_from(length).ok()?];
            let mut at = bytes.as_mut_ptr();
            ((self.crypto.i2d_X509)(certificate, &mut at) == length).then_some(bytes)
        }
    }
}

/// What the callback needs, and what it found.
struct Found {
    error: unsafe extern "C" fn(Context) -> c_int,
    depth: unsafe extern "C" fn(Context) -> c_int,
    errors: Vec<(c_int, u32)>,
}

/// The callback has nothing but the context, and needs this to get to its `Found`.
static GET_EX_DATA: OnceLock<unsafe extern "C" fn(Context, c_int) -> *mut c_void> = OnceLock::new();

/// Note an error and go on, so that all of them are found and the whole chain is there. The
/// certificate is only trusted if there was none.
unsafe extern "C" fn remember(is_good: c_int, context: Context) -> c_int {
    if is_good == 1 {
        return 1;
    }
    let Some(get) = GET_EX_DATA.get() else {
        return 0;
    };
    // SAFETY: `verify` put its `Found` there, which outlives the context.
    unsafe {
        let Some(found) = get(context, 0).cast::<Found>().as_mut() else {
            return 0;
        };
        let index = (found.depth)(context).max(0) as u32;
        found.errors.push(((found.error)(context), index));
    }
    1
}
