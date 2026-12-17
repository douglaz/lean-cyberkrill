/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lightning

namespace LightningTests.Lnurl
open Lightning

private def check (label : String) (ok : Bool) : IO Unit :=
  unless ok do throw (IO.userError s!"assertion failed: {label}")

private def getOk {ε α : Type} (label : String) (value : Except ε α) : IO α :=
  match value with
  | .ok v => pure v
  | .error _ => throw (IO.userError s!"assertion failed: {label}")

private def refused {α : Type} (label : String) (expected : LnurlError)
    (actual : Except LnurlError α) : IO Unit :=
  check label (match actual with | .error e => e == expected | .ok _ => false)

/-- LUD-01 encoding of any URL bytes, to build inputs for the decoder. -/
private def lnurl (url : String) (variant : Bitcoin.Bech32.Variant := .bech32) : String :=
  Bitcoin.Bech32.encode "lnurl" (Bitcoin.Bech32.convertbits8to5 url.toUTF8) variant

/-- URL, host, base, raw query and decoded pairs, where a later duplicate key wins. -/
private def decodedUrls : List (String × String × String × Option String × List (String × String)) := [
  ("HTTPS://EXAMPLE.COM:00443/p?q=a+b&%61=first&a=last#frag", "example.com", "https://example.com/",
    some "q=a+b&%61=first&a=last", [("q", "a b"), ("a", "last")]),
  ("https://example.com/?q=%2B+%20&empty=&flag&&x=a=b", "example.com", "https://example.com/",
    some "q=%2B+%20&empty=&flag&&x=a=b", [("q", "+  "), ("empty", ""), ("flag", ""), ("x", "a=b")]),
  ("https://example.com/?q=%ZZ&x=%FF&y=%E2%82", "example.com", "https://example.com/",
    some "q=%ZZ&x=%FF&y=%E2%82", [("q", "%ZZ"), ("x", "\ufffd"), ("y", "\ufffd")]),
  ("https://example.com/?q=a b'café", "example.com", "https://example.com/",
    some "q=a%20b%27caf%C3%A9", [("q", "a b'café")]),
  ("https://example.com/", "example.com", "https://example.com/", none, []),
  ("https://example.com/?#fragment", "example.com", "https://example.com/", some "", []),
  ("\x00 \x1fhttps://ex\tample.com/pa\rth?x=a\nb \x00", "example.com", "https://example.com/",
    some "x=ab", [("x", "ab")]),
  ("https:\\\\/\\example.com/path", "example.com", "https://example.com/", none, []),
  ("https://example.com\\@evil.invalid/", "example.com", "https://example.com/", none, []),
  ("https://1%2e2%2e3%2e4/", "1.2.3.4", "https://1.2.3.4/", none, []),
  ("https://example.com:65535/", "example.com", "https://example.com/", none, []),
  ("http://127.0.0.1:8080/", "127.0.0.1", "http://127.0.0.1/", none, [])]

private def refusedUrls : List (String × LnurlError) := [
  ("https://user@example.com/", .unsupportedUrlForm .userinfo),
  ("https://[::1]/", .unsupportedUrlForm .ipv6),
  ("https://0x7f000001/", .unsupportedUrlForm .ipv4Form),
  ("https://2130706433/", .unsupportedUrlForm .ipv4Form),
  ("https://127.1/", .unsupportedUrlForm .ipv4Form),
  ("https://127.0.0.010/", .unsupportedUrlForm .ipv4Form),
  ("https://foo.123/", .unsupportedUrlForm .ipv4Form),
  ("https://bücher.invalid/", .unsupportedUrlForm .idnaRequired),
  ("https://xn--bcher-kva.invalid/", .unsupportedUrlForm .idnaRequired),
  ("https://", .missingHost), ("https://?q=x", .missingHost),
  ("https://%23/", .invalidHost), ("https://%40/", .invalidHost), ("https://%ZZ.invalid/", .invalidHost),
  ("https://%FF.invalid/", .invalidHost), ("https://exam ple.com/", .invalidHost),
  ("https://127.0.0.256/", .invalidIpv4),
  ("https://example.com:65536/", .invalidPort), ("https://example.com:-1/", .invalidPort),
  ("https://example.com:80:90/", .invalidPort),
  ("/example.com/path", .unsupportedScheme), ("ftp://example.com/", .unsupportedScheme)]

