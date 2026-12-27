/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Cyberkrill

/-- The branches of multipath descriptors, and the refusals, which every command gives before it asks
Core anything. -/
def descriptorBranches : IO Unit := do
  let expanded : List (String × Array String) := [
    ("wpkh(k/0/*)#checksum", #["wpkh(k/0/*)#checksum"]),
    ("wpkh(k/<0;1>/*)#checksum", #["wpkh(k/0/*)", "wpkh(k/1/*)"]),
    ("wpkh(k/<0;1>)", #["wpkh(k/0)", "wpkh(k/1)"]),
    ("tr(k/<10;2h;3'>/*)", #["tr(k/10/*)", "tr(k/2h/*)", "tr(k/3'/*)"]),
    ("wsh(sortedmulti(2,A/<0;1>/*,B/<0;1>/*))", #["wsh(sortedmulti(2,A/0/*,B/0/*))", "wsh(sortedmulti(2,A/1/*,B/1/*))"]),
    ("wsh(sortedmulti(2,A/<0;1>/*,B/<2;3>/*,C/7/*))",
      #["wsh(sortedmulti(2,A/0/*,B/2/*,C/7/*))", "wsh(sortedmulti(2,A/1/*,B/3/*,C/7/*))"])]
  for (descriptor, expected) in expanded do
    check s!"branches of {descriptor}" ((Descriptor.branches descriptor).toOption == some expected)
  let refused : List (String × Descriptor.Error) := [
    ("wsh(multi(2,A/<0;1>/*,B/<0;1;2>/*))", .lengths), ("wpkh(k/<0>/*)", .selector),
    ("wpkh(k/<>/*)", .selector), ("wpkh(k/<0;>/*)", .selector), ("wpkh(k/<0;x>/*)", .selector),
    ("wpkh(k/<0;h>/*)", .selector), ("wpkh(k/<0;1/*)", .selector), ("wpkh(k/0;1>/*)", .selector),
    ("wpkh(k/<0;<1;2>>/*)", .selector)]
  let unreachable : CoreRpc.Client := { url := "http://127.0.0.1:1" }
  for (descriptor, reason) in refused do
    check s!"no branches of {descriptor}" (match Descriptor.branches descriptor with
      | .error e => e == reason | .ok _ => false)
    let services := { productionServices with coreClient := fun _ => pure unreachable
                                              dca := { client := fun _ => pure unreachable } }
    for args in [["onchain-list-utxos", "--descriptor", descriptor],
        ["onchain-move-utxos", "--inputs", descriptor, "--destination", "unused", "--fee", "1sat"],
        ["onchain-create-psbt", "--inputs", descriptor, "--outputs", "unused:1sat"],
        ["onchain-dca-report", "--rpc-user", "u", "--rpc-password", "p", "--descriptor", descriptor]] do
      let (status, out, err) ← runCase services args
      check s!"{args} refused: {err}" (status == 1 && out.isEmpty && err == reason.message ++ "\n")
  counted "descriptor branches and refusals" (expanded.length + refused.length) 15

end CyberkrillTests
