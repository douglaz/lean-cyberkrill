# http-rust

A bounded HTTP(S) client for Lean over Rust's [ureq](https://github.com/algesten/ureq), with TLS by
[rustls](https://github.com/rustls/rustls) and its [ring](https://github.com/briansmith/ring)
provider: GET and POST, headers, basic authentication, a response size limit, connect and total time
limits, and structured errors. HTTP/1.1 only. The only Lean dependency is the toolchain; the native
library comes from the build environment.

## Native code and environment

- [`rust/http`](../../rust/http) (at the repository root): the Rust crate `lck-http-core`, built
  from the workspace's committed `rust/Cargo.lock` (ureq 3.6.0, rustls 0.23.49, ring 0.17.14 and
  the crates they use; no OpenSSL, no compiled-in CA roots). Every network, TLS, CA-file, deadline
  and size decision is made here. The CA bundle read and the name lookup count against the connect
  limit and run on at most eight helper threads at once; a request waits for a free slot within
  its connect and total limits. The crate also holds the app's file writers. `private_file.rs`
  creates new owner-only files. `ordinary_file.rs` handles replacement and
  [direct writes](../../docs/cli-usage.md#output-files).
- `lean_ffi.c`: the shim between Lean objects and the Rust functions. It converts strings and byte
  arrays to pointer and length pairs and back, and holds no other logic.

An executable links one Rust static library at most: two would each carry Rust's standard library
and collide on its symbols (`rust_eh_personality` and the rest). The crate is therefore a library
crate in one Cargo workspace with the `secp256k1` package's crate (`rust/Cargo.toml`), and the
workspace packages it into two static libraries this package can link:

| Archive | Holds | Linked when |
|---|---|---|
| `liblck_http.a` | this crate | the Lake workspace does not hold `secp256k1` (this package built alone) |
| `liblck_native.a` | this crate and `secp256k1`'s | the Lake workspace holds `secp256k1` too, as the `cyberkrill` app's does |

`secp256k1`'s lakefile makes the same choice, so a build with both packages links
`liblck_native.a` once and no other Rust static library. `lakefile.lean` reads one environment
variable:

| Variable | Meaning |
|---|---|
| `LCK_NATIVE_LIB_DIR` | Directory holding the workspace's static libraries. Falls back to `HTTP_RUST_LIB_DIR` when unset; the build stops with an error if neither is set or the archive it needs is missing. |

`nix develop` sets it to the libraries the flake builds (`nix build .#lck-native`;
`.#lck-native-static` is the musl build the static release links). Outside Nix, `cargo build
--release` in `rust/` writes them to `rust/target/release`.

At run time the library reads `SSL_CERT_FILE`: HTTPS trusts the PEM bundle it names, and only that
one, even when it cannot be read. When it is unset or empty, the first existing path is used,
in this order: `/etc/ssl/certs/ca-certificates.crt`, `/etc/pki/tls/certs/ca-bundle.crt`,
`/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`, `/etc/ssl/cert.pem`.
With none of them an HTTPS request fails before connecting. Proxy variables are
ignored and redirects are not followed.

## Entry points

All in `HttpRust`:

| Name | What it does |
|---|---|
| `request : Request → IO (Except Error Response)` | The final status, the fields of the final response head (read by `parseFinalHeaders`) and the body; an incomplete body is an error |
| `requestDetailed` | The same request, with field values also available as bytes. A failure after the final head (receive failure, early close, short body, or an invalid trailer: a malformed field, 100 fields or a 16 KiB section) is reported in `bodyError` beside the status, fields and bytes received; the byte limit (`tooLarge`) and the deadlines (`timeout`) stay errors |
| `validResponseHeaders` | Whether a response head and trailers pass the detailed operation's grammar |
| `parseFinalHeaders` | The fields of the final response head in a header text |
| `version` | The linked ureq, rustls and ring versions |

`Request` sets the method, URL, headers, body, basic authentication, `maxResponseBytes` (default
1 MiB), `connectTimeoutMs` (default 5 s, covering name resolution, TCP and the TLS handshake) and
`totalTimeoutMs` (default 30 s, up to the last body byte). Basic authentication beside an
`Authorization` header, in any case, is refused as invalid input. An HTTP error status is an ordinary
`Response`. `Error` covers connection, time limit, TLS, size and other transport failures, each
with a fixed code and message that never contain request data. A 1xx interim response never
reaches the caller. Fields come in the order ureq keeps them: by first appearance of each name,
with a repeated name's values together, in the order received.

## What is proved and assumed

[`HttpRust/ProofPin.lean`](HttpRust/ProofPin.lean) pins the statements about `parseFinalHeaders`:
the same fields for CRLF and bare LF line endings, nothing from 1xx interim heads, nothing from
trailers. Everything else is an `@[extern]` call into the shim, listed in
`scripts/proof-bar-allowlist.txt`, and rests on ureq, rustls and ring. `lake test` exercises the
binding against a localhost endpoint only (`test/responder.py`, plain HTTP and TLS with a
throwaway certificate); it stands for no real service.

## Stability

`ProofPin` is the stability contract for `parseFinalHeaders`: a pinned statement does
not change without a version bump, and the request API above changes only with a version bump too.
Current version: `1.3.0`.
