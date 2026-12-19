/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.Consensus
import Sha256

/-! # The federation ID a configuration implies

Fedimint derives a federation's ID from its configuration: the SHA-256 of the consensus encoding
of `api_endpoints`, a `BTreeMap<PeerId, PeerUrl>` where `PeerUrl` holds a guardian's API URL and
name. An invite carries that ID, so recomputing it binds the returned `api_endpoints` to the
invite (other configuration fields, such as `modules`, are not covered by that hash). -/

namespace FedimintInvite

/-- One entry of `api_endpoints`: a guardian's peer id, API URL and name. -/
structure PeerUrl where
  peerId : UInt16
  url : String
  name : String
  deriving Repr, DecidableEq, BEq

/-- One map entry in consensus encoding: the peer id, then the URL and the name as strings. -/
def peerUrlBytes (entry : PeerUrl) : List UInt8 :=
  writeBigSize entry.peerId.toNat ++ stringBytes entry.url ++ stringBytes entry.name

/-- The map in consensus encoding: the number of entries, then each entry. A `BTreeMap` writes
its entries in ascending key order; `canonicalEndpoints` puts them in that order. -/
def apiEndpointsBytes (entries : List PeerUrl) : List UInt8 :=
  writeBigSize entries.length ++ entries.flatMap peerUrlBytes

/-- Merge two lists in ascending peer order, taking from the left on equal peers. `fuel` bounds
the steps, so that the kernel evaluates it; the combined length is enough. -/
def mergeEntries : Nat → List PeerUrl → List PeerUrl → List PeerUrl
  | 0, left, right => left ++ right
  | _ + 1, [], right => right
  | _ + 1, left, [] => left
  | fuel + 1, a :: left, b :: right =>
    if a.peerId.toNat ≤ b.peerId.toNat then a :: mergeEntries fuel left (b :: right)
    else b :: mergeEntries fuel (a :: left) right

/-- Merge sort by peer id, with `fuel` bounding the depth; the length is enough. The kernel
evaluates it, and a reply with thousands of entries costs `n log n` steps, not `n²`. -/
def sortEntries : Nat → List PeerUrl → List PeerUrl
  | 0, entries => entries
  | fuel + 1, entries =>
    if entries.length ≤ 1 then entries
    else
      let (left, right) := entries.splitAt (entries.length / 2)
      mergeEntries entries.length (sortEntries fuel left) (sortEntries fuel right)

/-- The entries in ascending peer order, or `none` when two share a peer id: a map holds one
entry for each key. -/
def canonicalEndpoints (entries : List PeerUrl) : Option (List PeerUrl) :=
  let sorted := sortEntries entries.length entries
  if (sorted.zip sorted.tail).all (fun (a, b) => a.peerId.toNat < b.peerId.toNat) then some sorted
  else none

/-- The federation ID the entries imply, in lower-case hex as an invite carries it, or `none`
when two entries share a peer id. -/
def federationIdOf (entries : List PeerUrl) : Option String :=
  (canonicalEndpoints entries).map fun sorted =>
    Bitcoin.Hex.encode (Sha256.hash ⟨(apiEndpointsBytes sorted).toArray⟩)

end FedimintInvite
