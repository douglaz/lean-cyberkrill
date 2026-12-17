/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.DecideExcept
import Bitcoin.Hex
import Lightning.Bolt11.AmountProofs
import Lightning.Bolt11.Proofs
import Lightning.Lnurl.Codec

/-! # Published vectors and witnesses, checked by the kernel

The invoices are BOLT #11 examples, extracted and reformatted from
https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/11-payment-encoding.md
(lightning/bolts contributors, CC-BY-4.0).
The whole published set, with curve operations, runs in `lake test`. -/

namespace Lightning.Vectors

open scoped Bitcoin.DecideExcept
open Bolt11

/-! ## Amounts -/

example : (parseHrp "lnbc2500u").map Hrp.amount = .ok (some ⟨250000000⟩) := by decide +kernel
example : (parseHrp "lnbc9678785340p").map Hrp.amount = .ok (some ⟨967878534⟩) := by decide +kernel
example : parseHrp "lnbc2500x" = .error .unknownSiPrefix := by decide +kernel
example : (parseHrp "lnbc2500000001p" >>= checkPrecision) = .error .impreciseAmount := by decide +kernel

example : RepresentableHrp ⟨.bc, some 2500, some .micro⟩ := by unfold RepresentableHrp; decide
example : ¬ RepresentableHrp ⟨.bc, some 18446744073709551615, none⟩ := by unfold RepresentableHrp; decide
example : (hrpFromMsat .bc ⟨250000000⟩).map Hrp.amount = .ok (some ⟨250000000⟩) := by decide +kernel
example : hrpFromMsat .bc ⟨2 ^ 64⟩ = .error .amountOverflow := by decide +kernel

/-! ## Whole invoices

`published` stands in for libsecp256k1 by answering with the published key and
signature, so these examples check everything except the curve arithmetic. -/

private def payee : ByteArray :=
  (Bitcoin.Hex.decode "03e7156ae33b0a208d0744199163177e909e80176e55d97a2f221ede0f934dd9ad").getD default

private def signature : ByteArray := (Bitcoin.Hex.decode
  ("8d3ce9e28357337f62da0162d9454df827f83cfe499aeb1c1db349d4d8112742" ++
    "5e434ca29929406c23bba1ae8ac6ca32880b38d4bf6ff874024cac34ba9625f101")).getD default

private def published : Curve where
  recover _ _ _ := some payee
  verify _ _ _ := false
  sign _ := some signature
  isValidPubkey _ := false

example : RepresentableField published (.description "coffee") := by
  unfold RepresentableField
  decide +kernel

example : ¬ RepresentableField published (.paymentHash ByteArray.empty) := by
  unfold RepresentableField
  decide +kernel

private def donation : String :=
    "lnbc1pvjluezsp5zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zygspp5qqqsyqcyq5rqwz" ++
    "qfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdpl2pkx2ctnv5sxxmmwwd5kgetjypeh2ursdae8g6twvus" ++
    "8g6rfwvs8qun0dfjkxaq9qrsgq357wnc5r2ueh7ck6q93dj32dlqnls087fxdwk8qakdyafkq3yap9us6v52" ++
    "vjjsrvywa6rt52cm9r9zqt8r2t7mlcwspyetp5h2tztugp9lfyql"

example : (match decode published donation with
    | .error _ => false
    | .ok inv => decide (inv.payeeKey = payee ∧ inv.timestamp = 1496314658 ∧
      some inv.signingHash = Bitcoin.Hex.decode
        "6daf4d488be41ce7cbb487cab1ef2975e5efcea879b20d421f0ef86b07cbb987" ∧
      (encode inv).toOption = some donation ∧
      (sign published inv.toParts).toOption = some donation ∧
      (sign { published with sign := fun _ => none } inv.toParts).toOption = none)) = true := by
  decide +kernel

private def refused : List (String × Error) := [
  ("pvjluezpp5qqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdpquwpc4curk03c9wlrswe" ++
    "78q4eyqc7d8d0xqzpuyk0sg5g70me25alkluzd2x62aysf2pyy8edtjeevuv4p2d5p76r4zkmneet7uvyakk" ++
    "y2zr4cusd45tftc9c5fh0nnqpnl2jfll544esqchsrny", .bech32 .missingSeparator),
  ("LNBC2500u1pvjluezpp5qqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdpquwpc4curk" ++
    "03c9wlrswe78q4eyqc7d8d0xqzpuyk0sg5g70me25alkluzd2x62aysf2pyy8edtjeevuv4p2d5p76r4zkmn" ++
    "eet7uvyakky2zr4cusd45tftc9c5fh0nnqpnl2jfll544esqchsrny", .bech32 .mixedCase),
  ("lnbc2500u1pvjluezpp5qqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdpquwpc4curk" ++
    "03c9wlrswe78q4eyqc7d8d0xqzpuyk0sg5g70me25alkluzd2x62aysf2pyy8edtjeevuv4p2d5p76r4zkmn" ++
    "eet7uvyakky2zr4cusd45tftc9c5fh0nnqpnl2jfll544esqchsrnt", .badChecksum),
  ("lnbc1pvjluezpp5qqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdpl2pkx2ctnv5sxxm" ++
    "mwwd5kgetjypeh2ursdae8g6na6hlh", .tooShortDataPart),
  ("lnbc2500x1pvjluezpp5qqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdq5xysxxatsy" ++
    "p3k7enxv4jsxqzpusp5zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zygs9qrsgqrrzc4cv" ++
    "fue4zp3hggxp47ag7xnrlr8vgcmkjxk3j5jqethnumgkpqp23z9jclu3v0a7e0aruz366e9wqdykw6dxhdzc" ++
    "jjhldxq0w6wgqcnu43j", .unknownSiPrefix),
  ("lnbc2500000001p1pvjluezpp5qqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdq5xys" ++
    "xxatsyp3k7enxv4jsxqzpusp5zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zygs9qrsgq0" ++
    "lzc236j96a95uv0m3umg28gclm5lqxtqqwk32uuk4k6673k6n5kfvx3d2h8s295fad45fdhmusm8sjudfhlf" ++
    "6dcsxmfvkeywmjdkxcp99202x", .impreciseAmount),
  ("lnbc25m1pvjluezdq5vdhkven9v5sxyetpdeessp5zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg" ++
    "3zyg3zygs9q5sqqqqqqqqqqqqqqqqsgqjy08jd52dtj25pefkh0enc54lxtjtr8wnum2msrq2d8uztp9vhhp" ++
    "ccq93ljpff0kkjgzkzcp2czlyenjphf6upazjlc8uxw7za0ynusqrfhg8u", .noPaymentHash)]

example : ∀ v ∈ refused, (decode published v.1).map (·.payeeKey) = .error v.2 := by decide +kernel

/-! ## LNURL -/

private def lnurlData : List Symbol :=
  Bitcoin.Bech32.convertbits8to5 "https://example.com/".toUTF8

example : Bitcoin.Bech32.decode 1023 (Bitcoin.Bech32.encode "lnurl" lnurlData .bech32) =
    .ok ("lnurl", lnurlData, .bech32) := by decide +kernel

example : decodeLnurl "lnurl1q" = .error (.bech32 .shortChecksum) := by decide +kernel
example : decodeLnurl "not_an_lnurl" = .error .wrongPrefix := by decide +kernel

end Lightning.Vectors
