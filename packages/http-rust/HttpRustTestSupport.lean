/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/

/-! Test-only launcher for the loopback endpoint that exercises the native binding. -/
namespace HttpRustTestSupport

/-- Resources owned by `withEndpoint`; paths remain valid throughout its callback. -/
structure Endpoint where
  port : UInt16
  closedPort : UInt16
  caCert : System.FilePath
  tempDir : System.FilePath
  tls : Bool

/-- The literal loopback URL for this endpoint. -/
def Endpoint.url (endpoint : Endpoint) : String :=
  s!"{if endpoint.tls then "https" else "http"}://127.0.0.1:{endpoint.port}"

/-- Start, wait for READY, run the callback, then stop and reap the server and remove
its private artifacts, even on exceptions. stderr is inherited, never an undrained pipe.
The child also stops on stdin EOF if its launcher is killed. -/
def withEndpoint {α : Type} (tls : Bool) (action : Endpoint → IO α)
    (script : Option String := none) : IO α := do
  let dir ← IO.FS.createTempDir
  let cert := dir / "ca.crt"
  let key := dir / "server.key"
  try
    if tls then
      let generated ← IO.Process.output {
        cmd := "openssl", args := #["req", "-x509", "-newkey", "ec",
          "-pkeyopt", "ec_paramgen_curve:P-256", "-nodes", "-days", "1", "-subj", "/CN=localhost",
          "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
          -- A server certificate trusted directly: rustls refuses a CA certificate (OpenSSL's
          -- default for `req -x509`) as the server's own.
          "-addext", "basicConstraints=critical,CA:FALSE", "-keyout", key.toString,
          "-out", cert.toString] }
      unless generated.exitCode == 0 do
        throw <| IO.userError s!"openssl certificate generation: {generated.stderr}"
    let child ← IO.Process.spawn {
      cmd := "python3"
      args := #["-I", "../http-rust/test/responder.py"] ++
        (if tls then #["--tls", "--cert", cert.toString, "--key", key.toString] else #[]) ++
        (script.map (#["--script", ·])).getD #[]
      stdin := .piped, stdout := .piped, stderr := .inherit }
    let reaped ← IO.mkRef false
    try
      let ready ← child.stdout.getLine
      let ["READY", port, closed] := ready.trimAscii.toString.splitOn " "
        | do
          let exitCode ← child.wait
          reaped.set true
          throw <| IO.userError s!"endpoint failed before READY (exit {exitCode}): {ready}"
      let some port := port.toNat? | throw <| IO.userError "invalid endpoint port"
      let some closed := closed.toNat? | throw <| IO.userError "invalid closed port"
      unless port > 0 && port <= 65535 && closed > 0 && closed <= 65535 do
        throw <| IO.userError "endpoint port out of range"
      action {
        port := port.toUInt16
        closedPort := closed.toUInt16
        caCert := cert
        tempDir := dir
        tls }
    finally
      unless ← reaped.get do
        if (← child.tryWait).isNone then
          child.kill
          let _ ← child.wait
  finally
    for path in #[cert, key] do
      if ← path.pathExists then IO.FS.removeFile path
    IO.FS.removeDir dir

end HttpRustTestSupport
