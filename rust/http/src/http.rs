// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

//! One bounded HTTP/1.1 request over ureq, with TLS by rustls and the ring provider.
//!
//! - No redirect is followed, no proxy variable is read, no header is added beyond `Accept`.
//! - HTTPS trusts exactly one PEM bundle: `SSL_CERT_FILE` when set and not empty, else the test
//!   override, else the first of four system paths that exists. No root is compiled in.
//! - The connect limit covers name resolution, TCP and the TLS handshake together; the total
//!   limit covers everything up to the last body byte.
//! - The body is read in chunks and abandoned as soon as it passes the limit.
//! - The trailer lines of a chunked body, which ureq reads and drops, are captured from the
//!   plaintext stream and returned after the final head, so the Lean side can check them.
//! - The CA bundle read and the name lookup run on helper threads, at most `MAX_HELPERS` at once,
//!   so the connect deadline holds even when the file or the resolver blocks.
//! - Failures are reported as numeric codes only. Nothing about the request, its URL or its
//!   credentials is ever formatted into an error.

use std::io::{ErrorKind, Read};
use std::net::{IpAddr, SocketAddr, ToSocketAddrs};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Condvar, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};
use std::{env, fs, thread};

use base64::engine::general_purpose::STANDARD as BASE64;
use base64::Engine;
use rustls_pki_types::pem::PemObject;
use rustls_pki_types::CertificateDer;
use ureq::config::{AutoHeaderValue, Config};
use ureq::http::{self, header, HeaderName, HeaderValue, Method, Uri, Version};
use ureq::tls::{Certificate, RootCerts, TlsConfig, TlsProvider};
use ureq::unversioned::resolver::{ResolvedSocketAddrs, Resolver};
use ureq::unversioned::transport::{Buffers, ConnectionDetails, Connector, NextTimeout, RustlsConnector, TcpConnector, Transport};
use ureq::{Agent, Body, Error};

/// Result codes. `HttpRust.lean` gives each its error variant and fixed message.
pub mod code {
    pub const OK: u32 = 0;
    pub const INTERNAL: u32 = 2;
    pub const RESOLVE: u32 = 6;
    pub const CONNECT: u32 = 7;
    pub const BAD_HEAD: u32 = 8;
    pub const PARTIAL_BODY: u32 = 18;
    pub const HEAD_TOO_LARGE: u32 = 23;
    pub const TIMEOUT: u32 = 28;
    pub const TLS: u32 = 35;
    pub const INVALID_INPUT: u32 = 43;
    pub const NO_RESPONSE: u32 = 52;
    pub const SEND: u32 = 55;
    pub const RECEIVE: u32 = 56;
    pub const CA_BUNDLE: u32 = 77;
    pub const TOO_LARGE: u32 = 1000;
}

/// The system bundles probed, in order, when neither `SSL_CERT_FILE` nor the override is given.
const CA_PATHS: [&str; 4] = [
    "/etc/ssl/certs/ca-certificates.crt",
    "/etc/pki/tls/certs/ca-bundle.crt",
    "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem",
    "/etc/ssl/cert.pem",
];

/// curl's connect limit when the caller gives zero.
const DEFAULT_CONNECT: Duration = Duration::from_secs(300);

/// Helper threads for blocking calls (CA bundle read, name lookup) alive at once. A call stuck past
/// its deadline keeps its slot until it returns; a request waits for a slot until its deadline.
const MAX_HELPERS: usize = 8;

/// Maximum CA bundle size read from disk, bounding allocation on oversized or non-terminating files.
const CA_BUNDLE_MAX_BYTES: usize = 16 * 1024 * 1024;

/// Trailer bytes kept: past hyper's 16 KiB trailer limit, so the Lean side sees the overflow.
const TRAILER_CAP: usize = 16384 + 256;

/// Stands in for the trailer lines past `TRAILER_CAP`. It has no colon, so the Lean side refuses
/// it as a trailer field.
const TRAILER_OVERFLOW: &[u8] = b"trailer section over the size limit\r\n";

/// The longest response-head line the observer follows; ureq refuses a 64 KiB head.
const HEAD_LINE_CAP: usize = 65536;

