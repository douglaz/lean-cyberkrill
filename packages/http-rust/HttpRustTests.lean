/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import HttpRust
import HttpRustTestSupport
import Std.Async.System

open HttpRust

private def check (name : String) (ok : Bool) : IO Unit :=
  unless ok do throw <| IO.userError s!"assertion failed: {name}"

private def success (name : String) (value : Except Error Response) : IO Response := do
  match value with
  | .ok response => return response
  | .error error => throw <| IO.userError s!"assertion failed: {name}: {repr error}"

private def isTls : Except Error Response → Bool
  | .error (.tls ..) => true
  | _ => false

private def is2xx (r : Response) : Bool := r.status >= 200 && r.status < 300

private def isTimeout {α : Type} : Except Error α → Bool
  | .error (.timeout 28 _) => true
  | _ => false

private def isInvalidInput {α : Type} : Except Error α → Bool
  | .error (.transport 43 "Invalid request input") => true
  | _ => false

private def caseNames : Array String :=
  #["T1", "T2", "T3", "T4", "T5", "T6", "T7", "T8", "T9",
    "T10", "T11", "T12", "T13", "T14",
    "C1", "C2", "C3", "C4", "C5", "C6", "C7", "C8", "C9", "C10",
    "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8",
    "E1", "E2", "V1", "P1", "B1", "B2"]

