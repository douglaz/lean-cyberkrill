# http-curl

A bounded HTTP(S) client for Lean over libcurl: GET and POST, headers, basic authentication, a
response size limit, connect and total time limits, and structured errors. The only Lean
dependency is the toolchain; the C library comes from the build environment.

## C libraries and environment

- libcurl, built with OpenSSL. This repository's flake provides nixpkgs' libcurl and OpenSSL.
- `link_shim.c`, the wrapper over libcurl, built by the lakefile against the Lean headers.

`lakefile.lean` reads these environment variables:

| Variable | Meaning |
|---|---|
| `CURL_LIB_DIR` | Required. Directory holding `libcurl.so` (or `libcurl.a` with `STATIC_LINK=1`). The build stops with an error when it is unset or the file is missing. |
| `STATIC_LINK` | Optional. `1` links the static archive, as `nix build .#cyberkrill-static` does. |
| `CURL_STATIC_DEPS` | Required with `STATIC_LINK=1`: the paths of the archives a static libcurl needs after it, space-separated, in link order. |

`nix develop` sets `CURL_LIB_DIR`. At run time the wrapper reads `SSL_CERT_FILE`: HTTPS trusts
the bundle it names, or, when it is unset or empty, the first of `/etc/ssl/certs/ca-certificates.crt`,
`/etc/pki/tls/certs/ca-bundle.crt` and `/etc/ssl/cert.pem` that exists. With none of them an
HTTPS request fails before connecting. Proxy variables are ignored.

## Entry points

All in `HttpCurl`:

| Name | What it does |
|---|---|
| `request : Request → IO (Except Error Response)` | The final status and body, with header lines from interim and final response heads and any trailers |
| `requestDetailed` | The final status and fields from the final response head, with field values also available as bytes and body read failures reported separately |
| `requestFinalHeaders` | The final status and body, with fields from the final response head only |
| `parseFinalHeaders` | The fields of the final response head in libcurl's header text |
| `version` | The linked libcurl and TLS versions |

`Request` sets the method, URL, headers, body, basic authentication, `maxResponseBytes` (default
1 MiB), `connectTimeoutMs` (default 5 s) and `totalTimeoutMs` (default 30 s). Redirects are not
followed. An HTTP error status is an ordinary `Response`; `Error` covers connection, time limit,
TLS, size and other libcurl failures, and its messages never contain request data.

## What is proved and assumed

[`HttpCurl/ProofPin.lean`](HttpCurl/ProofPin.lean) pins the statements about `parseFinalHeaders`:
the same fields for CRLF and bare LF line endings, nothing from 1xx interim heads, nothing from
trailers. Everything else is an `@[extern]` call into C, listed in
`scripts/proof-bar-allowlist.txt`, and rests on libcurl and OpenSSL. `lake test` exercises the
binding against a localhost endpoint only (`test/responder.py`, plain HTTP and TLS with a
throwaway certificate); it stands for no real service.

## Stability

`ProofPin` is the stability contract for `parseFinalHeaders`: once released, a pinned statement does
not change without a version bump, and the request API above changes only with a version bump too.
Current pre-release version: `0.1.0`.
