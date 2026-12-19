/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Sha256
import Bitcoin
import Lightning
import FedimintInvite

/-! Calls into each of the four pure libraries and checks the answers. Every input is a
published vector or written out here; `lake exe consumer` exits 1 on any wrong answer. -/

/-- Print one result and whether it is the expected one. -/
def report (name : String) (actual expected : String) : IO Bool := do
  let ok := actual == expected
  IO.println s!"{if ok then "ok  " else "FAIL"} {name}: {actual}"
  unless ok do IO.println s!"     expected: {expected}"
  return ok

def main : IO UInt32 := do
  let mut results := #[]
  -- sha256: the FIPS 180-4 one-block example.
  results := results.push (← report "sha256 \"abc\""
    (Bitcoin.Hex.encode (Sha256.hash "abc".toUTF8))
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  -- bitcoin: a BIP173 address to its output script, and the first Trezor BIP39 vector.
  results := results.push (← report "bitcoin address script"
    (match Bitcoin.Address.decodeScript .mainnet "BC1QW508D6QEJXTDG4Y5R3ZARVARY0C5XW7KV8F3T4" with
      | .ok script => Bitcoin.Hex.encode script
      | .error _ => "refused")
    "0014751e76e8199196d454941c45d1b3a323f1433bd6")
  results := results.push (← report "bitcoin BIP39 words"
    (match Bitcoin.Bip39.entropyToMnemonic ⟨Array.replicate 16 0⟩ with
      | .ok words => " ".intercalate words
      | .error _ => "refused")
    ((List.replicate 11 "abandon").foldr (· ++ " " ++ ·) "about"))
  -- lightning: a Lightning address to its LNURL-pay URL (LUD-16), and an LNURL (LUD-01)
  -- encoded here from a URL of our own, decoded back.
  results := results.push (← report "lightning address URL"
    (match Lightning.lightningAddressUrl "alice@example.com" with
      | .ok url => url
      | .error _ => "refused")
    "https://example.com/.well-known/lnurlp/alice")
  let url := "https://example.com/lnurlp/alice?amount=1000"
  let lnurl := Bitcoin.Bech32.encode "lnurl" (Bitcoin.Bech32.convertbits8to5 url.toUTF8) .bech32
  results := results.push (← report "lightning LNURL host and URL"
    (match Lightning.decodeLnurl lnurl with
      | .ok decoded => decoded.host ++ " " ++ decoded.url
      | .error _ => "refused")
    ("example.com " ++ url))
  -- fedimint-invite: the invite published in cyberkrill's tests, and the federation ID its
  -- guardians' endpoints imply.
  let invite := "fed11qgqzxgthwden5te0v9cxjtnzd96xxmmfdckhqunfde3kjurvv4ejucm0d5hsqqfqkggx3jz0tvfv5n7lj0e7" ++
    "gs7nh47z06ry95x4963wfh8xlka7a80su3952t"
  let federation := "b21068c84f5b12ca4fdf93f3e443d3bd7c27e8642d0d52ea2e4dce6fdbbee9df"
  results := results.push (← report "fedimint invite"
    (match FedimintInvite.decode invite with
      | .ok decoded => decoded.federationId ++ " " ++ ", ".intercalate (decoded.guardians.map (·.url))
      | .error _ => "refused")
    (federation ++ " wss://api.bitcoin-principles.com/"))
  results := results.push (← report "fedimint federation ID from endpoints"
    ((FedimintInvite.federationIdOf [
      ⟨0, "wss://api.bitcoin-principles.com/", "Guardian 1"⟩,
      ⟨1, "wss://api.bitcoinprinciples.xyz/", "Guardian 4"⟩,
      ⟨2, "wss://api.bitcoinprinciples.net/", "Guardian 3"⟩,
      ⟨3, "wss://api.bitcoinprinciples.dev/", "guardian 2"⟩]).getD "refused")
    federation)
  let passed := (results.filter id).size
  IO.println s!"consumer: {passed} of {results.size} checks passed"
  return if passed == results.size then 0 else 1
