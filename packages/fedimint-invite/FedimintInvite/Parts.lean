/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.Base32
import FedimintInvite.Consensus

/-! # Fedimint's list of parts, read strictly

Prefixed invites and both ecash formats are one list of numbered parts, each with its length. This
reader follows `fedimint-core`: every length is minimal, every part is used up and nothing follows
the last one. (`Consensus.lean` is laxer: it reads `fed1…` invites the way the Reference does.) -/

namespace FedimintInvite

/-- The longest prefixed invite or ecash text that is read, in bytes: over seven thousand notes. White
space counts, except at the ends of an invite, which are trimmed first. -/
def maxTextBytes : Nat := 2 ^ 20

/-- A BigSize in its shortest spelling. -/
def readMinimal (bytes : List UInt8) : Except PartError (Nat × List UInt8) :=
  match readBigSize bytes with
  | .error _ => .error .truncated
  | .ok (n, rest) =>
    if bytes.take (writeBigSize n).length = writeBigSize n then .ok (n, rest)
    else .error .nonMinimal

def takeBytes (n : Nat) (bytes : List UInt8) : Except PartError (List UInt8 × List UInt8) :=
  let (data, rest) := bytes.splitAt n
  if data.length = n then .ok (data, rest) else .error .truncated

structure RawPart where
  variant : Nat
  data : List UInt8
  deriving DecidableEq

def readRawPart (bytes : List UInt8) : Except PartError (RawPart × List UInt8) := do
  let (variant, rest) ← readMinimal bytes
  let (n, rest) ← readMinimal rest
  let (data, rest) ← takeBytes n rest
  return (⟨variant, data⟩, rest)

def readRawParts : Nat → List UInt8 → Array RawPart → Except PartError (List RawPart)
  | 0, bytes, acc => if bytes = [] then .ok acc.toList else .error .trailing
  | n + 1, bytes, acc =>
    match readRawPart bytes with
    | .error e => .error e
    | .ok (part, rest) => readRawParts n rest (acc.push part)

def parseParts (bytes : List UInt8) : Except PartError (List RawPart) := do
  let (n, rest) ← readMinimal bytes
  readRawParts n rest #[]

def writeRawPart (part : RawPart) : List UInt8 :=
  writeBigSize part.variant ++ writeBigSize part.data.length ++ part.data

/-- The wire format of a list of parts. -/
def writeParts (parts : List RawPart) : List UInt8 :=
  writeBigSize parts.length ++ parts.flatMap writeRawPart

/-- What the parts with this number hold, in wire order. -/
def dataOf (variant : Nat) (parts : List RawPart) : List (List UInt8) :=
  (parts.filter (·.variant = variant)).map (·.data)

def readText (bytes : List UInt8) : Except PartError (String × List UInt8) := do
  let (n, rest) ← readMinimal bytes
  let (data, rest) ← takeBytes n rest
  match String.fromUTF8? ⟨data.toArray⟩ with
  | none => .error .utf8
  | some text => .ok (text, rest)

def readPeer (bytes : List UInt8) : Except PartError (UInt16 × List UInt8) := do
  let (peer, rest) ← readMinimal bytes
  if peer < 65536 then .ok (UInt16.ofNat peer, rest) else .error .peer

def readGuardian (data : List UInt8) : Except PartError Guardian := do
  let (url, rest) ← readText data
  let (peer, rest) ← readPeer rest
  if rest = [] then .ok ⟨peer, url⟩ else .error .trailing

def readFederationId (data : List UInt8) : Except PartError String :=
  if data.length = 32 then .ok (Bitcoin.Hex.encode ⟨data.toArray⟩) else .error .length

def readSecret (data : List UInt8) : Except PartError String := do
  let (secret, rest) ← readText data
  if rest = [] then .ok secret else .error .trailing

/-- Fedimint uses the first federation ID and the first secret. Every part is checked, used or not. -/
def inviteOfParts (parts : List RawPart) : Except PartError Invite := do
  let guardians ← (dataOf 0 parts).mapM readGuardian
  let federations ← (dataOf 1 parts).mapM readFederationId
  let secrets ← (dataOf 2 parts).mapM readSecret
  match federations with
  | [] => .error .noFederation
  | federation :: _ =>
    if guardians = [] then .error .noGuardian
    else .ok ⟨federation, sortGuardians guardians, secrets.head?⟩

/-- An invite's parts as Fedimint writes them. -/
def inviteRawParts (inv : Invite) (federation : ByteArray) : List RawPart :=
  inv.guardians.map (fun g => ⟨0, guardianData g⟩) ++ [⟨1, federation.data.toList⟩] ++
    inv.apiSecret.toList.map (fun s => ⟨2, stringBytes s⟩)

/-- An invite in prefixed text, for the round trip. Commands write `fed1…` instead. -/
def encodePrefixedInvite (inv : Invite) (federation : ByteArray) : String :=
  Base32.encodePrefixed (writeParts (inviteRawParts inv federation))

end FedimintInvite
