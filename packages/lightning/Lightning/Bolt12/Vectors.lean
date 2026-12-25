-- Extracted and reformatted from https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/bolt12/offers-test.json.
-- CC-BY-4.0, lightning/bolts contributors. See test-data/offers-test.json.provenance.
import Lightning.Bolt12
import Bitcoin.DecideExcept
import Bitcoin.Hex

namespace Lightning.Bolt12.Vectors

open scoped Bitcoin.DecideExcept

/-- Compressed public points in the accepted Published vectors. -/
def curve : Curve where
  isValidPubkey key :=
    ["020202020202020202020202020202020202020202020202020202020202020202",
     "02eec7245d6b7d2ccb30380bfbe2a3648cd7a942653f5aa340edcea1f283686619",
     "0324653eac434488002cc06bbfb7f10fe18991e35f9fe4302dbea6d2353dc0ab1c"].contains
      (Bitcoin.Hex.encode key)

def minimal : String := "lno1zcss9mk8y3wkklfvevcrszlmu23kfrxh49px20665dqwmn4p72pksese"

def issuer : ByteArray :=
  (Bitcoin.Hex.decode "02eec7245d6b7d2ccb30380bfbe2a3648cd7a942653f5aa340edcea1f283686619").getD
    ByteArray.empty

set_option maxRecDepth 4096 in
example : decode curve minimal = .ok ⟨[⟨22, issuer.data.toList⟩], [.issuerId issuer]⟩ := by decide +kernel

example : decode curve "lno1" = .error "BOLT12 offer requires an issuer id or blinded paths" := by decide +kernel

example : validate curve [⟨8, [1]⟩] = .error "BOLT12 amount requires a description" := by decide +kernel

-- BOLT #1 allows at most 21 million BTC in millisatoshi. Another currency has no such limit.
private def priced (amount : List UInt8) (currency : List Record) : List Record :=
  currency ++ [⟨8, amount⟩, ⟨10, [97]⟩, ⟨22, issuer.data.toList⟩]

example : (validate curve (priced [0x1d, 0x24, 0xb2, 0xdf, 0xac, 0x52, 0, 0] [])).map Offer.fields =
    .ok [.amount 2100000000000000000, .description "a", .issuerId issuer] := by decide +kernel

example : validate curve (priced [0x1d, 0x24, 0xb2, 0xdf, 0xac, 0x52, 0, 1] []) =
    .error "BOLT12 amount is over 21 million BTC, the BOLT #1 limit" := by decide +kernel

example : (validate curve (priced (List.replicate 8 0xff) [⟨6, "USD".toUTF8.data.toList⟩])).isOk = true := by
  decide +kernel

example : readBigSize [0xfd, 0, 0xfc] = .error "non-minimal BOLT12 BigSize" := by decide +kernel

example : parseField curve ⟨8, [0, 1]⟩ = .error "invalid BOLT12 tu64" := by decide +kernel

example : parseField curve ⟨12, [0, 2]⟩ = .error "non-minimal BOLT12 features" := by decide +kernel

example : parseField curve ⟨12, [1, 0, 0]⟩ = .error "unknown even BOLT12 feature bit 16" := by decide +kernel

example : parseField curve ⟨12, [2]⟩ = .ok (.features ⟨#[2]⟩) := by decide +kernel

example : parseField curve ⟨6, "USD".toUTF8.data.toList⟩ = .ok (.currency "USD") := by decide +kernel

example : parseField curve ⟨6, "msat".toUTF8.data.toList⟩ =
    .error "BOLT12 currency is not an ISO 4217 code" := by decide +kernel

example : parseField curve ⟨6, []⟩ = .error "BOLT12 currency is not an ISO 4217 code" := by decide +kernel

example : parseField curve ⟨18, [0xe2, 0x80, 0x8b]⟩ =
    .error "forbidden Unicode character in BOLT12 text" := by decide +kernel

end Lightning.Bolt12.Vectors
