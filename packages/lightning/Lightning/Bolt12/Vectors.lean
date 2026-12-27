-- Extracted and reformatted from https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/bolt12/offers-test.json.
-- CC-BY-4.0, lightning/bolts contributors. See test-data/offers-test.json.provenance.
import Lightning.Bolt12
import Bitcoin.DecideExcept
import Bitcoin.Hex

namespace Lightning.Bolt12.Vectors

open scoped Bitcoin.DecideExcept

/-- Compressed public points in the Published vectors: all of the accepted ones, and the issuer id of
refused ones, so that those are refused for the rule they test. -/
def curve : Curve where
  isValidPubkey key :=
    ["020202020202020202020202020202020202020202020202020202020202020202",
     "02eec7245d6b7d2ccb30380bfbe2a3648cd7a942653f5aa340edcea1f283686619",
     "0324653eac434488002cc06bbfb7f10fe18991e35f9fe4302dbea6d2353dc0ab1c",
     "035be5e9478209674a96e60f1f037f6176540fd001fa1d64694770c56a7709c42c"].contains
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

example : validate curve [⟨6, "USD".toUTF8.data.toList⟩, ⟨22, issuer.data.toList⟩] =
    .error "BOLT12 currency requires an amount" := by decide +kernel

-- `decode` never passes these on: an amount given twice, and a description before the amount.
example : validate curve (⟨8, [1]⟩ :: priced [2] []) = .error orderError := by decide +kernel
example : validate curve [⟨10, [97]⟩, ⟨8, [1]⟩, ⟨22, issuer.data.toList⟩] = .error orderError := by
  decide +kernel

example : parseField curve ⟨8, []⟩ = .error "zero BOLT12 amount" := by decide +kernel

example : parseField curve ⟨2, []⟩ = .error "empty BOLT12 chains" := by decide +kernel

example : parseField curve ⟨16, []⟩ = .error "empty BOLT12 paths" := by decide +kernel

-- Seven refused vectors break up before the rule they are named after, so these inputs, written
-- here, reach it: blinded paths first, then the permitted types.
private def key : List UInt8 := issuer.data.toList
private def badKey : List UInt8 := List.replicate 33 3
private def onePath (node pathKey hopKey : List UInt8) : Record :=
  ⟨16, node ++ pathKey ++ [1] ++ hopKey ++ [0, 1, 0xaa]⟩

example : parseField curve (onePath key key key) =
    .ok (.paths [⟨.node issuer, issuer, [⟨issuer, ⟨#[0xaa]⟩⟩]⟩]) := by decide +kernel
example : parseField curve (onePath [1, 0, 0, 0, 0, 0, 0, 1, 2] key key) =
    .ok (.paths [⟨.channel 1 258, issuer, [⟨issuer, ⟨#[0xaa]⟩⟩]⟩]) := by decide +kernel
example : parseField curve (onePath badKey key key) = .error "invalid BOLT12 compressed point" := by
  decide +kernel
example : parseField curve (onePath key badKey key) = .error "invalid BOLT12 compressed point" := by
  decide +kernel
example : parseField curve (onePath key key badKey) = .error "invalid BOLT12 compressed point" := by
  decide +kernel
example : parseField curve ⟨16, key ++ key ++ [0]⟩ = .error "empty BOLT12 blinded path" := by
  decide +kernel
example : parseField curve ⟨16, key ++ key⟩ = .error "missing BOLT12 blinded path hop count" := by
  decide +kernel
example : parseField curve ⟨16, (onePath key key key).value.dropLast⟩ = .error "truncated BOLT12 field" := by
  decide +kernel

/-- Whatever the curve accepts, a compressed point has 33 bytes and starts with 2 or 3. -/
example : [4 :: key.drop 1, key ++ [0], key.dropLast].all (fun raw =>
    parseField ⟨fun _ => true⟩ ⟨22, raw⟩ = .error "invalid BOLT12 compressed point") = true := by
  decide +kernel

example : [79, 1000000001, 1999999999].all (fun type =>
    parseField curve ⟨type, [7]⟩ = .ok (.unknown ⟨type, [7]⟩)) = true := by decide +kernel
example : [0, 80, 999999999, 2000000000, 2000000001].all (fun type => parseField curve ⟨type, []⟩ =
    .error s!"BOLT12 offer field {type} outside permitted ranges") = true := by decide +kernel
example : [24, 78, 1000000000, 1000000002].all (fun type => parseField curve ⟨type, []⟩ =
    .error s!"unknown even BOLT12 offer field {type}") = true := by decide +kernel

example : readBigSize [0xfd, 0, 0xfc] = .error "non-minimal BOLT12 BigSize" := by decide +kernel

example : parseField curve ⟨8, [0, 1]⟩ = .error "invalid BOLT12 tu64" := by decide +kernel
example : parseField curve ⟨8, List.replicate 9 1⟩ = .error "invalid BOLT12 tu64" := by decide +kernel

example : parseField curve ⟨12, [0, 2]⟩ = .error "non-minimal BOLT12 features" := by decide +kernel

example : parseField curve ⟨12, [1, 0, 0]⟩ = .error "unknown even BOLT12 feature bit 16" := by decide +kernel

example : parseField curve ⟨12, [2]⟩ = .ok (.features ⟨#[2]⟩) := by decide +kernel

example : parseField curve ⟨6, "USD".toUTF8.data.toList⟩ = .ok (.currency "USD") := by decide +kernel

example : parseField curve ⟨6, "msat".toUTF8.data.toList⟩ =
    .error "BOLT12 currency is not an ISO 4217 code" := by decide +kernel

example : parseField curve ⟨6, "usd".toUTF8.data.toList⟩ =
    .error "BOLT12 currency is not an ISO 4217 code" := by decide +kernel

example : parseField curve ⟨6, []⟩ = .error "BOLT12 currency is not an ISO 4217 code" := by decide +kernel

example : parseField curve ⟨18, [0xe2, 0x80, 0x8b]⟩ =
    .error "forbidden Unicode character in BOLT12 text" := by decide +kernel

end Lightning.Bolt12.Vectors
