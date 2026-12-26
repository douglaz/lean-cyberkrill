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

/-- A character a plain host may hold. -/
private def hostChar (c : Char) : Bool := c.isAlphanum || "-._".toList.contains c

private theorem hostChar_toLower (c : Char) : hostChar c.toLower = hostChar c := by
  have table : ∀ n : Fin 128, hostChar (Char.ofNat n).toLower = hostChar (Char.ofNat n) := by decide +kernel
  by_cases small : c.toNat < 128
  · simpa using table ⟨c.toNat, small⟩
  · have same : c.toLower = c := by
      unfold Char.toLower
      rw [dite_eq_right]
      intro ⟨_, high⟩
      have : c.val.toNat ≤ 90 := by simpa [UInt32.le_iff_toNat_le] using high
      exact small (Nat.lt_of_le_of_lt this (by decide))
    rw [same]

private theorem splitWhile (p : Char → Bool) (xs ys : List Char) (all : ∀ c ∈ xs, p c = true)
    (stop : ys = [] ∨ ∃ c tail, ys = c :: tail ∧ p c = false) :
    (xs ++ ys).takeWhile p = xs ∧ (xs ++ ys).dropWhile p = ys := by
  rw [List.takeWhile_append_of_pos all, List.dropWhile_append_of_pos all]
  rcases stop with rfl | ⟨c, tail, rfl, no⟩ <;> simp [*]

private theorem dropWhile_stop (p : Char → Bool) (xs : List Char) :
    xs.dropWhile p = [] ∨ ∃ c tail, xs.dropWhile p = c :: tail ∧ p c = false := by
  have := List.head?_dropWhile_not p xs
  cases h : xs.dropWhile p <;> simp_all

/-- What `origin?` makes of the text after the scheme. -/
private def after (secure : Bool) (rest : List Char) : Option (Bool × List Char × Nat) :=
  let authority := rest.takeWhile fun c => c != '/' && c != '?' && c != '#'
  let host := (authority.takeWhile (· != ':')).map Char.toLower
  let port := (authority.dropWhile (· != ':')).drop 1
  let number := if port.isEmpty then (if secure then 443 else 80)
    else port.foldl (fun n c => n * 10 + (c.toNat - 48)) 0
  if host.isEmpty || !host.all (fun c => c.isAlphanum || "-._".toList.contains c) ||
      !port.all Char.isDigit || 65535 < number then none
  else some (secure, host, number)

private theorem origin?_after (url : String) : origin? url =
    if url.toList.take 8 = "https://".toList then after true (url.toList.drop 8)
    else if url.toList.take 7 = "http://".toList then after false (url.toList.drop 7) else none := by
  unfold origin?
  dsimp only
  by_cases https : url.toList.take 8 = "https://".toList
  · rw [ite_eq_left https, ite_eq_left https]; rfl
  · rw [ite_eq_right https, ite_eq_right https]
    by_cases http : url.toList.take 7 = "http://".toList
    · rw [ite_eq_left http, ite_eq_left http]; rfl
    · rw [ite_eq_right http, ite_eq_right http]; rfl

private theorem scheme (url : String) (secure : Bool) (value : List Char × Nat) :
    origin? url = some (secure, value) ↔ ∃ rest, url.toList =
      (if secure then "https://" else "http://").toList ++ rest ∧ after secure rest = some (secure, value) := by
  have secureOf (b : Bool) (rest) (o) (h : after b rest = some o) : o.1 = b := by
    unfold after at h
    dsimp only at h
    rw [Option.ite_none_left_eq_some] at h
    cases h.2; rfl
  rw [origin?_after]
  constructor
  · intro h
    split at h
    · rename_i https
      have := secureOf _ _ _ h
      simp only at this
      subst this
      exact ⟨_, by rw [ite_eq_left rfl, ← https, List.take_append_drop], h⟩
    · split at h
      · rename_i http
        have := secureOf _ _ _ h
        simp only at this
        subst this
        exact ⟨_, by rw [ite_eq_right (by decide), ← http, List.take_append_drop], h⟩
      · cases h
  · intro ⟨rest, eq, h⟩
    rw [eq]
    cases secure <;> simpa using h

