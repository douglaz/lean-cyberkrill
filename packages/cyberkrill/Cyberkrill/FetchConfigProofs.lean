/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.FetchConfig

namespace Cyberkrill.FetchConfig
open Lean

private theorem peer_digits_bound {digits : List Char} {n : Nat}
    (h : peerDigits digits = some n) : n ≤ 65535 := by
  unfold peerDigits at h
  dsimp only at h
  split at h
  · cases h
  · cases hd : digits.mapM asciiDigit with
    | none => simp [hd, bind, Option.bind] at h
    | some values =>
      simp only [hd, bind, Option.bind] at h
      split at h
      · cases h
      · split at h
        · rename_i bound
          obtain rfl := Option.some.inj h
          exact bound
        · cases h

private theorem peer_bound {key : String} {n : Nat} (h : peer? key = some n) : n ≤ 65535 :=
  peer_digits_bound h

/-- An endpoint entry contributes exactly one bounded ID and the two strings present
in the object. Missing and mistyped fields fail the parse. -/
theorem peerUrl_spec (key : String) (value : Json) (peer : FedimintInvite.PeerUrl) :
    peerUrl key value = .ok peer ↔
      ∃ n url name, peer? key = some n ∧ n ≤ 65535 ∧
        string value "url" = some url ∧ string value "name" = some name ∧
        peer = ⟨UInt16.ofNat n, url, name⟩ := by
  unfold peerUrl
  cases h : peer? key with
  | none => simp
  | some n =>
    have bound := peer_bound h
    cases hu : string value "url" <;> cases hn : string value "name" <;>
      simp [bound, pure, Except.pure, eq_comm]

private theorem mapM_spec {α β ε : Type} (f : α → Except ε β) (xs : List α) (ys : List β) :
    xs.mapM f = .ok ys ↔ xs.map f = ys.map Except.ok := by
  induction xs generalizing ys with
  | nil => cases ys <;> simp [pure, Except.pure]
  | cons head tail ih =>
    cases ys with
    | nil => cases h : f head <;> cases t : tail.mapM f <;> simp [h, t, bind, Except.bind, pure, Except.pure]
    | cons first rest =>
      cases h : f head with
      | error e => simp [h, bind, Except.bind]
      | ok value =>
        cases t : tail.mapM f with
        | error e =>
          simp [h, t, bind, Except.bind, ← ih]
        | ok result =>
          simp [h, t, bind, Except.bind, pure, Except.pure, ← ih]

/-- The parsed endpoints correspond one-for-one to the JSON object's members. -/
theorem peerUrls_spec (endpoints : Json) (peers : List FedimintInvite.PeerUrl) :
    peerUrls endpoints = .ok peers ↔
      ∃ members, endpoints.getObj? = .ok members ∧
        members.toList.map (fun (key, value) => peerUrl key value) = peers.map Except.ok := by
  unfold peerUrls
  cases h : endpoints.getObj? <;> simp [mapM_spec]

/-- The configuration's stated ID, if present, must be the invite's string ID. -/
theorem statedId_spec (config : Json) (id : String) (stated : Bool) :
    statedId config id = .ok stated ↔
      (field config "federation_id" = none ∧ stated = false) ∨
      (field config "federation_id" = some (.str id) ∧ stated = true) := by
  unfold statedId
  cases h : field config "federation_id" with
  | none => simp [eq_comm]
  | some value =>
    cases value <;> simp [eq_comm]
    split <;> simp_all

