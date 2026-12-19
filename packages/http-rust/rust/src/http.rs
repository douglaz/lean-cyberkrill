// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

//! One bounded HTTP/1.1 request over ureq, with TLS by rustls and the ring provider.
//!
//! - No redirect is followed, no proxy variable is read, no header is added beyond `Accept`.
//! - HTTPS trusts exactly one PEM bundle: `SSL_CERT_FILE` when set and not empty, else the test
//!   override, else the first of three system paths that exists. No root is compiled in.
//! - The connect limit covers name resolution, TCP and the TLS handshake together; the total
//!   limit covers everything up to the last body byte.
//! - The body is read in chunks and abandoned as soon as it passes the limit.
//! - Failures are reported as numeric codes only. Nothing about the request, its URL or its
//!   credentials is ever formatted into an error.

use std::io::{ErrorKind, Read};
use std::net::{IpAddr, SocketAddr, ToSocketAddrs};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc};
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
use ureq::unversioned::transport::{ConnectionDetails, Connector, NextTimeout, RustlsConnector, TcpConnector, Transport};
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
const CA_PATHS: [&str; 3] = ["/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt", "/etc/ssl/cert.pem"];

/// curl's connect limit when the caller gives zero.
const DEFAULT_CONNECT: Duration = Duration::from_secs(300);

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
    let roots = if https { Some(trusted_roots(input.ca_fallback)?) } else { None };

    // The connect limit starts now and covers resolution; the total limit bounds both.
    let deadline = |limit: Duration| start + limit;
    let connect_deadline = total_limit.map_or(deadline(connect_limit), |t| deadline(connect_limit.min(t)));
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
    let connector = TcpConnector::default()
        .chain(Mark { progress: progress.clone(), ready: false })
        .chain(RustlsConnector::default())
        .chain(Mark { progress: progress.clone(), ready: true });
    let agent = Agent::with_parts(config, connector, Resolved(addrs));

    let result = if input.post {
        agent.run(request.map(|()| input.body))
    } else {
        agent.run(request)
    };
    let response = result.map_err(|error| before_head(error, &progress))?;
    let status = u32::from(response.status().as_u16());
    let head = serialize_head(&response);
    let (code, body) = read_body(response.into_body(), input.limit);
    Ok(Outcome { code, status, head, body })
}

/// rustls with ring. rustls deprecates this provider because ring offers no post-quantum key
/// exchange; it is kept because it needs no C toolchain beyond ring's own sources, unlike aws-lc-rs.
#[allow(deprecated)]
fn ring_provider() -> rustls::crypto::CryptoProvider {
    rustls::crypto::ring::default_provider()
}

/// The request with the caller's headers, in order and duplicates kept, and basic credentials.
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
        if user.contains(&b':') {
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

/// The roots of the one bundle in use. An unset or empty `SSL_CERT_FILE` falls through to the
/// override, then to the probes; a set one is used alone, readable or not.
fn trusted_roots(fallback: Option<&[u8]>) -> Result<Vec<Certificate<'static>>, u32> {
    use std::os::unix::ffi::OsStrExt;
    let chosen: Option<std::path::PathBuf> = match env::var_os("SSL_CERT_FILE") {
        Some(path) if !path.is_empty() => Some(path.into()),
        _ => match fallback {
            Some(path) => Some(std::ffi::OsStr::from_bytes(path).into()),
            None => CA_PATHS.iter().map(std::path::PathBuf::from).find(|p| fs::metadata(p).is_ok()),
        },
    };
    let path = chosen.filter(|p| !p.as_os_str().is_empty()).ok_or(code::CA_BUNDLE)?;
    let pem = fs::read(path).map_err(|_| code::CA_BUNDLE)?;
    let roots = CertificateDer::pem_slice_iter(&pem)
        .map(|der| der.map(|der| Certificate::from_der(&der).to_owned()))
        .collect::<Result<Vec<_>, _>>()
        .map_err(|_| code::CA_BUNDLE)?;
    if roots.is_empty() { Err(code::CA_BUNDLE) } else { Ok(roots) }
}

/// Resolves the host before the connect deadline, on a thread so the deadline holds even when
/// the system resolver blocks. An address literal needs no lookup.
fn resolve(host: String, port: u16, deadline: Instant) -> Result<Vec<SocketAddr>, u32> {
    if let Ok(ip) = host.parse::<IpAddr>() {
        return Ok(vec![SocketAddr::new(ip, port)]);
    }
    let (sender, receiver) = mpsc::channel();
    thread::Builder::new()
        .spawn(move || {
            let found = (host.as_str(), port).to_socket_addrs().map(|addrs| addrs.collect::<Vec<_>>());
            let _ = sender.send(found);
        })
        .map_err(|_| code::RESOLVE)?;
    match receiver.recv_timeout(deadline.saturating_duration_since(Instant::now())) {
        Ok(Ok(addrs)) if !addrs.is_empty() => Ok(addrs),
        Err(mpsc::RecvTimeoutError::Timeout) => Err(code::TIMEOUT),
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
/// `TOO_LARGE`; a deadline gives `TIMEOUT`; another failure keeps the bytes read so far.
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