private def decoding : IO Unit := do
  for (url, host, base, query, pairs) in decodedUrls do
    let out ← getOk s!"LNURL {url}" (decodeLnurl (lnurl url))
    check s!"LNURL {url} fields" (out.bech32 == lnurl url && out.url == url && out.host == host &&
      out.base == base && out.query == query && out.queryParams.length == pairs.length &&
      pairs.all fun (key, value) => out.queryParams.lookup key == some value)
  for (url, error) in refusedUrls do refused s!"LNURL refusal {url}" error (decodeLnurl (lnurl url))
  IO.println s!"LNURL URLs: {decodedUrls.length} decoded, {refusedUrls.length} refused"
  let code := lnurl "https://example.com/"
  for input in ["\u00a0\t" ++ code ++ "\u3000", code.map Char.toUpper,
      lnurl "https://example.com/" .bech32m] do
    check "LNURL spelling" ((decodeLnurl input).toOption.map (·.url) == some "https://example.com/")
  let notUtf8 := Bitcoin.Bech32.encode "lnurl" (Bitcoin.Bech32.convertbits8to5 ⟨#[0x68, 0xff]⟩) .bech32
  for (input, error) in [("not_an_lnurl", LnurlError.wrongPrefix),
      (Bitcoin.Bech32.encode "lnurlx" [] .bech32, .wrongHrp), (notUtf8, .invalidUtf8),
      ("LNURL", .bech32 .missingSeparator), ("lnurl1q", .bech32 .shortChecksum),
      ("lnurl1qqqqqq", .bech32 .checksumMismatch), ("LNURL1qqqqqq", .bech32 .mixedCase),
      (lnurl ("https://example.com/" ++ String.ofList (List.replicate 1000 'a')), .bech32 .tooLong)] do
    refused s!"LNURL {input.take 12}" error (decodeLnurl input)
  IO.println "LNURL strings: 3 spellings, 8 refused"

private def addresses : IO Unit := do
  for (input, expected) in [("user@example.com", "https://example.com/.well-known/lnurlp/user"),
      ("user+tag@example.com", "https://example.com/.well-known/lnurlp/user+tag"),
      (" user @example.com ", "https://example.com /.well-known/lnurlp/ user ")] do
    check s!"address {input}" ((lightningAddressUrl input).toOption == some expected)
  for input in ["invalid", "user@domain@com", "user@", "@domain.com", "@"] do
    refused s!"address {input}" .malformedAddress (lightningAddressUrl input)
  IO.println "lightning addresses: 3 accepted, 5 refused"

/-- A pay request with one field replaced, or removed when `value` is `none`. -/
private def payRequest (field : String) (value : Option String) : Except String Lean.Json :=
  let fields := [("callback", "\"https://example.com/cb\""), ("maxSendable", "10000"),
    ("minSendable", "1000"), ("metadata", "\"text\""), ("tag", "\"payRequest\"")].filter (·.1 != field)
  let fields := match value with | some v => fields ++ [(field, v)] | none => fields
  Lean.Json.parse ("{" ++ String.intercalate "," (fields.map fun (k, v) => s!"\"{k}\":{v}") ++ "}")

private def models : IO Unit := do
  let request (field : String) (value : Option String) : IO (Except LnurlError LnurlPayRequest) := do
    return LnurlPayRequest.fromJson (← getOk "request JSON" (payRequest field value))
  for (value, expected) in [(none, none), (some "null", none), (some "0", some 0),
      (some "65535", some 65535)] do
    let out ← getOk "pay request" (← request "commentAllowed" value)
    check "pay request fields" (out == ⟨"https://example.com/cb", ⟨10000⟩, ⟨1000⟩, "text",
      "payRequest", expected⟩)
  let out ← getOk "pay request maximum" (← request "maxSendable" (some "18446744073709551615"))
  check "pay request maximum" (out.maxSendable.msat == 18446744073709551615)
  let mut count := 0
  for (field, values) in [("callback", [none, some "null", some "[]"]),
      ("metadata", [none, some "null", some "1"]), ("tag", [none, some "null", some "{}"]),
      ("minSendable", [none, some "null", some "-1", some "1.5", some "1.0", some "\"1\"", some "true"]),
      ("maxSendable", [none, some "null", some "-1", some "1.5", some "18446744073709551616"]),
      ("commentAllowed", [some "65536", some "-1", some "1.5", some "\"1\"", some "[]"])] do
    for value in values do
      refused s!"pay request {field}={value}" (.malformedResponse field) (← request field value)
      count := count + 1
  IO.println s!"LNURL-pay requests: 5 accepted, {count} refused"
  for (source, expected) in [("{\"pr\":\"x\"}", (⟨"x", none⟩ : LnurlPayCallback)),
      ("{\"pr\":\"x\",\"routes\":null,\"other\":1}", ⟨"x", none⟩),
      ("{\"pr\":\"x\",\"routes\":[\"r\",\"\"]}", ⟨"x", some #["r", ""]⟩)] do
    let out ← getOk "callback" (LnurlPayCallback.fromJson (← getOk "callback JSON" (Lean.Json.parse source)))
    check s!"callback {source}" (out == expected)
  for (source, field) in [("{}", "pr"), ("{\"pr\":1}", "pr"), ("{\"status\":\"ERROR\"}", "pr"),
      ("{\"pr\":\"x\",\"routes\":[1]}", "routes"), ("{\"pr\":\"x\",\"routes\":{}}", "routes")] do
    refused s!"callback {source}" (.malformedResponse field)
      (LnurlPayCallback.fromJson (← getOk "callback JSON" (Lean.Json.parse source)))
  IO.println "LNURL-pay callbacks: 3 accepted, 5 refused"

/-- What survives `Lean.Json.parse`: a number keeps its decimal scale and the last
duplicate key wins. -/
private def jsonNumbers : IO Unit := do
  for (raw, accepted) in [("1.0", false), ("1e3", true), ("1e0", true), ("1.0e1", true), ("-0", true)] do
    let parsed ← getOk "number JSON" (payRequest "maxSendable" (some raw))
    check s!"JSON number {raw}" ((LnurlPayRequest.fromJson parsed).isOk == accepted)
  let parsed ← getOk "duplicate JSON" (payRequest "maxSendable" (some "1,\"maxSendable\":2"))
  let out ← getOk "duplicate model" (LnurlPayRequest.fromJson parsed)
  check "JSON duplicate key" (out.maxSendable.msat == 2)
  IO.println "JSON numbers and duplicate key: 6/6"

private def largeInputs : IO Unit := do
  let segments := List.replicate 100000 "a"
  let path := "/" ++ String.intercalate "/" segments
  check "large callback path exact result"
    ((Lnurl.callbackUrl ("https://example.com" ++ path) 1 none).toOption ==
      some ("https://example.com" ++ path ++ "?amount=1"))
  let dotted := "/" ++ String.join (List.replicate 100000 "a/../")
  check "large dotted callback exact result"
    ((Lnurl.callbackUrl ("https://example.com" ++ dotted) 1 none).toOption ==
      some "https://example.com/?amount=1")
  IO.println "large callback paths: 2/2 (100000 ordinary segments; 100000 dot-segment pairs)"
  let query := String.intercalate "&" ((List.range 100000).map fun i => s!"k{i}=v") ++
    "&dup=first&%64up=last&quoted='raw'"
  let source := "https://example.com/pay?" ++ query
  check "large query fits response bound" (source.toUTF8.size < 1048576)
  let escaped := query.replace "'" "%27"
  check "large request query exact result"
    ((Lnurl.normalizeUrl source).toOption == some ("https://example.com/pay?" ++ escaped))
  check "large callback query exact result"
    ((Lnurl.callbackUrl source 1 none).toOption ==
      some ("https://example.com/pay?" ++ escaped ++ "&amount=1"))
  check "large redirect query exact result"
    ((Lnurl.resolveRedirect "https://example.com/start" ("/pay?" ++ query)).toOption == some (some source))
  IO.println "large URL queries: 3/3 (100000 distinct parameters; raw duplicates and spelling retained)"
  let zeroes := String.ofList (List.replicate 900000 '0')
  check "large zero-padded port exact result"
    ((Lnurl.callbackUrl ("https://example.com:" ++ zeroes ++ "443/pay") 1 none).toOption ==
      some "https://example.com/pay?amount=1")
  let digits := String.ofList (List.replicate 900000 '9')
  refused "large invalid decimal port" .invalidPort
    (Lnurl.callbackUrl ("https://example.com:" ++ digits ++ "/pay") 1 none)
  refused "large invalid decimal IPv4 component" .invalidIpv4
    (Lnurl.callbackUrl ("https://1." ++ String.ofList (List.replicate 50000 '9') ++ ".1.1/pay") 1 none)
  IO.println "large URL numbers: 3/3 (900000-digit ports; 50000-digit IPv4 component)"

private def callbacks : IO Unit := do
  let rows : List (String × Nat × Option String × String) := [
    ("HTTPS://EXAMPLE.COM:00443/p?q=a+b&%61=first&a=last#frag", 123, some "a + café",
      "https://example.com/p?q=a+b&%61=first&a=last&amount=123&comment=a+%2B+caf%C3%A9#frag"),
    ("http://EXAMPLE.COM:080", 0, none, "http://example.com/?amount=0"),
    ("https://example.com:00081/a/../b/./c", 1, some "", "https://example.com:81/b/c?amount=1&comment="),
    ("https://example.com/a/%2E%2e/b?x=1&x=2&", 2, none, "https://example.com/b?x=1&x=2&&amount=2"),
    ("https://example.com/a\\b?q='é#frag ment", 3, some "~!*()",
      "https://example.com/a/b?q=%27%C3%A9&amount=3&comment=%7E%21*%28%29#frag%20ment"),
    ("https://example.com/?#", 4, none, "https://example.com/?amount=4#"),
    ("https://example.com//a//b/..", 5, none, "https://example.com//a//?amount=5"),
    ("https://example.com/a b/é?x=%ZZ&x=%FF#?x", 6, none,
      "https://example.com/a%20b/%C3%A9?x=%ZZ&x=%FF&amount=6#?x")]
  check "callback URL count" (rows.length == 8)
  for (url, amount, comment, expected) in rows do
    check ("callback URL " ++ url) ((Lnurl.callbackUrl url amount comment).toOption == some expected)
  for url in ["ftp://example.com/", "https://[::1]/", "https://127.1/", "https://a@b/", "https://é.example/"] do
    check "callback URL subset refusal" (!(Lnurl.callbackUrl url 1 none).isOk)
  IO.println "callback URL serialization: 8/8; subset refusals: 5/5"
  let requests := [
    ("HTTPS://EXAMPLE.COM:00443/.well-known/lnurlp/user name", "https://example.com/.well-known/lnurlp/user%20name"),
    ("https://example.com/a/../b?q=1&q=2#x y", "https://example.com/b?q=1&q=2#x%20y"),
    ("http://EXAMPLE.COM:080?", "http://example.com/?")]
  check "request normalization count" (requests.length == 3)
  for (source, expected) in requests do
    check ("request normalization " ++ source) ((Lnurl.normalizeUrl source).toOption == some expected)
  let redirects : List (String × Option String) := [
    ("../done?x=1&x=2", some "https://example.com/done?x=1&x=2"),
    ("./done", some "https://example.com/a/done"),
    ("/done", some "https://example.com/done"),
    ("//OTHER.EXAMPLE:443/done", some "https://OTHER.EXAMPLE:443/done"),
    ("http://EXAMPLE.COM:80/done", some "http://EXAMPLE.COM:80/done"),
    ("?q=2", some "https://example.com/a/b?q=2"),
    ("#new", some "https://example.com/a/b?q=1"),
    ("", some "https://example.com/a/b?q=1"),
    ("/bad path", none), ("/bad%ZZ", none), ("é", none),
    ("/bad[x]", none), ("/pay?q=[x]", none), ("#x#y", none),
    ("https:/foo", none), ("https://127.0.0.1:bad/pay", none), ("//", none),
    ("./keep/%2e%2e/finished?amount=2000&note='raw'", some "https://example.com/a/finished?amount=2000&note='raw'"),
    ("?note='raw'", some "https://example.com/a/b?note='raw'")]
  check "redirect resolution count" (redirects.length == 19)
  for (location, expected) in redirects do
    check ("redirect resolution " ++ location)
      ((Lnurl.resolveRedirect "https://example.com/a/b?q=1#old" location).toOption == some expected)
  for location in ["ftp://example.com/", "https://[::1]/", "https://127.1/", "https://a@b/", "https://xn--x.example/"] do
    check "redirect subset refusal" (!(Lnurl.resolveRedirect "https://example.com/" location).isOk)
  check "redirect absolute HTTP URI required"
    (!(Lnurl.resolveRedirect "https://example.com/" "https:foo").isOk)
  check "redirect base URI syntax"
    ((Lnurl.resolveRedirect "https://example.com/a[b]" "/done").toOption == some none)
  IO.println "request URL normalization: 3/3; redirect resolution: 19/19; redirect subset refusals: 5/5; HTTP URI checks: 2/2"

def run : IO Unit := do
  decoding; addresses; models; jsonNumbers; callbacks; largeInputs

end LightningTests.Lnurl
