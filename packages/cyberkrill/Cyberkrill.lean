/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Sha256
import Secp256k1
import Bitcoin
import Lightning
import FedimintInvite
import HttpRust
import Cyberkrill.Capabilities
import Cyberkrill.App
import Cyberkrill.CoreRpc
import Cyberkrill.MoveUtxosProofs
import Cyberkrill.FiatProofs
import Cyberkrill.FrozenkrillProofs
import Cyberkrill.InvoiceJsonProofs
import Cyberkrill.CoreRpcProofs
import Cyberkrill.DescriptorProofs
import Cyberkrill.TimeoutProofs
import Cyberkrill.DcaReportProofs
import Cyberkrill.GenerateInvoiceProofs
import Cyberkrill.ProofPin

/-! # Cyberkrill

Reusable app services and command execution. -/

namespace Cyberkrill

def version : String := "1.8.1"

end Cyberkrill
