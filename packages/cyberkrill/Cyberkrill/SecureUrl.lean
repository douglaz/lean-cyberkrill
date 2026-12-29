/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lightning.Lnurl.Url

namespace Cyberkrill

/-- The query cannot change the scheme or host. Do not decode its fields to check either. -/
def GenerateInvoice.beforeQuery (url : String) : String :=
  String.ofList (url.toList.takeWhile (· != '?'))

/-- Once a request has used HTTPS, refuse plain HTTP and disclose only the host. -/
def secureHop {ε : Type} (invalid : Lightning.LnurlError → ε) (insecure : String → ε)
    (secured : Bool) (url : String) : Except ε Bool :=
  match Lightning.Lnurl.parseUrl (GenerateInvoice.beforeQuery url) with
  | .error e => .error (invalid e)
  | .ok parts =>
    if parts.scheme = "https" then .ok true
    else if secured then .error (insecure parts.host)
    else .ok false

/-- Both the initial request URL and every resolved target have a normalized scheme.
Checking each adjacent pair also covers a chain that upgrades from HTTP. -/
def secureRedirect {ε : Type} (invalid : Lightning.LnurlError → ε) (insecure : String → ε)
    (base location : String) : Except ε (Option String) := do
  let some next ← (Lightning.Lnurl.resolveRedirect base location).mapError invalid | return none
  let _ ← secureHop invalid insecure (base.startsWith "https://") next
  return some next

end Cyberkrill
