/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import HttpCurl.FinalHeaders

/-! # What `parseFinalHeaders` keeps

A redirect is followed to the `Location` of the final response. These theorems rule out reading
that field from anywhere else: not from an interim response such as 103 Early Hints (RFC 8297),
not from a trailer (RFC 9112, section 7.1.2), and not differently when a server ends its lines
with a bare line feed (RFC 9112, section 2.2). -/

namespace HttpCurl
namespace FinalHeaders

/-- A text with every line feed written as carriage return, line feed. -/
def crlf : List Char → List Char
  | [] => []
  | c :: rest => if c = '\n' then '\r' :: '\n' :: crlf rest else c :: crlf rest

/-- A head as it arrives: each line and then the blank line, every one ended by `eol`. -/
def head (eol : List Char) (lines : List (List Char)) : List Char :=
  lines.flatMap (· ++ eol) ++ eol

/-- The two line endings a head may use. -/
def LineEnding (eol : List Char) : Prop := eol = ['\r', '\n'] ∨ eol = ['\n']

/-- A line of a head: not blank, and holding neither a line feed nor a carriage return. -/
def Line (line : List Char) : Prop := line ≠ [] ∧ '\n' ∉ line ∧ '\r' ∉ line

theorem endLine_of_not_mem {line : List Char} (h : '\r' ∉ line) : endLine line = line.reverse := by
  unfold endLine
  split
  · simp at h
  · rfl

theorem lines_done (cs : List Char) : ∀ line done,
    lines line done cs = done.reverse ++ lines line [] cs := by
  induction cs with
  | nil => intro line done; simp [lines]
  | cons c rest ih =>
    intro line done
    simp only [lines]
    split
    · rw [ih, ih [] [endLine line]]; simp
    · exact ih _ _

theorem lines_crlf (cs : List Char) (clean : '\r' ∉ cs) : ∀ line done, '\r' ∉ line →
    lines line done (crlf cs) = lines line done cs := by
  induction cs with
  | nil => intro line done _; rfl
  | cons c rest ih =>
    intro line done cleanLine
    have notReturn : c ≠ '\r' := fun h => clean (by simp [h])
    have cleanRest : '\r' ∉ rest := fun h => clean (by simp [h])
    by_cases feed : c = '\n'
    · subst feed
      simp only [crlf, lines, ite_true]
      have : ('\r' = '\n') = False := by decide
      simp only [this, ite_false]
      rw [endLine_of_not_mem cleanLine]
      exact ih cleanRest [] _ (by simp)
    · simp only [crlf, lines, feed, ite_false]
      exact ih cleanRest (c :: line) done (by simp [cleanLine, Ne.symm notReturn])

/-- Reading one line and its ending finishes exactly that line. -/
theorem lines_line {eol : List Char} (ending : LineEnding eol) (rest : List Char)
    (l : List Char) (noFeed : '\n' ∉ l) (noReturn : '\r' ∉ l) : ∀ line done, '\r' ∉ line →
    lines line done (l ++ eol ++ rest) = lines [] ((line.reverse ++ l) :: done) rest := by
  induction l with
  | nil =>
    intro line done cleanLine
    have : ('\r' = '\n') = False := by decide
    rcases ending with rfl | rfl
    · simp [lines, this, endLine]
    · simp [lines, endLine_of_not_mem cleanLine]
  | cons c l ih =>
    intro line done cleanLine
    have feed : c ≠ '\n' := fun h => noFeed (by simp [h])
    have notReturn : c ≠ '\r' := fun h => noReturn (by simp [h])
    simp only [List.cons_append, lines, feed, ite_false]
    rw [ih (fun h => noFeed (by simp [h])) (fun h => noReturn (by simp [h])) (c :: line) done
      (by simp [cleanLine, Ne.symm notReturn])]
    simp

