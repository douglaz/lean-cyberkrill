/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/

namespace FedimintInvite

/-- Why an invite's payload or ecash was refused. Each one names a rule and carries nothing from the
input, because the input can be money. -/
inductive PartError where
  | tooLong
  | encoding
  | truncated
  | nonMinimal
  | trailing
  | utf8
  | length
  | peer
  | noFederation
  | noGuardian
  | secret
  | federationMismatch
  | noNotes
  | denominationOrder
  | denominationRange
  | spendKey
  | amountRange
  deriving Repr, DecidableEq

def PartError.message : PartError → String
  | .tooLong => "the text is longer than 1048576 bytes"
  | .encoding => "the text is not in a format Fedimint uses"
  | .truncated => "the data ends too early"
  | .nonMinimal => "a number is written in more bytes than it needs"
  | .trailing => "there is data left over"
  | .utf8 => "a text field is not UTF-8"
  | .length => "a field has the wrong length"
  | .peer => "a guardian's peer id is above 65535"
  | .noFederation => "it does not say which federation it belongs to"
  | .noGuardian => "its invite has no guardian address"
  | .secret => "its API secret is not in Fedimint's format; cyberkrill 1.1 and earlier wrote it " ++
      "differently, and such an invite has to be written again"
  | .federationMismatch => "it names two different federations"
  | .noNotes => "it holds no notes"
  | .denominationOrder => "the denominations are not in increasing order"
  | .denominationRange => "a note is worth more than 64 bits can hold"
  | .spendKey => "a note's spend key is not a valid secret key"
  | .amountRange => "the notes add up to more than 64 bits can hold"

end FedimintInvite