/// The longest chunk-size line the observer follows; ureq refuses one over 20 bytes before CRLF.
const SIZE_LINE_CAP: usize = 1024;

pub struct Input<'a> {
    pub url: &'a [u8],
    pub headers: &'a [u8],
    pub body: &'a [u8],
    pub post: bool,
    pub auth: Option<(&'a [u8], &'a [u8])>,
    pub ca_fallback: Option<&'a [u8]>,
    pub limit: usize,
    pub connect_ms: u32,
    pub total_ms: u32,
}

/// The final response head as `HTTP/1.x <status>` and one `name: value` line per field, each
/// ending in CRLF, then a blank line; the body bytes read; the status; and a result code.
pub struct Outcome {
    pub code: u32,
    pub status: u32,
    pub head: Vec<u8>,
    pub body: Vec<u8>,
}

impl Outcome {
    pub fn failed(code: u32) -> Self {
        Outcome { code, status: 0, head: Vec::new(), body: Vec::new() }
    }
}

pub fn perform(input: &Input) -> Outcome {
    match run(input) {
        Ok(outcome) => outcome,
        Err(code) => Outcome::failed(code),
    }
}

/// How far the connection got, set by markers in the connector chain.
#[derive(Debug, Default)]
struct Progress {
    tcp: AtomicBool,
    ready: AtomicBool,
}

/// A connector that passes the transport through and records that the step before it finished.
#[derive(Debug)]
struct Mark {
    progress: Arc<Progress>,
    ready: bool,
}

impl<In: Transport> Connector<In> for Mark {
    type Out = In;

    fn connect(&self, _: &ConnectionDetails, chained: Option<In>) -> Result<Option<In>, Error> {
        if chained.is_some() {
            let flag = if self.ready { &self.progress.ready } else { &self.progress.tcp };
            flag.store(true, Ordering::SeqCst);
        }
        Ok(chained)
    }
}

/// Where the trailer observer is in the plaintext response stream.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
enum Stage {
    /// A response head, interim or final, up to its blank line.
    #[default]
    Head,
    /// A chunk-size line.
    Size,
    /// Chunk data, with the bytes still to skip.
    Data(usize),
    /// The CRLF after chunk data.
    DataEnd,
    /// Trailer lines after the last chunk, up to the blank line.
    Trailer,
    /// The trailer section ended, or was cut at `TRAILER_CAP`.
    Done,
    /// Not a chunked body, or framing ureq refuses; nothing more is read.
    Off,
}

/// Follows the response bytes as they arrive, without keeping the body: it skips interim heads,
/// reads the framing of the final head the way ureq-proto 0.7.2 does (chunked when a
/// `Transfer-Encoding` element is `chunked`, the response is not HTTP/1.0 and its status allows
/// a body), steps over chunk data by its sizes, and keeps the raw trailer lines.
#[derive(Debug, Default)]
struct TrailerObserver {
    stage: Stage,
    /// The current head or chunk-size line.
    line: Vec<u8>,
    /// The status of the head being read, once its status line is in.
    status: Option<u16>,
    http10: bool,
    chunked: bool,
    /// Trailer lines as received, line endings included.
    trailers: Vec<u8>,
    /// Where the trailer line being received starts in `trailers`.
    line_start: usize,
}

impl TrailerObserver {
    fn feed(&mut self, mut bytes: &[u8]) {
        while !bytes.is_empty() {
            match self.stage {
                Stage::Off | Stage::Done => return,
                Stage::Data(left) => {
                    let skip = left.min(bytes.len());
                    bytes = &bytes[skip..];
                    self.stage = if skip == left { Stage::DataEnd } else { Stage::Data(left - skip) };
                }
                Stage::Trailer => {
                    let (taken, ended) = take_line(bytes);
                    self.trailers.extend_from_slice(&bytes[..taken]);
                    bytes = &bytes[taken..];
                    if ended && self.trailers.ends_with(b"\r\n") {
                        self.trailer_line();
                    } else if self.trailers.len() > TRAILER_CAP {
                        self.overflow();
                    }
                }
                Stage::Head | Stage::Size | Stage::DataEnd => {
                    let (taken, ended) = take_line(bytes);
                    self.line.extend_from_slice(&bytes[..taken]);
                    bytes = &bytes[taken..];
                    let cap = if self.stage == Stage::Head { HEAD_LINE_CAP } else { SIZE_LINE_CAP };
                    if ended && (self.stage == Stage::Head || self.line.ends_with(b"\r\n")) {
                        let line = std::mem::take(&mut self.line);
                        self.stage = self.line_done(&line);
                    } else if self.line.len() > cap {
                        self.stage = Stage::Off;
                    }
                }
            }
        }
    }