/-- The configuration is unverified only when neither its stated nor its implied ID
can be compared to the invite. Both comparisons must match when available. -/
theorem validate_spec (config : Json) (id : String) (rpc unverified : Bool) :
    validate config id rpc = .ok unverified ↔
      ∃ endpoints,
        (field config "global").bind (field · "api_endpoints") = some endpoints ∧
        (field config "federation_id" = none ∨ field config "federation_id" = some (.str id)) ∧
        (derivesId rpc endpoints = true →
          ∃ peers, peerUrls endpoints = .ok peers ∧
            FedimintInvite.federationIdOf peers = some id ∧ unverified = false) ∧
        (unverified = true ↔ derivesId rpc endpoints = false ∧
          field config "federation_id" = none) := by
  unfold validate
  cases ends : (field config "global").bind (field · "api_endpoints") with
  | none => simp
  | some endpoints =>
    cases stated : statedId config id with
    | error e =>
      have absent : field config "federation_id" ≠ none := by
        intro h
        have := (statedId_spec config id false).2 (.inl ⟨h, rfl⟩)
        rw [stated] at this
        cases this
      have different : field config "federation_id" ≠ some (.str id) := by
        intro h
        have := (statedId_spec config id true).2 (.inr ⟨h, rfl⟩)
        rw [stated] at this
        cases this
      simp [absent, different, bind, Except.bind]
    | ok claimed =>
      have had := (statedId_spec config id claimed).mp stated
      cases derived : derivesId rpc endpoints with
      | false =>
        rcases had with ⟨h, rfl⟩ | ⟨h, rfl⟩ <;>
          cases unverified <;> simp [derived, h, bind, Except.bind, pure, Except.pure]
      | true =>
        have fieldValid : field config "federation_id" = none ∨
            field config "federation_id" = some (.str id) :=
          had.elim (fun h => .inl h.1) (fun h => .inr h.1)
        cases urls : peerUrls endpoints with
        | error err =>
          simp [derived, fieldValid, urls, bind, Except.bind]
        | ok peers =>
          cases implied : FedimintInvite.federationIdOf peers with
          | none => simp [derived, fieldValid, urls, implied, bind, Except.bind]
          | some value =>
            by_cases same : value = id
            · subst value
              cases unverified <;>
                simp [derived, fieldValid, urls, implied, bind, Except.bind, pure, Except.pure]
            · simp [derived, fieldValid, urls, implied, same, bind, Except.bind,
                throw, throwThe, MonadExceptOf.throw]

theorem derivesId_rpc (endpoints : Json) : derivesId true endpoints = true := rfl

theorem validate_missingEndpoints (config : Json) (id : String) (rpc : Bool)
    (h : (field config "global").bind (field · "api_endpoints") = none) :
    validate config id rpc = .error (.onchain "fmMissingApiEndpoints") := by
  unfold validate
  rw [h]
  rfl

theorem validate_refusedStated (config : Json) (id : String) (rpc : Bool) (stated : Json)
    (h : field config "federation_id" = some stated) (wrong : stated ≠ .str id) :
    (validate config id rpc).isOk = false := by
  cases ok : validate config id rpc with
  | error _ => rfl
  | ok unverified =>
    obtain ⟨_, _, statedValid, _, _⟩ := (validate_spec config id rpc unverified).mp ok
    rcases statedValid with absent | same
    · rw [h] at absent
      cases absent
    · exact (wrong (Option.some.inj (h.symm.trans same))).elim

theorem validate_refusedImplied (config endpoints : Json) (id : String) (rpc : Bool)
    (peers : List FedimintInvite.PeerUrl)
    (h : (field config "global").bind (field · "api_endpoints") = some endpoints)
    (derived : derivesId rpc endpoints = true) (urls : peerUrls endpoints = .ok peers)
    (mismatch : FedimintInvite.federationIdOf peers ≠ some id) :
    (validate config id rpc).isOk = false := by
  cases ok : validate config id rpc with
  | error _ => rfl
  | ok unverified =>
    obtain ⟨actual, known, _, implies, _⟩ := (validate_spec config id rpc unverified).mp ok
    obtain rfl := Option.some.inj (h.symm.trans known)
    obtain ⟨parsed, parsedOk, same, _⟩ := implies derived
    obtain rfl := Except.ok.inj (urls.symm.trans parsedOk)
    exact (mismatch same).elim