theorem lines_head {eol : List Char} (ending : LineEnding eol) (rest : List Char)
    (ls : List (List Char)) (clean : ∀ l ∈ ls, Line l) : ∀ done,
    lines [] done (head eol ls ++ rest) = lines [] ([] :: (ls.reverse ++ done)) rest := by
  induction ls with
  | nil =>
    intro done
    have := lines_line ending rest [] (by simp) (by simp) [] done (by simp)
    simpa [head] using this
  | cons l ls ih =>
    intro done
    have ⟨_, noFeed, noReturn⟩ := clean l (by simp)
    have step := lines_line ending (head eol ls ++ rest) l noFeed noReturn [] done (by simp)
    have next := ih (fun l' mem => clean l' (by simp [mem])) (l :: done)
    simp only [head, List.flatMap_cons, List.append_assoc, List.reverse_nil, List.nil_append] at *
    rw [step, next]
    simp

/-- The lines of a head followed by more text: the head's lines, the blank line, then the
lines of that text. -/
theorem lines_head_append {eol : List Char} (ending : LineEnding eol) (rest : List Char)
    (ls : List (List Char)) (clean : ∀ l ∈ ls, Line l) :
    lines [] [] (head eol ls ++ rest) = ls ++ [] :: lines [] [] rest := by
  rw [lines_head ending rest ls clean, lines_done]
  simp

theorem scan_final (more : List (List Char)) (fs : List (List Char))
    (clean : ∀ l ∈ fs, l ≠ []) : ∀ acc,
    scan (.head false) acc (fs ++ [] :: more) = acc.reverse ++ fs.filterMap field := by
  induction fs with
  | nil => intro acc; simp [scan]
  | cons l fs ih =>
    intro acc
    have nonempty := clean l (by simp)
    have rest := ih (fun l' mem => clean l' (by simp [mem]))
    cases l with
    | nil => exact absurd rfl nonempty
    | cons c l =>
      simp only [List.cons_append, scan, Bool.false_eq_true, ite_false]
      rw [rest]
      cases found : field (c :: l) <;> simp [found]

theorem scan_interim (more : List (List Char)) (fs : List (List Char))
    (clean : ∀ l ∈ fs, l ≠ []) : ∀ acc,
    scan (.head true) acc (fs ++ [] :: more) = scan .status [] more := by
  induction fs with
  | nil => intro acc; simp [scan]
  | cons l fs ih =>
    intro acc
    have nonempty := clean l (by simp)
    cases l with
    | nil => exact absurd rfl nonempty
    | cons c l =>
      simp only [List.cons_append, scan, ite_true]
      exact ih (fun l' mem => clean l' (by simp [mem])) acc

/-- One head and whatever follows it: an interim head contributes nothing and the text after it
is read as before; a final head gives exactly its own fields, whatever follows. -/
theorem fields_head {eol : List Char} (ending : LineEnding eol) (status : List Char)
    (fs : List (List Char)) (rest : List Char) (code : Nat)
    (isStatus : statusCode status = some code) (clean : ∀ l ∈ status :: fs, Line l) :
    fields (head eol (status :: fs) ++ rest) =
      if interim code then fields rest else fs.filterMap field := by
  have nonempty : ∀ l ∈ fs, l ≠ [] := fun l mem => (clean l (by simp [mem])).1
  unfold fields
  rw [lines_head_append ending rest (status :: fs) clean]
  simp only [List.cons_append, scan, isStatus]
  cases interim code
  · simpa using scan_final (lines [] [] rest) fs nonempty []
  · simpa using scan_interim (lines [] [] rest) fs nonempty []

end FinalHeaders

open FinalHeaders

/-- Lines ended by carriage return and line feed parse as the same lines ended by a bare line
feed, for every text without a carriage return of its own. -/
theorem parseFinalHeaders_crlf (text : List Char) (clean : '\r' ∉ text) :
    parseFinalHeaders (String.ofList (crlf text)) = parseFinalHeaders (String.ofList text) := by
  simp only [parseFinalHeaders, String.toList_ofList, fields]
  rw [lines_crlf text clean [] [] (by simp)]

/-- The head of an interim response, such as 103 Early Hints with a `Location`, is discarded:
the text parses as what follows that head. -/
theorem parseFinalHeaders_interim {eol : List Char} (ending : LineEnding eol)
    (status : List Char) (fs : List (List Char)) (rest : List Char) (code : Nat)
    (isStatus : statusCode status = some code) (isInterim : interim code = true)
    (clean : ∀ l ∈ status :: fs, Line l) :
    parseFinalHeaders (String.ofList (head eol (status :: fs) ++ rest)) =
      parseFinalHeaders (String.ofList rest) := by
  simp only [parseFinalHeaders, String.toList_ofList]
  rw [fields_head ending status fs rest code isStatus clean]
  simp [isInterim]