/-- What `origin?` reads: `http://` or `https://`, a host of letters, digits, `-`, `.` and `_`, an
optional port in decimal, and then the end, `/`, `?` or `#`. The host is given in lower case, and a
missing port is 443 or 80. Every other URL has no known origin: another scheme, user info, an IPv6
address, a percent escape, an empty host or a port over 65535. This is about the text alone. It does
not say where the HTTP client connects. -/
theorem origin?_eq_some_iff (url : String) (secure : Bool) (host : List Char) (port : Nat) :
    origin? url = some (secure, host, port) ↔ ∃ name colon digits rest : List Char,
      url.toList = (if secure then "https://" else "http://").toList ++ (name ++ colon ++ digits ++ rest) ∧
      name ≠ [] ∧ (∀ c ∈ name, c.isAlphanum = true ∨ c ∈ ['-', '.', '_']) ∧
      (colon = [':'] ∨ colon = [] ∧ digits = []) ∧ (∀ c ∈ digits, c.isDigit = true) ∧
      (rest = [] ∨ ∃ c tail, rest = c :: tail ∧ c ∈ ['/', '?', '#']) ∧
      host = name.map Char.toLower ∧
      port = (if digits = [] then (if secure then 443 else 80) else Nat.ofDigitChars 10 digits 0) ∧
      port ≤ 65535 := by
  have value (digits : List Char) : digits.foldl (fun n c => n * 10 + (c.toNat - 48)) 0 =
      Nat.ofDigitChars 10 digits 0 := by
    simp only [Nat.ofDigitChars, Nat.mul_comm]; rfl
  have plain (name : List Char) : (name.map Char.toLower).all (fun c => c.isAlphanum || "-._".toList.contains c) =
      true ↔ ∀ c ∈ name, c.isAlphanum = true ∨ c ∈ ['-', '.', '_'] := by
    have := hostChar_toLower
    unfold hostChar at this
    simp only [List.all_map, List.all_eq_true, Function.comp, this]
    simp
  rw [scheme]
  constructor
  · intro ⟨text, eq, h⟩
    unfold after at h
    dsimp only at h
    rw [Option.ite_none_left_eq_some] at h
    obtain ⟨good, h⟩ := h
    simp only [Bool.or_eq_true, Bool.not_eq_true', not_or, Bool.not_eq_false, plain, decide_eq_true_eq,
      Nat.not_lt] at good
    obtain ⟨⟨⟨filled, name⟩, digits⟩, bound⟩ := good
    simp only [Option.some.injEq, Prod.mk.injEq, true_and] at h
    let ends : Char → Bool := fun c => c != '/' && c != '?' && c != '#'
    let authority := text.takeWhile ends
    let tail := authority.dropWhile (· != ':')
    refine ⟨authority.takeWhile (· != ':'), tail.take 1, tail.drop 1, text.dropWhile ends, ?_, ?_, name, ?_, ?_,
      ?_, h.1.symm, ?_, h.2 ▸ bound⟩
    · rw [eq, List.append_assoc (authority.takeWhile _), List.take_append_drop,
        List.takeWhile_append_dropWhile, List.takeWhile_append_dropWhile]
    · intro none; simp [authority, ends, none] at filled
    · rcases dropWhile_stop (· != ':') authority with none | ⟨c, rest, eq, colon⟩
      · exact .inr (by simp [tail, none])
      · exact .inl (by simp only [tail, eq]; simpa using colon)
    · simpa using digits
    · rcases dropWhile_stop ends text with none | ⟨c, rest, eq, stop⟩
      · exact .inl none
      · refine .inr ⟨c, rest, eq, ?_⟩
        simp only [ends] at stop
        simp only [List.mem_cons, List.not_mem_nil, or_false]
        grind
    · rw [← h.2, ← value]
      simp only [List.isEmpty_iff]
      rfl
  · intro ⟨name, colon, digits, rest, eq, filled, names, colons, numbers, stop, hosts, ports, bound⟩
    refine ⟨_, eq, ?_⟩
    have signs : ∀ d ∈ [':', '/', '?', '#'],
        ¬(d.isAlphanum = true ∨ d ∈ ['-', '.', '_']) ∧ ¬d.isDigit = true := by decide
    have other (c : Char) (h : ∀ d ∈ [':', '/', '?', '#'], c ≠ d) :
        (c != ':') = true ∧ (c != '/' && c != '?' && c != '#') = true := by simpa [and_assoc] using h
    have inName : ∀ c ∈ name, (c != ':') = true ∧ (c != '/' && c != '?' && c != '#') = true :=
      fun c mem => other c fun d sign same => (signs d sign).1 (same ▸ names c mem)
    have inDigits : ∀ c ∈ digits, (c != '/' && c != '?' && c != '#') = true :=
      fun c mem => (other c fun d sign same => (signs d sign).2 (same ▸ numbers c mem)).2
    have authority : (name ++ colon ++ digits ++ rest).takeWhile (fun c => c != '/' && c != '?' && c != '#') =
        name ++ (colon ++ digits) := by
      rw [← List.append_assoc]
      refine (splitWhile _ _ _ ?_ ?_).1
      · intro c mem
        simp only [List.mem_append] at mem
        rcases mem with (mem | mem) | mem
        · exact (inName c mem).2
        · rcases colons with rfl | ⟨rfl, _⟩
          · cases List.mem_singleton.mp mem; decide
          · cases mem
        · exact inDigits c mem
      · rcases stop with rfl | ⟨c, tail, rfl, mem⟩
        · exact .inl rfl
        · exact .inr ⟨c, tail, rfl, by revert mem; simp; rintro (rfl | rfl | rfl) <;> decide⟩
    have parts := splitWhile (· != ':') name (colon ++ digits) (fun c mem => (inName c mem).1) (by
      rcases colons with rfl | ⟨rfl, rfl⟩
      · exact .inr ⟨':', digits, rfl, by decide⟩
      · exact .inl rfl)
    have port' : (colon ++ digits).drop 1 = digits := by
      rcases colons with rfl | ⟨rfl, rfl⟩ <;> rfl
    unfold after
    simp only [authority, parts.1, parts.2, port', value, List.isEmpty_iff, ← ports]
    rw [ite_eq_right]
    · rw [hosts]
    · simp only [Bool.or_eq_true, Bool.not_eq_true', not_or, Bool.not_eq_false, plain, decide_eq_true_eq,
        Nat.not_lt]
      exact ⟨⟨⟨by simpa using filled, names⟩, by simpa using numbers⟩, bound⟩

theorem sameOrigin_iff (a b : String) :
    sameOrigin a b = true ↔ ∃ origin, origin? a = some origin ∧ origin? b = some origin := by
  unfold sameOrigin
  cases origin? a <;> simp [eq_comm]

/-- The first requests to a guardian. With the invite's API secret, one is sent exactly when its URL has
the origin of the guardian's address with only the scheme replaced, both as `origin?` reads them. It
does not say that `guardianUrl` and `normalizeUrl` keep what the address means, nor where the HTTP client
connects. Without a secret nothing more is asked of the URL. -/
theorem requestUrl_ok_iff (guardian url sent : String) (withSecret : Bool) :
    requestUrl guardian withSecret url = .ok sent ↔
      (∃ whole, Lightning.Lnurl.normalizeUrl url = .ok whole ∧ sent = (whole.splitOn "#").headD "") ∧
      (withSecret = true → ∃ own origin, Lightning.Lnurl.normalizeUrl (guardianUrl guardian) = .ok own ∧
        origin? own = some origin ∧ origin? sent = some origin) := by
  have none : origin? "" = none := by decide +kernel
  unfold requestUrl
  cases Lightning.Lnurl.normalizeUrl url with
  | error e => simp [bind, Except.bind]
  | ok whole =>
    simp only [bind, Except.bind, Except.ok.injEq, exists_eq_left']
    cases withSecret with
    | false => simp [pure, Except.pure, eq_comm]
    | true =>
      cases same : sameOrigin ((Lightning.Lnurl.normalizeUrl (guardianUrl guardian)).toOption.getD "")
          ((whole.splitOn "#").headD "") with
      | false =>
        simp only [Bool.not_false, Bool.and_self, ↓reduceIte, throw, throwThe, MonadExceptOf.throw]
        simp only [reduceCtorEq, false_iff, not_and, forall_const]
        intro eq ⟨own, origin, named, first, second⟩
        have := (sameOrigin_iff _ _).mpr ⟨origin, first, eq ▸ second⟩
        rw [named] at same
        exact Bool.noConfusion (same.symm.trans this)
      | true =>
        simp only [Bool.not_true, Bool.and_false, Bool.false_eq_true, ↓reduceIte, pure, Except.pure,
          Except.ok.injEq, forall_const]
        constructor
        · intro eq
          subst eq
          obtain ⟨origin, first, second⟩ := (sameOrigin_iff _ _).mp same
          cases named : Lightning.Lnurl.normalizeUrl (guardianUrl guardian) with
          | error e => simp [named, Except.toOption, none] at first
          | ok own => exact ⟨rfl, own, origin, rfl, by simpa [named, Except.toOption] using first, second⟩
        · intro h; exact h.1.symm

/-- A redirect keeps the request's `Authorization` headers when the next URL has the origin of the last
one, and drops them otherwise. It never adds one: after a hop that dropped the header, a hop within one
origin has none to keep. -/
theorem redirected_authorization (withSecret : Bool) (req : HttpRust.Request) (status : Nat) (next : String) :
    (redirected withSecret req status next).headers.filter isAuthorization =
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

/-- When the first request carried the API secret, no redirect sends a `Referer`. -/
theorem redirected_referer (req : HttpRust.Request) (status : Nat) (next : String) :
    (redirected true req status next).headers.filter (·.1.toLower == "referer") = #[] := by
  simp only [redirected, Bool.true_or, ↓reduceIte, Array.filter_filter, Array.filter_eq_empty_iff]
  intro h _
  cases same : h.1.toLower == "referer" <;> simp_all

/-- Case and the default port do not change an origin. -/
example : origin? "https://Guardian.example:8443/config" = some (true, "guardian.example".toList, 8443) ∧
    origin? "http://10.0.0.1:/?q" = some (false, "10.0.0.1".toList, 80) ∧
    origin? "http://a:065535" = some (false, ['a'], 65535) := by decide +kernel
/-- URLs with no known origin. -/
example : ∀ url ∈ ["wss://guardian.example/", "HTTPS://guardian.example/", "https://", "https://:443/",
    "https://key@guardian.example/", "https://[::1]/", "https://guardian.example:4x/",
    "https://guardian.example:65536/"], origin? url = none := by
  decide +kernel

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