private theorem mergeEntries_perm (fuel : Nat) (left right : List FedimintInvite.PeerUrl) :
    (FedimintInvite.mergeEntries fuel left right).Perm (left ++ right) := by
  induction fuel generalizing left right with
  | zero => exact .refl _
  | succ fuel ih =>
    cases left with
    | nil => simp [FedimintInvite.mergeEntries]
    | cons a left =>
      cases right with
      | nil => simp [FedimintInvite.mergeEntries]
      | cons b right =>
        rw [FedimintInvite.mergeEntries]
        split
        · exact (ih left (b :: right)).cons a
        · exact ((ih (a :: left) right).cons b).trans List.perm_middle.symm

private theorem sortEntries_perm (fuel : Nat) (entries : List FedimintInvite.PeerUrl) :
    (FedimintInvite.sortEntries fuel entries).Perm entries := by
  induction fuel generalizing entries with
  | zero => exact .refl _
  | succ fuel ih =>
    rw [FedimintInvite.sortEntries]
    split
    · exact .refl _
    · rw [List.splitAt_eq]
      exact (mergeEntries_perm _ _ _).trans (((ih _).append (ih _)).trans
        (List.take_append_drop _ _ ▸ List.Perm.refl entries))

private theorem strictEndpoints (xs : List FedimintInvite.PeerUrl)
    (ordered : (xs.zip xs.tail).all (fun (a, b) => a.peerId.toNat < b.peerId.toNat) = true) :
    xs.Pairwise (fun a b => a.peerId.toNat < b.peerId.toNat) := by
  induction xs with
  | nil => exact .nil
  | cons a tail ih =>
    cases tail with
    | nil => simp
    | cons b rest =>
      simp only [List.tail_cons, List.zip_cons_cons, List.all_cons, Bool.and_eq_true,
        decide_eq_true_eq] at ordered
      have sorted := ih ordered.2
      refine .cons ?_ sorted
      intro item mem
      rcases List.mem_cons.mp mem with rfl | present
      · exact ordered.1
      · exact Nat.lt_trans ordered.1 (List.rel_of_pairwise_cons sorted present)

/-- The consensus endpoint map cannot name one peer twice, even if the JSON keys
are spelled differently. -/
theorem validate_duplicatePeers (config endpoints : Json) (id : String) (rpc : Bool)
    (peers : List FedimintInvite.PeerUrl)
    (h : (field config "global").bind (field · "api_endpoints") = some endpoints)
    (derived : derivesId rpc endpoints = true) (urls : peerUrls endpoints = .ok peers)
    (duplicates : ¬ (peers.map (·.peerId)).Nodup) :
    (validate config id rpc).isOk = false := by
  apply validate_refusedImplied config endpoints id rpc peers h derived urls
  unfold FedimintInvite.federationIdOf FedimintInvite.canonicalEndpoints
  dsimp only
  split
  · rename_i ordered
    have strict := strictEndpoints _ ordered
    have nodup : ((FedimintInvite.sortEntries peers.length peers).map (·.peerId)).Nodup := by
      rw [List.nodup_iff_pairwise_ne, List.pairwise_map]
      apply List.Pairwise.imp _ strict
      intro a b lt eq
      exact Nat.ne_of_lt lt (congrArg UInt16.toNat eq)
    exact (duplicates ((sortEntries_perm _ _).map (·.peerId) |>.nodup_iff.mp nodup)).elim
  · simp
private def entry : Json := Json.mkObj [("url", .str "wss://example.com"), ("name", .str "Guardian")]
private def config (entries : List (String × Json)) : Json :=
  Json.mkObj [("global", Json.mkObj [("api_endpoints", Json.mkObj entries)])]

example : (peerUrls (Json.mkObj [("1", entry)])).isOk = true := by decide +kernel
example : (peerUrls (Json.mkObj [("65536", entry)])).isOk = false := by decide +kernel
example : (peerUrls .null).isOk = false := by decide +kernel
example : (validate (config [("1", .str "wss://example.com")]) "invite" false).isOk = true := by
  decide +kernel
