/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.Consensus
import Sha256

/-! # The federation ID a configuration implies

Fedimint derives a federation's ID from its configuration: the SHA-256 of the consensus encoding
of `api_endpoints`, a `BTreeMap<PeerId, PeerUrl>` where `PeerUrl` holds a guardian's API URL and
name. An invite carries that ID, so recomputing it from a configuration ties the configuration
to the invite. -/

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

/-- Insert an entry before the first entry with a peer id not below its own. -/
def insertEntry (entry : PeerUrl) : List PeerUrl → List PeerUrl
  | [] => [entry]
  | next :: rest =>
    if entry.peerId.toNat ≤ next.peerId.toNat then entry :: next :: rest
    else next :: insertEntry entry rest

/-- The entries in ascending peer order, or `none` when two share a peer id: a map holds one
entry for each key. An insertion sort, which the kernel evaluates; a federation has a few
dozen guardians at most. -/
def canonicalEndpoints (entries : List PeerUrl) : Option (List PeerUrl) :=
  let sorted := entries.foldr insertEntry []
  if (sorted.zip sorted.tail).all (fun (a, b) => a.peerId.toNat < b.peerId.toNat) then some sorted
  else none

/-- The federation ID the entries imply, in lower-case hex as an invite carries it, or `none`
when two entries share a peer id. -/
def federationIdOf (entries : List PeerUrl) : Option String :=
  (canonicalEndpoints entries).map fun sorted =>
    Bitcoin.Hex.encode (Sha256.hash ⟨(apiEndpointsBytes sorted).toArray⟩)

end FedimintInvite