    /// The stage after a complete head line or CRLF-terminated chunk framing line.
    fn line_done(&mut self, line: &[u8]) -> Stage {
        match self.stage {
            Stage::Head => self.head_line(line),
            // ureq-proto takes the hex digits before any `;` extension, trimmed, and wants CRLF.
            Stage::Size => {
                let Some(text) = line.strip_suffix(b"\r\n") else { return Stage::Off };
                let digits = text.split(|&b| b == b';').next().unwrap_or_default();
                match std::str::from_utf8(digits).ok().and_then(|d| usize::from_str_radix(d.trim(), 16).ok()) {
                    Some(0) => Stage::Trailer,
                    Some(len) => Stage::Data(len),
                    None => Stage::Off,
                }
            }
            Stage::DataEnd if line == b"\r\n" => Stage::Size,
            _ => Stage::Off,
        }
    }

    fn head_line(&mut self, line: &[u8]) -> Stage {
        let line = line.strip_suffix(b"\n").unwrap_or(line);
        let line = line.strip_suffix(b"\r").unwrap_or(line);
        let Some(status) = self.status else {
            if line.is_empty() {
                return Stage::Head;
            }
            let code = line.get(9..12).and_then(|d| std::str::from_utf8(d).ok()).and_then(|d| d.parse().ok());
            let Some(code) = code.filter(|_| line.starts_with(b"HTTP/1.")) else { return Stage::Off };
            self.status = Some(code);
            self.http10 = line.starts_with(b"HTTP/1.0");
            self.chunked = false;
            return Stage::Head;
        };
        if !line.is_empty() {
            if let Some(colon) = line.iter().position(|&b| b == b':') {
                if line[..colon].eq_ignore_ascii_case(b"transfer-encoding") {
                    let chunked = line[colon + 1..].split(|&b| b == b',').any(|e| trim_whitespace(e).eq_ignore_ascii_case(b"chunked"));
                    self.chunked |= chunked;
                }
            }
            return Stage::Head;
        }
        self.status = None;
        match status {
            101 => Stage::Off,
            100..=199 => Stage::Head,
            204 | 304 => Stage::Off,
            _ if self.chunked && !self.http10 => Stage::Size,
            _ => Stage::Off,
        }
    }

    /// Like ureq-proto, end the trailer section only at an empty CRLF line.
    fn trailer_line(&mut self) {
        let line = &self.trailers[self.line_start..];
        if line == b"\r\n" {
            self.trailers.truncate(self.line_start);
            self.stage = Stage::Done;
        } else if self.trailers.len() > TRAILER_CAP {
            self.overflow();
        } else {
            self.line_start = self.trailers.len();
        }
    }

    /// Past the cap: keep the whole lines before it and mark the rest.
    fn overflow(&mut self) {
        self.trailers.truncate(self.line_start);
        self.trailers.extend_from_slice(TRAILER_OVERFLOW);
        self.line_start = self.trailers.len();
        self.stage = Stage::Done;
    }

    /// The complete trailer lines, once the last chunk was seen; none otherwise.
    fn take_trailers(&mut self) -> Vec<u8> {
        if !matches!(self.stage, Stage::Trailer | Stage::Done) {
            return Vec::new();
        }
        self.trailers.truncate(self.line_start);
        std::mem::take(&mut self.trailers)
    }
}

/// How many bytes of `bytes` belong to the current line, and whether that ends it.
fn take_line(bytes: &[u8]) -> (usize, bool) {
    match bytes.iter().position(|&b| b == b'\n') {
        Some(i) => (i + 1, true),
        None => (bytes.len(), false),
    }
}