private def runCase (name http tls closed ca : String) : IO Unit := do
  let base : Request := { url := http ++ "/echo", totalTimeoutMs := 3000 }
  let tlsReq : Request := { base with url := tls ++ "/echo" }
  match name with
  | "T1" =>
    let r ← success "T1 GET" (← request { base with headers := #[("X-Echo", "get-value")] })
    check "T1 status" (is2xx r)
    check "T1 request header" (r.headers.contains ("x-echo-x-echo", "get-value"))
    check "T1 response header" (r.headers.contains ("content-type", "application/octet-stream"))
  | "T2" =>
    let body := ByteArray.mk #[0, 1, 13, 10, 127, 128, 255, 0]
    let r ← success "T2 POST" (← request { base with
      method := .post
      body := some body
      headers := #[("X-Echo", "post-value"), ("X-Other", "second-value")] })
    check "T2 body" (r.body == body)
    check "T2 headers" (r.headers.contains ("x-echo-x-echo", "post-value") &&
      r.headers.contains ("x-echo-x-other", "second-value"))
  | "T3" =>
    let r ← success "T3 auth" (← request { base with
      url := http ++ "/auth"
      basicAuth := some ("synthetic-user", "synthetic-password") })
    check "T3 right auth" (is2xx r)
  | "T4" =>
    let r ← success "T4 normal response" (← request { base with
      url := http ++ "/auth"
      basicAuth := some ("wrong-user", "wrong-password") })
    check "T4 status 401" (r.status == 401)
  | "T5" =>
    let start ← IO.monoMsNow
    let result ← request { base with url := http ++ "/oversize", maxResponseBytes := 64 }
    check "T5 streaming size" (match result with | .error (.tooLarge n) => n == 64 | _ => false)
    check "T5 abort bound" ((← IO.monoMsNow) - start <= 1500)
  | "T6" =>
    let r ← success "T6 inclusive limit" (← request { base with
      url := http ++ "/exact"
      maxResponseBytes := 64 })
    check "T6 exact body" (r.body == ByteArray.mk (Array.replicate 64 120))
  | "T7" =>
    let start ← IO.monoMsNow
    let result ← request { base with url := http ++ "/stall", totalTimeoutMs := 300 }
    check "T7 timeout kind" (match result with | .error (.timeout 28 _) => true | _ => false)
    check "T7 timeout bound" ((← IO.monoMsNow) - start <= 1500)
  | "T8" =>
    check "T8 connect kind" (match ← request { base with url := closed } with
      | .error (.connect 7 _) => true | _ => false)
  | "T9" =>
    let result ← request { base with
      url := closed
      basicAuth := some ("synthetic-user", "synthetic-password") }
    let .error error := result | throw <| IO.userError "assertion failed: T9 expected error"
    let rendered := reprStr error
    check "T9 user redaction" ((rendered.splitOn "synthetic-user").length == 1)
    check "T9 password redaction" ((rendered.splitOn "synthetic-password").length == 1)
  | "T10" =>
    let r ← success "T10 headers" (← request { base with
      headers := #[("X-Empty", ""), ("X-Full", "full-value"), ("X-Whitespace", " \t ")] })
    check "T10 empty header present" (r.headers.contains ("x-echo-x-empty", ""))
    check "T10 full header" (r.headers.contains ("x-echo-x-full", "full-value"))
    check "T10 whitespace header present" (r.headers.contains ("x-echo-x-whitespace", ""))
  | "T11" =>
    check "T11 query at-sign" (is2xx (← success "T11 query at-sign"
      (← request { base with url := http ++ "?q=a@b" })))
    let userinfo := "http://user:pw@" ++ ((http.splitOn "://").drop 1).headD "" ++ "/echo"
    check "T11 reject userinfo" (match ← request { base with url := userinfo } with
      | .error (.transport 43 "Invalid request input") => true | _ => false)
  | "T12" =>
    let result ← request { base with url := http ++ "/empty-reply" }
    check "T12 code and message" (match result with
      | .error (.transport 52 message) => message == "Connection closed before a complete response head"
      | _ => false)
  | "T13" =>
    check "T13 one byte over limit" (match ← request { base with
        url := http ++ "/one-over", maxResponseBytes := 64 } with
      | .error (.tooLarge n) => n == 64 | _ => false)
  | "T14" =>
    -- Basic credentials beside a caller Authorization header would send two; both are refused.
    for header in ["Authorization", "authorization", "AuThOrIzAtIoN"] do
      let req := { base with
        url := http ++ "/auth"
        headers := #[(header, "Bearer synthetic-token")]
        basicAuth := some ("synthetic-user", "synthetic-password") }
      check s!"T14 request refuses {header} with basicAuth" (isInvalidInput (← request req))
      check s!"T14 requestDetailed refuses {header} with basicAuth" (isInvalidInput (← requestDetailed req))
  | "F1" | "F2" =>
    -- 103 Early Hints carries fields of its own before the final 302.
    let url := http ++ (if name == "F1" then "/early-hints" else "/early-hints-bare-lf")
    let r ← success s!"{name} final head" (← request { base with url })
    check s!"{name} final status" (r.status == 302)
    check s!"{name} only the fields of the final head, in order" (r.headers ==
      #[("location", "/status-404/final"), ("x-stage", "final"), ("content-length", "0")])
    if name == "F1" then
      let .ok detailed ← requestDetailed { base with url }
        | throw <| IO.userError "assertion failed: F1 detailed request"
      check "F1 detailed request uses the final head"
        (detailed.status == r.status && detailed.headers == r.headers &&
          detailed.headerBytes == some (r.headers.map fun (name, value) => (name, value.toUTF8)))
      -- An interim Location is never the one a caller reads.
      let hinted ← success "F1 interim Location" (← request { base with url := http ++ "/early-hints-location" })
      check "F1 an interim Location is never returned"
        (hinted.headers.filter (·.1 == "location") == #[("location", "/status-404/final")])
  | "F3" =>
    let r ← success "F3 bare line feeds" (← request { base with url := http ++ "/bare-lf" })
    check "F3 status and body" (r.status == 200 && r.body == "ok".toUTF8)
    check "F3 fields" (r.headers == #[("x-line-ending", "bare"), ("content-length", "2")])
  | "F4" =>
    -- Valid trailers, one with a value byte that is not UTF-8: the trailer lines are not headers.
    for path in ["/trailers", "/trailers-raw"] do
      let r ← success s!"F4 {path} request" (← request { base with url := http ++ path })
      check s!"F4 {path} request ignores the trailers" (r.status == 200 && r.body == "ok".toUTF8 &&
        r.headers == #[("transfer-encoding", "chunked"), ("trailer", "X-After")])
      let .ok detailed ← requestDetailed { base with url := http ++ path }
        | throw <| IO.userError s!"assertion failed: F4 {path} detailed request"
      check s!"F4 {path} valid trailers pass the detailed request" (detailed.bodyError.isNone &&
        detailed.body == "ok".toUTF8 && detailed.headers == r.headers)
  | "F8" =>
    -- 16,383 bytes (including final CRLF) is the largest accepted trailer section.
    let .ok maxOk ← requestDetailed { base with url := http ++ "/trailers-max" }
      | throw <| IO.userError "assertion failed: F8 /trailers-max detailed request"
    check "F8 /trailers-max accepted" (maxOk.status == 200 && maxOk.body == "ok".toUTF8 &&
      maxOk.bodyError.isNone)
    -- Malformed fields (including after a lone LF), too many fields, and oversized sections
    -- give an invalid-trailer body error.
    let cases : List (String × Request) :=
      ["/trailers-malformed", "/trailers-after-lf", "/trailers-size-with-lf",
        "/trailers-many", "/trailers-large", "/trailers-overflow"].map
        (fun path => (path, { base with url := http ++ path })) ++
      [("TLS /trailers-malformed", { tlsReq with url := tls ++ "/trailers-malformed", caFallback := some ca })]
    for (label, req) in cases do
      let .ok detailed ← requestDetailed req
        | throw <| IO.userError s!"assertion failed: F8 {label} detailed request"
      check s!"F8 {label} invalid trailer" (detailed.status == 200 && detailed.body == "ok".toUTF8 &&
        match detailed.bodyError with
        | some (.transport 8 "Invalid response trailer") => true
        | _ => false)
  | "F5" =>
    -- Values keep their bytes and a repeated name keeps both values, in order.
    let url := http ++ "/fields"
    let .ok detailed ← requestDetailed { base with url }
      | throw <| IO.userError "assertion failed: F5 detailed request"
    check "F5 repeated name and raw bytes" (detailed.bodyError.isNone && detailed.headerBytes == some #[
      ("x-dup", "one".toUTF8), ("x-dup", "two".toUTF8), ("x-other", "other".toUTF8),
      ("x-raw", ByteArray.mk #[99, 97, 102, 233]), ("content-length", "2".toUTF8)])
    check "F5 a field that is not UTF-8 refuses the text-only request"
      (match ← request { base with url } with
        | .error (.transport 8 "Invalid response header encoding") => true | _ => false)
  | "F6" =>
    let quick ← success "F6 reply inside the limit"
      (← request { base with url := http ++ "/delay-100/echo", totalTimeoutMs := 1500 })
    check "F6 completed" (is2xx quick)
    let start ← IO.monoMsNow
    let slow ← request { base with url := http ++ "/delay-1500/echo", totalTimeoutMs := 300 }
    check "F6 timeout kind" (match slow with | .error (.timeout 28 _) => true | _ => false)
    check "F6 timeout bound" ((← IO.monoMsNow) - start <= 1200)
  | "F7" =>
    let r ← success "F7 redirect" (← request { base with url := http ++ "/redirect-2/x" })
    check "F7 redirect is returned, not followed"
      (r.status == 302 && r.headers.contains ("location", "/redirect-1/x"))
    let missing ← success "F7 status" (← request { base with url := http ++ "/status-404/x" })
    check "F7 status segment" (missing.status == 404)
  | "C1" => check "C1 environment CA" (is2xx (← success "C1 environment CA" (← request tlsReq)))
  | "C2" => check "C2 untrusted CA" (isTls (← request tlsReq))
  | "C3" => check "C3 ignore NIX CA" (isTls (← request tlsReq))
  | "C4" => check "C4 empty environment CA" (is2xx (← success "C4 empty environment CA"
      (← request { tlsReq with caFallback := some ca })))
  | "C5" => check "C5 fallback hook" (is2xx (← success "C5 fallback hook"
      (← request { tlsReq with caFallback := some ca })))
  | "C6" => check "C6 missing hook" (isTls (← request { tlsReq with caFallback := some (ca ++ ".missing") }))
  | "C7" => check "C7 plain HTTP without CA" (is2xx (← success "C7 plain HTTP without CA" (← request base)))
  | "C8" => check "C8 environment precedence" (isTls (← request { tlsReq with caFallback := some ca }))
  | "C10" =>
    -- An oversized / non-terminating CA bundle stops at the read cap instead of exhausting memory.
    check "C10 oversized CA bundle refused" (match ← request { tlsReq with caFallback := some "/dev/zero" } with
      | .error (.tls 77 _) => true | _ => false)
    -- A CA bundle that never opens (a FIFO with no writer) is bounded by the connect limit.
    let dir ← IO.FS.createTempDir
    let fifo := dir / "stalled-ca.pem"
    try
      let made ← IO.Process.output { cmd := "mkfifo", args := #[fifo.toString] }
      check s!"C10 mkfifo exit {made.exitCode}" (made.exitCode == 0)
      let stalled := { tlsReq with caFallback := some fifo, connectTimeoutMs := 100 }
      let start ← IO.monoMsNow
      check "C10 stalled CA bundle times out" (isTimeout (← request stalled))
      check "C10 timeout bound" ((← IO.monoMsNow) - start <= 600)
      -- Seven more stalled reads fill the eight helper threads. A request with a usable CA
      -- bundle then spends its connect budget waiting for a slot.
      for _ in [0:7] do
        check "C10 stalled again" (isTimeout (← request stalled))
      let ready := { stalled with caFallback := some ca }
      let waitStart ← IO.monoMsNow
      check "C10 saturated helper pool times out" (isTimeout (← request ready))
      let waited := (← IO.monoMsNow) - waitStart
      check s!"C10 capacity wait took {waited} ms" (waited >= 90 && waited <= 600)
      -- Opening the FIFO for writing releases the blocked opens while the next request waits.
      let writer ← IO.Process.spawn { cmd := "timeout", args := #["1s", "sh", "-c",
        "sleep 0.15 && : > \"$1\"", "sh", fifo.toString] }
      try
        check "C10 request succeeds after capacity frees" (is2xx
          (← success "C10 released slot" (← request { ready with connectTimeoutMs := 700 })))
      finally
        let exitCode ← writer.wait
        check s!"C10 FIFO writer exit {exitCode}" (exitCode == 0)
    finally
      if ← fifo.pathExists then IO.FS.removeFile fifo
      IO.FS.removeDir dir
  | "C9" =>
    check "C9 initial missing CA" (isTls (← request tlsReq))
    Std.Async.System.setEnvVar "SSL_CERT_FILE" ca
    check "C9 per-request CA" (is2xx (← success "C9 per-request CA" (← request tlsReq)))
  | "V1" =>
    let text ← version
    check s!"V1 version names the stack: {text}" (text.startsWith "ureq/" &&
      (text.splitOn " rustls/").length == 2 && (text.splitOn " ring/").length == 2)
  | "P1" =>
    -- Every proxy variable names the closed port; the requests go direct regardless.
    check "P1 plain HTTP ignores proxy variables" (is2xx (← success "P1 HTTP" (← request base)))
    check "P1 HTTPS ignores proxy variables" (is2xx (← success "P1 HTTPS"
      (← request { tlsReq with caFallback := some ca })))
  | "B1" =>
    -- Ten bytes announced, four sent: the final head was received, the body was not.
    let url := http ++ "/short-body"
    check "B1 whole-transfer request fails" (match ← request { base with url } with
      | .error (.transport 18 _) => true | _ => false)
    let .ok detailed ← requestDetailed { base with url }
      | throw <| IO.userError "assertion failed: B1 detailed request"
    check "B1 detailed request keeps the head and the bytes read" (detailed.status == 200 &&
      detailed.body == "abcd".toUTF8 && detailed.headers == #[("content-length", "10")] &&
      match detailed.bodyError with | some (.transport 18 _) => true | _ => false)
  | "B2" =>
    -- The final head arrives at once and the body stalls: the deadline stays a transport error.
    let start ← IO.monoMsNow
    let result ← requestDetailed { base with url := http ++ "/head-then-stall", totalTimeoutMs := 300 }
    check "B2 detailed body timeout" (isTimeout result)
    check "B2 timeout bound" ((← IO.monoMsNow) - start <= 1500)
    let .ok stalled ← requestWithStatus { base with url := http ++ "/head-then-stall", totalTimeoutMs := 300 }
      | throw <| IO.userError "assertion failed: B2 acquired head before timeout"
    check "B2 deadline retains status when requested" (stalled.status == 200 && stalled.body.isEmpty &&
      match stalled.bodyError with | some (.timeout _ _) => true | _ => false)
    let .ok oversized ← requestWithStatus { base with
      url := http ++ "/status-503/oversize"
      maxResponseBytes := 64 }
      | throw <| IO.userError "assertion failed: B2 acquired head before size limit"
    check "B2 byte limit retains status when requested" (oversized.status == 503 && oversized.body.isEmpty &&
      match oversized.bodyError with | some (.tooLarge limit) => limit == 64 | _ => false)
  | _ => throw <| IO.userError s!"unknown case: {name}"

/-- The endpoint launcher cleans up after itself, so a failed case leaves nothing running. -/
private def testEndpointCleanup : IO Unit := do
  let dirRef ← IO.mkRef (none : Option System.FilePath)
  try
    HttpRustTestSupport.withEndpoint true fun endpoint => do
      dirRef.set (some endpoint.tempDir)
      throw <| IO.userError "callback failure"
  catch _ => pure ()
  let some dir ← dirRef.get | throw <| IO.userError "E1 callback not reached"
  check "E1 exception cleanup" (!(← dir.pathExists))

private def runTests (only : Option String) : IO Unit := do
    HttpRustTestSupport.withEndpoint false fun http => do
      HttpRustTestSupport.withEndpoint true fun tls => do
        let cert := tls.caCert
        let app := (← IO.appPath).toString
        let mut count := 0
        for name in caseNames do
          if only.isSome && only != some name then continue
          let ssl : Option String :=
            if name == "C1" then some cert.toString
            else if name == "C4" then some ""
            else if name == "C8" || name == "C9" then some (cert.toString ++ ".missing")
            else none
          let nix := if name == "C3" then some cert.toString else none
          let closedUrl := s!"http://127.0.0.1:{http.closedPort}/"
          let proxies : Array (String × Option String) := if name == "P1" then
              #["HTTP_PROXY", "http_proxy", "HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy"].map
                (·, some closedUrl) ++ #[("NO_PROXY", none), ("no_proxy", none)]
            else #[]
          let args := match name with
            | "E1" => #[app, "--endpoint-cleanup"]
            -- The helper starts its own responder. Reuse the suite's certificate and key.
            | "E2" => #["python3", "-I", "../http-rust/test/check-tls-eof.py", tls.tempDir.toString]
            | _ => #[app, "--case", name, http.url, tls.url, closedUrl, cert.toString]
          let result ← IO.Process.output {
            cmd := "timeout", args := #["--kill-after=1s", "2s"] ++ args
            env := #[("SSL_CERT_FILE", ssl), ("NIX_SSL_CERT_FILE", nix)] ++ proxies }
          IO.print result.stdout
          IO.eprint result.stderr
          check s!"{name} outer deadline (2s)" (result.exitCode != 124 && result.exitCode != 137)
          check s!"{name} child exit {result.exitCode}" (result.exitCode == 0)
          IO.println s!"{name}: PASS"
          count := count + 1
        check "pinned case count" (count == if only.isSome then 1 else 38)
        IO.println s!"http-rust cases: {count}/{if only.isSome then 1 else 38}"

def main (args : List String) : IO Unit := do
  match args with
  | ["--endpoint-cleanup"] => testEndpointCleanup
  | ["--case", name, http, tls, closed, ca] => runCase name http tls closed ca
  | ["--only", name] => runTests (some name)
  | [] => runTests none
  | _ => throw <| IO.userError "usage: HttpRustTests [--only CASE]"
