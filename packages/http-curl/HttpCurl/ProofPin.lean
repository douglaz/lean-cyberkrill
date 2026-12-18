/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import HttpCurl.FinalHeadersProofs

/-! # Statement pins

Each `rfl` fixes the exact elaborated statement of a headline theorem, so an edit that weakens,
strengthens or redirects it fails the build. The definitions the statements rest on are pinned
too. -/

namespace HttpCurl
open FinalHeaders

example : @parseFinalHeaders = fun headerText =>
    ((fields headerText.toList).map fun (name, value) =>
      (String.ofList name, String.ofList value)).toArray := rfl

example : @fields = fun text => scan .status [] (lines [] [] text) := rfl

example : @interim = fun code => 100 ≤ code && code < 200 && code != 101 := rfl

example : @LineEnding = fun eol => eol = ['\r', '\n'] ∨ eol = ['\n'] := rfl

example : @Line = fun line => line ≠ [] ∧ '\n' ∉ line ∧ '\r' ∉ line := rfl

example : @head = fun eol lines => lines.flatMap (· ++ eol) ++ eol := rfl

example : (crlf [] = []) ∧ (∀ rest, crlf ('\n' :: rest) = '\r' :: '\n' :: crlf rest) ∧
    (∀ c rest, c ≠ '\n' → crlf (c :: rest) = c :: crlf rest) :=
  ⟨rfl, fun _ => rfl, fun _ _ other => by simp [crlf, other]⟩

example : type_of% @parseFinalHeaders_crlf = (∀ text : List Char, '\r' ∉ text →
    parseFinalHeaders (String.ofList (crlf text)) = parseFinalHeaders (String.ofList text)) := rfl

example : type_of% @parseFinalHeaders_interim = (∀ {eol : List Char}, LineEnding eol →
    ∀ (status : List Char) (fs : List (List Char)) (rest : List Char) (code : Nat),
    statusCode status = some code → interim code = true → (∀ l ∈ status :: fs, Line l) →
      parseFinalHeaders (String.ofList (head eol (status :: fs) ++ rest)) =
        parseFinalHeaders (String.ofList rest)) := rfl

example : type_of% @parseFinalHeaders_final = (∀ {eol : List Char}, LineEnding eol →
    ∀ (status : List Char) (fs : List (List Char)) (rest : List Char) (code : Nat),
    statusCode status = some code → interim code = false → (∀ l ∈ status :: fs, Line l) →
      parseFinalHeaders (String.ofList (head eol (status :: fs) ++ rest)) =
        ((fs.filterMap field).map fun (name, value) =>
          (String.ofList name, String.ofList value)).toArray) := rfl

example : type_of% @parseFinalHeaders_trailers = (∀ {eol : List Char}, LineEnding eol →
    ∀ (status : List Char) (fs : List (List Char)) (trailers : List Char) (code : Nat),
    statusCode status = some code → interim code = false → (∀ l ∈ status :: fs, Line l) →
      parseFinalHeaders (String.ofList (head eol (status :: fs) ++ trailers)) =
        parseFinalHeaders (String.ofList (head eol (status :: fs)))) := rfl

end HttpCurl