/// A connector that wraps the plaintext transport, after TLS when there is TLS, in an observer.
#[derive(Debug)]
struct Observe(Arc<Mutex<TrailerObserver>>);

impl<In: Transport> Connector<In> for Observe {
    type Out = Observed<In>;

    fn connect(&self, _: &ConnectionDetails, chained: Option<In>) -> Result<Option<Self::Out>, Error> {
        Ok(chained.map(|inner| Observed { inner, observer: self.0.clone() }))
    }
}

/// A transport that shows the observer every byte it receives.
#[derive(Debug)]
struct Observed<T> {
    inner: T,
    observer: Arc<Mutex<TrailerObserver>>,
}

impl<T: Transport> Transport for Observed<T> {
    fn buffers(&mut self) -> &mut dyn Buffers {
        self.inner.buffers()
    }

    fn transmit_output(&mut self, amount: usize, timeout: NextTimeout) -> Result<(), Error> {
        self.inner.transmit_output(amount, timeout)
    }

    /// The input buffer only grows here: the bytes past what was unconsumed before are new.
    fn await_input(&mut self, timeout: NextTimeout) -> Result<bool, Error> {
        let before = self.inner.buffers().input().len();
        let result = self.inner.await_input(timeout);
        let input = self.inner.buffers().input();
        if let Ok(mut observer) = self.observer.lock() {
            observer.feed(input.get(before..).unwrap_or_default());
        }
        result
    }

    fn is_open(&mut self) -> bool {
        self.inner.is_open()
    }

    fn is_tls(&self) -> bool {
        self.inner.is_tls()
    }
}

/// Live helper threads, counted by `Slot`.
static HELPERS: (Mutex<usize>, Condvar) = (Mutex::new(0), Condvar::new());

/// One of `MAX_HELPERS` places for a helper thread, given back when the thread ends.
struct Slot;

impl Slot {
    fn take(deadline: Instant) -> Result<Slot, u32> {
        let (count, available) = &HELPERS;
        let mut active = count.lock().unwrap();
        loop {
            let left = deadline.saturating_duration_since(Instant::now());
            if left.is_zero() {
                return Err(code::TIMEOUT);
            }
            if *active < MAX_HELPERS {
                *active += 1;
                return Ok(Slot);
            }
            (active, _) = available.wait_timeout(active, left).unwrap();
        }
    }
}

impl Drop for Slot {
    fn drop(&mut self) {
        let (count, available) = &HELPERS;
        *count.lock().unwrap() -= 1;
        available.notify_all();
    }
}

/// Uses the same deadline to acquire a slot and wait for the result. An expired deadline returns
/// `TIMEOUT`; a thread that cannot run returns `failed`. A late thread runs on, holding
/// its slot, and its result is dropped.
fn on_helper<T: Send + 'static>(deadline: Instant, failed: u32, work: impl FnOnce() -> T + Send + 'static) -> Result<T, u32> {
    let slot = Slot::take(deadline)?;
    let (sender, receiver) = mpsc::channel();
    thread::Builder::new()
        .spawn(move || {
            let _slot = slot;
            let _ = sender.send(work());
        })
        .map_err(|_| failed)?;
    match receiver.recv_timeout(deadline.saturating_duration_since(Instant::now())) {
        Ok(value) => Ok(value),
        Err(mpsc::RecvTimeoutError::Timeout) => Err(code::TIMEOUT),
        Err(mpsc::RecvTimeoutError::Disconnected) => Err(failed),
    }
}

/// Hands ureq the addresses resolved before the agent was built.
#[derive(Debug)]
struct Resolved(Vec<SocketAddr>);

impl Resolver for Resolved {
    fn resolve(&self, _: &Uri, _: &Config, _: NextTimeout) -> Result<ResolvedSocketAddrs, Error> {
        let mut addrs = self.empty();
        for addr in self.0.iter().take(16) {
            addrs.push(*addr);
        }
        Ok(addrs)
    }
}