/-- A final head gives exactly its own fields, in order, whatever text follows its blank line. -/
theorem parseFinalHeaders_final {eol : List Char} (ending : LineEnding eol)
    (status : List Char) (fs : List (List Char)) (rest : List Char) (code : Nat)
    (isStatus : statusCode status = some code) (isFinal : interim code = false)
    (clean : ∀ l ∈ status :: fs, Line l) :
    parseFinalHeaders (String.ofList (head eol (status :: fs) ++ rest)) =
      ((fs.filterMap field).map fun (name, value) =>
        (String.ofList name, String.ofList value)).toArray := by
  simp only [parseFinalHeaders, String.toList_ofList]
  rw [fields_head ending status fs rest code isStatus clean]
  simp [isFinal]

/-- Trailer lines after the blank line of the final head are ignored: the text parses as the
head alone. -/
theorem parseFinalHeaders_trailers {eol : List Char} (ending : LineEnding eol)
    (status : List Char) (fs : List (List Char)) (trailers : List Char) (code : Nat)
    (isStatus : statusCode status = some code) (isFinal : interim code = false)
    (clean : ∀ l ∈ status :: fs, Line l) :
    parseFinalHeaders (String.ofList (head eol (status :: fs) ++ trailers)) =
      parseFinalHeaders (String.ofList (head eol (status :: fs))) := by
  have alone := parseFinalHeaders_final ending status fs [] code isStatus isFinal clean
  rw [List.append_nil] at alone
  rw [alone, parseFinalHeaders_final ending status fs trailers code isStatus isFinal clean]

/-! ## Witnesses

The hypotheses hold together for the heads a server sends, and each theorem has a case it
decides. The texts are our own, in the shape of the examples in RFC 8297, section 2. -/

example : LineEnding ['\r', '\n'] ∧ LineEnding ['\n'] := ⟨.inl rfl, .inr rfl⟩

example : statusCode "HTTP/1.1 103 Early Hints".toList = some 103 ∧ interim 103 = true ∧
    statusCode "HTTP/2 302 ".toList = some 302 ∧ interim 302 = false ∧
    statusCode "Location: /interim".toList = none := by decide

example : Line "Location: /interim".toList := by unfold Line; decide

/-- 103 with a `Location`, then 302: only the final `Location` is kept. -/
example : parseFinalHeaders
    "HTTP/1.1 103 Early Hints\r\nLocation: /interim\r\n\r\nHTTP/1.1 302 Found\r\nLocation: /final\r\nContent-Length: 0\r\n\r\n" =
      #[("location", "/final"), ("content-length", "0")] := by decide

/-- The same exchange with bare line feeds. -/
example : parseFinalHeaders
    "HTTP/1.1 103 Early Hints\nLocation: /interim\n\nHTTP/1.1 302 Found\nLocation: /final\nContent-Length: 0\n\n" =
      #[("location", "/final"), ("content-length", "0")] := by decide

/-- A trailer after the final head is not a header, even when it looks like a status line. -/
example : parseFinalHeaders
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nLocation: /trailer\r\nHTTP/1.1 302 Found\r\nLocation: /later\r\n\r\n" =
      #[("transfer-encoding", "chunked")] := by decide

/-- 101 Switching Protocols is a final head, and 100 Continue is not. -/
example : parseFinalHeaders "HTTP/1.1 101 Switching Protocols\r\nUpgrade: example\r\n\r\n" =
    #[("upgrade", "example")] ∧
    parseFinalHeaders "HTTP/1.1 100 Continue\r\nUpgrade: example\r\n\r\n" = #[] := by decide

/-- Refused input: a text with no status line has no final head, and so no fields. -/
example : parseFinalHeaders "Location: /nowhere\r\n\r\n" = #[] ∧ parseFinalHeaders "" = #[] := by
  decide

end HttpCurl