/-- The same endpoints and invite ID as the Published vector in FedimintInvite.Vectors. -/
private def publishedEndpoints : List (String × Json) := [
  ("0", Json.mkObj [("url", .str "wss://api.bitcoin-principles.com/"), ("name", .str "Guardian 1")]),
  ("1", Json.mkObj [("url", .str "wss://api.bitcoinprinciples.xyz/"), ("name", .str "Guardian 4")]),
  ("2", Json.mkObj [("url", .str "wss://api.bitcoinprinciples.net/"), ("name", .str "Guardian 3")]),
  ("3", Json.mkObj [("url", .str "wss://api.bitcoinprinciples.dev/"), ("name", .str "guardian 2")])]

set_option maxRecDepth 4096 in
example : (validate (config publishedEndpoints)
    "b21068c84f5b12ca4fdf93f3e443d3bd7c27e8642d0d52ea2e4dce6fdbbee9df" true).toOption = some false := by
  decide +kernel

set_option maxRecDepth 4096 in
example : validate (config (("01", Json.mkObj [
      ("url", .str "wss://api.bitcoinprinciples.xyz/"), ("name", .str "Guardian 4")]) ::
      publishedEndpoints))
    "b21068c84f5b12ca4fdf93f3e443d3bd7c27e8642d0d52ea2e4dce6fdbbee9df" true =
    .error (.onchain "fmInvalidPeerId") := rfl

theorem sameOrigin_iff (a b : String) :
    sameOrigin a b = true ↔ ∃ origin, origin? a = some origin ∧ origin? b = some origin := by
  unfold sameOrigin
  cases origin? a <;> simp [eq_comm]

/-- After a redirect the API secret is still there exactly when the next URL has the origin of the
last one. Once dropped it stays dropped, whatever the later hops are. -/
theorem redirected_authorization (req : HttpRust.Request) (status : Nat) (next : String) :
    (redirected req status next).headers.filter isAuthorization =
      if sameOrigin req.url next then req.headers.filter isAuthorization else #[] := by
  have referer (value : String) : isAuthorization ("Referer", value) = false := by
    simp only [isAuthorization]
    decide +kernel
  have kept (fields : Array (String × String)) (value : String) (down : Bool) :
      (if down then fields else fields.push ("Referer", value)).filter isAuthorization =
        fields.filter isAuthorization := by
    cases down <;> simp [referer]
  simp only [redirected]
  rw [kept, Array.filter_filter]
  cases same : sameOrigin req.url next with
  | true =>
    simp only [Bool.true_or, Bool.and_true, ↓reduceIte]
    refine congrArg (fun p => req.headers.filter p) (funext fun h => ?_)
    cases auth : isAuthorization h with
    | false => simp
    | true =>
      have name : h.1.toLower = "authorization" := by simpa [isAuthorization] using auth
      simp [name]
  | false =>
    simp only [Bool.false_or, Bool.false_eq_true, ↓reduceIte, Array.filter_eq_empty_iff]
    intro h _
    cases isAuthorization h <;> simp

private def asked : HttpRust.Request :=
  { url := "https://guardian.example/config", headers := #[authorization "key"] }

/-- What Fedimint's own client sends for the secret `key`, and what is left of it after a redirect
within the guardian's origin and to another one. -/
example : authorization "key" = ("Authorization", "Basic ZmVkaW1pbnQ6a2V5") := by decide +kernel
example : sameOrigin asked.url "https://GUARDIAN.example:443/v2/config" = true ∧
    sameOrigin "http://a:80/" "http://a/?q" = true := by decide +kernel
example : ∀ next ∈ ["http://guardian.example/config", "https://guardian.example:8443/config",
    "https://guardian.example.evil.example/", "https://evil.example/guardian.example",
    "https://guardian.example@evil.example/", "https://guardian%2eexample/", "https:///", ""],
    sameOrigin asked.url next = false := by decide +kernel
/-- A URL with no known origin matches nothing, not even itself. -/
example : sameOrigin "https://a b/" "https://a b/" = false := by decide +kernel

end Cyberkrill.FetchConfig