fn run(input: &Input) -> Result<Outcome, u32> {
    let start = Instant::now();
    let connect_limit = match input.connect_ms {
        0 => DEFAULT_CONNECT,
        ms => Duration::from_millis(ms.into()),
    };
    let total_limit = (input.total_ms != 0).then(|| Duration::from_millis(input.total_ms.into()));

    let uri: Uri = std::str::from_utf8(input.url).ok().and_then(|u| u.parse().ok()).ok_or(code::INVALID_INPUT)?;
    let https = match uri.scheme_str() {
        Some("https") => true,
        Some("http") => false,
        _ => return Err(code::INVALID_INPUT),
    };
    let authority = uri.authority().ok_or(code::INVALID_INPUT)?;
    if authority.as_str().contains('@') {
        return Err(code::INVALID_INPUT);
    }
    let host = authority.host().trim_start_matches('[').trim_end_matches(']').to_owned();
    let port = authority.port_u16().unwrap_or(if https { 443 } else { 80 });
    let request = build_request(input, uri)?;

    // The connect limit starts now and covers the CA bundle read and resolution; the total limit
    // bounds both.
    let deadline = |limit: Duration| start + limit;
    let connect_deadline = total_limit.map_or(deadline(connect_limit), |t| deadline(connect_limit.min(t)));
    let roots = if https {
        let fallback = input.ca_fallback.map(<[u8]>::to_vec);
        Some(on_helper(connect_deadline, code::CA_BUNDLE, move || trusted_roots(fallback.as_deref(), connect_deadline))??)
    } else {
        None
    };
    let addrs = resolve(host, port, connect_deadline)?;
    let now = Instant::now();
    let remaining = |limit: Duration| {
        let left = deadline(limit).saturating_duration_since(now);
        if left.is_zero() { Err(code::TIMEOUT) } else { Ok(left) }
    };
    let connect_left = remaining(connect_limit)?;
    let total_left = total_limit.map(remaining).transpose()?;

    let mut tls = TlsConfig::builder()
        .provider(TlsProvider::Rustls)
        .unversioned_rustls_crypto_provider(Arc::new(ring_provider()));
    if let Some(roots) = roots {
        tls = tls.root_certs(RootCerts::Specific(Arc::new(roots)));
    }
    let config = Agent::config_builder()
        .http_status_as_error(false)
        .max_redirects(0)
        .proxy(None)
        .user_agent(AutoHeaderValue::None)
        .accept_encoding(AutoHeaderValue::None)
        .max_idle_connections(0)
        .timeout_connect(Some(connect_left))
        .timeout_global(total_left)
        .tls_config(tls.build())
        .build();
    let progress = Arc::new(Progress::default());
    let observer = Arc::new(Mutex::new(TrailerObserver::default()));
    let connector = TcpConnector::default()
        .chain(Mark { progress: progress.clone(), ready: false })
        .chain(RustlsConnector::default())
        .chain(Mark { progress: progress.clone(), ready: true })
        .chain(Observe(observer.clone()));
    let agent = Agent::with_parts(config, connector, Resolved(addrs));

    let result = if input.post {
        agent.run(request.map(|()| input.body))
    } else {
        agent.run(request)
    };
    let response = result.map_err(|error| before_head(error, &progress))?;
    let status = u32::from(response.status().as_u16());
    let mut head = serialize_head(&response);
    let chunked = decoded_chunked(&response);
    let (code, body) = read_body(response.into_body(), input.limit);
    match code {
        // Keep the final status for callers that classify it independently of the body.
        code::TIMEOUT | code::TOO_LARGE => return Ok(Outcome { code, status, head, body: Vec::new() }),
        // Trailer lines follow the head's blank line, where `parseDetailedHeaders` reads them.
        code::OK if chunked => head.extend(observer.lock().map(|mut o| o.take_trailers()).unwrap_or_default()),
        _ => {}
    }
    Ok(Outcome { code, status, head, body })
}

/// rustls with ring. rustls deprecates this provider because ring offers no post-quantum key
/// exchange; it is kept because it needs no C toolchain beyond ring's own sources, unlike aws-lc-rs.
#[allow(deprecated)]
fn ring_provider() -> rustls::crypto::CryptoProvider {
    rustls::crypto::ring::default_provider()
}

