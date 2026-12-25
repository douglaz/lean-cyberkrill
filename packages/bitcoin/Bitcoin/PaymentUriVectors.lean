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
example : (decode "bitcoin:?sp=p&req-pop=HTTPS%3a%2f%2fexample.test").map Payment.callback =
    .ok (some ⟨"HTTPS://example.test", true, true⟩) := by decide +kernel

-- BIP 321 Appendix, Examples: https://github.com/bitcoin/bips/blob/130b8e0fa7f30fa45532f080b87b8db27a79e46e/bip-0321.mediawiki
-- Matt Corallo, BSD-2-Clause. The example URI was extracted and reformatted.
example : (decode "bitcoin:?lightning=lnbc420bogusinvoice&pop=callbackuri%3abody%3fpop=").map
    Payment.callback = .ok (some ⟨"callbackuri:body?pop=", false, false⟩) := by decide +kernel

end Bitcoin.PaymentUri
