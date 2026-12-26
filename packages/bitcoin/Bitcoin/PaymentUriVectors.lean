/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.PaymentUri
import Bitcoin.DecideExcept

open scoped Bitcoin.DecideExcept

namespace Bitcoin.PaymentUri

set_option maxRecDepth 4096

example : parseAmount "0.0000000100" = some 1 := by decide +kernel
example : parseAmount "0.000000001" = none := by decide +kernel
example : parseAmount "21000000" = some 2100000000000000 := by decide +kernel
example : parseAmount "21000000.00000001" = none := by decide +kernel

example : (decode "BITCOIN:?sp=p&AMOUNT=20.3&label=A+B&tag=a&tag=b").map
    (fun p => (p.amountSats, p.label, p.unknown.map Parameter.value)) =
    .ok (some 2030000000, some "A+B", [some "a", some "b"]) := by decide +kernel

example : decode "bitcoin:?sp=p&r%65Q-p=no" = .error "unknown required key req-p" := by decide +kernel
example : decode "bitcoin:?sp=p&req-%1B%5Bx=y" =
    .error "unknown required key 0x7265712d1b5b78" := by decide +kernel

example : decode "bitcoin:?sp=p&label=%C0%AF" = .error "invalid percent encoding for label" := by decide +kernel
example : decode "bitcoin:?sp=p&amount=1&AmOuNt=1" = .error "repeated amount" := by decide +kernel
example : decode "bitcoin:?sp=p&label=a&LABEL=a" = .error "repeated label" := by decide +kernel
example : decode "bitcoin:?sp=p&message=a&message=a" = .error "repeated message" := by decide +kernel
example : decode "bitcoin:?sp=p&pop=a%3a&req-pop=a%3a" = .error "repeated req-pop" := by decide +kernel
example : decode "bitcoin:?label=a&tag=b" = .error "no payment instruction" := by decide +kernel
example : [("lightning:?sp=p", "expected bitcoin: URI"), ("bitcoin:?sp", "missing value for sp"),
    ("bitcoin:?sp=", "empty payment instruction for sp"), ("bitcoin:?sp=p&=x", "invalid query key"),
    ("bitcoin:?sp=p&a b=x", "invalid query key"), ("bitcoin:?sp=p&a%4=x", "invalid percent encoding in query key"),
    ("bitcoin:?sp=p&a=b c", "invalid query value for a"), ("bitcoin:?sp=p&a=b=", "invalid query value for a"),
    ("bitcoin:?sp=p&pop=a=b", "invalid query value for pop")].all
    (fun (uri, error) => decode uri = .error error) = true := by decide +kernel
-- BIP 350 Published addresses, also in `Bitcoin.AddressVectors`. The BIP 321 examples carry invalid
-- checksums, so only a real address shows that the key's network is checked.
example : decode "bitcoin:?bc=tb1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3q0sl5k7" =
    .error "invalid segwit address for bc" := by decide +kernel
example : (decode "bitcoin:?tb=tb1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3q0sl5k7").isOk =
    true := by decide +kernel

-- A segwit key may repeat, unlike `amount` or `label`. The addresses are BIP 173's testnet examples.
example : (decode ("bitcoin:?tb=tb1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3q0sl5k7&" ++
    "tb=tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx")).map (·.instructions.length) = .ok 2 := by
  decide +kernel

example : (["%20https%3a//x", "%09ht%0Atps%3a//x", "x-https%3a//x", "https"].map fun value =>
    (decode ("bitcoin:?sp=p&pop=" ++ value)).map (·.callback.map (·.forbiddenScheme))) =
    [.ok (some true), .ok (some true), .ok (some false), .ok (some false)] := by decide +kernel

example : (["data", "DATA", "blob", "filesystem", "about", "view-source", "ftp", "dat", "wallet"].map fun scheme =>
    (decode ("bitcoin:?sp=p&pop=" ++ scheme ++ "%3ax")).map (·.callback.map (·.forbiddenScheme))) =
    List.replicate 7 (.ok (some true)) ++ List.replicate 2 (.ok (some false)) := by decide +kernel

example : (decode "bitcoin:?sp=p&req-pop=HTTPS%3a%2f%2fexample.test").map Payment.callback =
    .ok (some ⟨"HTTPS://example.test", true, true⟩) := by decide +kernel

-- BIP 321 Appendix, Examples: https://github.com/bitcoin/bips/blob/130b8e0fa7f30fa45532f080b87b8db27a79e46e/bip-0321.mediawiki
-- Matt Corallo, BSD-2-Clause, see LICENSE-bips. The example URI was extracted and reformatted.
example : (decode "bitcoin:?lightning=lnbc420bogusinvoice&pop=callbackuri%3abody%3fpop=").map
    Payment.callback = .ok (some ⟨"callbackuri:body?pop=", false, false⟩) := by decide +kernel

end Bitcoin.PaymentUri