/// The request with the caller's headers, in order and duplicates kept, and basic credentials.
/// Basic credentials beside a caller `Authorization` header are refused, never sent twice.
fn build_request(input: &Input, uri: Uri) -> Result<http::Request<()>, u32> {
    let method = if input.post { Method::POST } else { Method::GET };
    let mut request = http::Request::builder().method(method).uri(uri).body(()).map_err(|_| code::INVALID_INPUT)?;
    let mut fields = input.headers.split(|&b| b == 0);
    let headers = request.headers_mut();
    while let Some(name) = fields.next() {
        if name.is_empty() {
            break;
        }
        let value = fields.next().ok_or(code::INVALID_INPUT)?;
        let value = trim_whitespace(value);
        let name = HeaderName::from_bytes(name).map_err(|_| code::INVALID_INPUT)?;
        let value = HeaderValue::from_bytes(value).map_err(|_| code::INVALID_INPUT)?;
        headers.append(name, value);
    }
    if let Some((user, password)) = input.auth {
        if user.contains(&b':') || headers.contains_key(header::AUTHORIZATION) {
            return Err(code::INVALID_INPUT);
        }
        let mut credentials = user.to_vec();
        credentials.push(b':');
        credentials.extend_from_slice(password);
        let mut value = HeaderValue::from_str(&format!("Basic {}", BASE64.encode(&credentials))).map_err(|_| code::INVALID_INPUT)?;
        value.set_sensitive(true);
        headers.append(header::AUTHORIZATION, value);
    }
    Ok(request)
}

/// Without the spaces and tabs at both ends.
fn trim_whitespace(mut value: &[u8]) -> &[u8] {
    while let [b' ' | b'\t', rest @ ..] = value {
        value = rest;
    }
    while let [rest @ .., b' ' | b'\t'] = value {
        value = rest;
    }
    value
}

/// The CA bundles opened by this process, which an output file must not replace.
static CA_BUNDLES_READ: Mutex<Vec<PathBuf>> = Mutex::new(Vec::new());

pub fn ca_bundles_read() -> MutexGuard<'static, Vec<PathBuf>> {
    CA_BUNDLES_READ.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The roots of the one bundle in use. An unset or empty `SSL_CERT_FILE` falls through to the
/// override, then to the probes; a set one is used alone, readable or not. Reads are capped at
/// `CA_BUNDLE_MAX_BYTES` and stop if `deadline` passes.
fn trusted_roots(fallback: Option<&[u8]>, deadline: Instant) -> Result<Vec<Certificate<'static>>, u32> {
    use std::os::unix::ffi::OsStrExt;
    let chosen: Option<PathBuf> = match env::var_os("SSL_CERT_FILE") {
        Some(path) if !path.is_empty() => Some(path.into()),
        _ => match fallback {
            Some(path) => Some(std::ffi::OsStr::from_bytes(path).into()),
            None => CA_PATHS.iter().map(PathBuf::from).find(|p| fs::metadata(p).is_ok()),
        },
    };
    let path = chosen.filter(|p| !p.as_os_str().is_empty()).ok_or(code::CA_BUNDLE)?;
    let mut file = fs::File::open(&path).map_err(|_| code::CA_BUNDLE)?;
    ca_bundles_read().push(path);
    let mut pem = Vec::new();
    let mut buf = [0u8; 8192];
    loop {
        if Instant::now() >= deadline {
            return Err(code::TIMEOUT);
        }
        let want = (CA_BUNDLE_MAX_BYTES + 1 - pem.len()).min(buf.len());
        match file.read(&mut buf[..want]) {
            Ok(0) => break,
            Ok(n) => {
                if pem.len() + n > CA_BUNDLE_MAX_BYTES {
                    return Err(code::CA_BUNDLE);
                }
                pem.extend_from_slice(&buf[..n]);
            }
            Err(e) if e.kind() == ErrorKind::Interrupted => continue,
            Err(_) => return Err(code::CA_BUNDLE),
        }
    }
    let roots = CertificateDer::pem_slice_iter(&pem)
        .map(|der| der.map(|der| Certificate::from_der(&der).to_owned()))
        .collect::<Result<Vec<_>, _>>()
        .map_err(|_| code::CA_BUNDLE)?;
    if roots.is_empty() { Err(code::CA_BUNDLE) } else { Ok(roots) }
}

