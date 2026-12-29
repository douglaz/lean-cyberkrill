/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Helpers
import CyberkrillTests.Capabilities
import CyberkrillTests.Mnemonic
import CyberkrillTests.Output
import CyberkrillTests.PrivateOutput
import CyberkrillTests.Offline
import CyberkrillTests.JsonText
import CyberkrillTests.Rpc
import CyberkrillTests.Descriptor
import CyberkrillTests.ListUtxos
import CyberkrillTests.PsbtCommands
import CyberkrillTests.MoveUtxos
import CyberkrillTests.Signer
import CyberkrillTests.CheckSigned
import CyberkrillTests.PriceFeed
import CyberkrillTests.GenerateInvoice
import CyberkrillTests.FetchConfig
import CyberkrillTests.KeySource
import CyberkrillTests.PaymentLinks
import CyberkrillTests.Ecash
import CyberkrillTests.Timeouts
import CyberkrillTests.DcaReport
import CyberkrillTests.Augur

open CyberkrillTests

private def supervisedTimeoutTransfers : IO Unit := do
  let child ← IO.Process.output {
    cmd := "timeout", args := #["--kill-after=2s", "30s", (← IO.appPath).toString,
      "--timeout-transfers"] }
  IO.print child.stdout
  IO.eprint child.stderr
  check s!"deadline transfers exited with {child.exitCode} (30s outer limit)" (child.exitCode == 0)

def main (args : List String) : IO UInt32 := do
  try
    match args with
    | ["--write-cache", dir] =>
      Cyberkrill.DcaReport.writeCache dir "usd" "2024-01-01" 42 IO.eprint
    | ["--private-output", path] => return ← privateOutputChild path
    | ["--ordinary-output", path] => return ← ordinaryOutputChild path
    | "--command" :: args => return ← Cyberkrill.runWith Cyberkrill.version Cyberkrill.productionServices args
    | ["--ordinary-output-tests"] =>
      ordinaryOutputFiles
      secretOutputFiles
      outputRequestFailures
      outputIsInput
      generateInvoiceOrdering
    | ["--check-signed-tests"] =>
      checkSignedPublished
      checkSignedChanges
      checkSignedTypes
      checkSignedInputs
    | ["--encode-invoice-tests"] =>
      encodeInvoiceKeySources
      encodeInvoiceFields
    | ["--timeout-transfers"] => timeoutTransfers
    | [] =>
      helpers
      capabilities
      mnemonicVectors
      mnemonicErrors
      wordCountRejections
      outputBoundaries
      ordinaryOutputFiles
      secretOutputFiles
      outputRequestFailures
      outputIsInput
      privateOutput
      offlineBoundaries
      jsonLimits
      jsonTextAgreement
      frozenkrillExport
      rpcPure
      rpcErrorMessages
      descriptorBranches
      listBoundaries
      psbtBoundaries
      moveBoundaries
      signerDecode
      signerNode
      signerHashTypes
      signerMove
      checkSignedPublished
      checkSignedChanges
      checkSignedTypes
      checkSignedInputs
      fiatBoundaries
      generateInvoiceOrdering
      generateInvoiceVerified
      generateInvoiceComment
      generateInvoiceSecure
      fetchConfigOrdering
      fetchConfigFederationId
      fetchConfigSecret
      encodeInvoiceKeySources
      encodeInvoiceFields
      offerReport
      paymentLinkReport
      paymentLinkNetworks
      ecash
      timeoutDefaults
      timeoutPropagation
      supervisedTimeoutTransfers
      dcaFigures
      dcaCache
      dcaLookups
      dcaCommand
      augurQuotes
      augurLimits
      augurArguments
    | _ => throw (IO.userError "usage: CyberkrillTests")
    return 0
  catch e =>
    (← IO.getStderr).putStrLn e.toString
    return 1