/// Resolves the host before the connect deadline, on a helper thread so the deadline holds even
/// when the system resolver blocks. An address literal needs no lookup.
fn resolve(host: String, port: u16, deadline: Instant) -> Result<Vec<SocketAddr>, u32> {
    if let Ok(ip) = host.parse::<IpAddr>() {
        return Ok(vec![SocketAddr::new(ip, port)]);
    }
    let found = on_helper(deadline, code::RESOLVE, move || (host.as_str(), port).to_socket_addrs().map(|addrs| addrs.collect::<Vec<_>>()))?;
    match found {
        Ok(addrs) if !addrs.is_empty() => Ok(addrs),
        _ => Err(code::RESOLVE),
    }
}

fn timed_out(error: &Error) -> bool {
    match error {
        Error::Timeout(_) => true,
        Error::Io(e) => matches!(e.kind(), ErrorKind::TimedOut | ErrorKind::WouldBlock),
        _ => false,
    }
}

/// The code of a failure before the final response head arrived, by how far the connection got.
fn before_head(error: Error, progress: &Progress) -> u32 {
    if timed_out(&error) {
        return code::TIMEOUT;
    }
    if !progress.tcp.load(Ordering::SeqCst) {
        return code::CONNECT;
    }
    if !progress.ready.load(Ordering::SeqCst) {
        return code::TLS;
    }
    match error {
        Error::LargeResponseHeader(..) => code::HEAD_TOO_LARGE,
        Error::Io(e) if e.kind() == ErrorKind::UnexpectedEof => code::NO_RESPONSE,
        Error::Io(e) if e.kind() == ErrorKind::BrokenPipe => code::SEND,
        Error::Io(_) => code::RECEIVE,
        _ => code::BAD_HEAD,
    }
}

/// Whether ureq decoded the body as chunked: the observer's own reading of the head must agree.
fn decoded_chunked(response: &http::Response<Body>) -> bool {
    response.version() != Version::HTTP_10
        && response
            .headers()
            .get_all(header::TRANSFER_ENCODING)
            .iter()
            .flat_map(|value| value.as_bytes().split(|&b| b == b','))
            .any(|element| trim_whitespace(element).eq_ignore_ascii_case(b"chunked"))
}

/// `HTTP/1.x <status>` and every field of the final head, in the order ureq keeps them: by first
/// appearance of each name, repeated names together, values in the order received.
fn serialize_head(response: &http::Response<Body>) -> Vec<u8> {
    let version = if response.version() == Version::HTTP_10 { "HTTP/1.0" } else { "HTTP/1.1" };
    let mut head = format!("{version} {:03}\r\n", response.status().as_u16()).into_bytes();
    for (name, value) in response.headers() {
        head.extend_from_slice(name.as_str().as_bytes());
        head.extend_from_slice(b": ");
        head.extend_from_slice(value.as_bytes());
        head.extend_from_slice(b"\r\n");
    }
    head.extend_from_slice(b"\r\n");
    head
}

/// Reads the body up to the inclusive limit. More bytes than that stop the read at once with
/// `TOO_LARGE`; a deadline gives `TIMEOUT`; another failure keeps the bytes read so far. The
/// caller drops the bytes on `TOO_LARGE` and `TIMEOUT`.
fn read_body(body: Body, limit: usize) -> (u32, Vec<u8>) {
    let mut reader = body.into_reader();
    let mut bytes = Vec::new();
    let mut chunk = [0u8; 16384];
    loop {
        match reader.read(&mut chunk) {
            Ok(0) => return (code::OK, bytes),
            Ok(n) if n > limit - bytes.len() => return (code::TOO_LARGE, Vec::new()),
            Ok(n) => bytes.extend_from_slice(&chunk[..n]),
            Err(e) if e.kind() == ErrorKind::Interrupted => {}
            Err(e) => {
                let error = Error::from(e);
                let code = if timed_out(&error) {
                    code::TIMEOUT
                } else if matches!(&error, Error::Io(e) if e.kind() == ErrorKind::UnexpectedEof) {
                    code::PARTIAL_BODY
                } else {
                    code::RECEIVE
                };
                return (code, bytes);
            }
        }
    }
}
