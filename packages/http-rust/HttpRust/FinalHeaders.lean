/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/

/-! # The final response head

A header text may hold the head of each interim response, the head of the final response, and
any trailer lines after the body. `request` passes it the final head as the native side returns
it, a status line and one line per field. `parseFinalHeaders` keeps the fields of the final head
only, whether its lines end in carriage return and line feed or in a bare line
feed (RFC 9112, section 2.2). Every function here is total and runs in constant stack. -/

namespace HttpRust
namespace FinalHeaders

/-- A finished line from its characters, last first: one carriage return before the line feed
is not part of the line. -/
def endLine : List Char → List Char
  | '\r' :: line => line.reverse
  | line => line.reverse

/-- The lines of a header text. `line` holds the current line, last character first, and `done`
the finished lines, last line first. A line ends at a line feed. -/
def lines (line : List Char) (done : List (List Char)) : List Char → List (List Char)
  | [] => (line.reverse :: done).reverse
  | c :: rest =>
    if c = '\n' then lines [] (endLine line :: done) rest else lines (c :: line) done rest

/-- The status code of a status line: the digits after the first space of a line that starts
with `HTTP/`, or zero when there are none. -/
def statusCode : List Char → Option Nat
  | 'H' :: 'T' :: 'T' :: 'P' :: '/' :: rest =>
    let digits := ((rest.dropWhile (· != ' ')).drop 1).takeWhile Char.isDigit
    some (digits.foldl (fun n c => 10 * n + (c.toNat - '0'.toNat)) 0)
  | _ => none

/-- An interim response, whose head is followed by another: 1xx other than 101 Switching
Protocols, which ends the exchange (RFC 9110, section 15.2). -/
def interim (code : Nat) : Bool := 100 ≤ code && code < 200 && code != 101

/-- Without the whitespace at both ends. -/
def trim (cs : List Char) : List Char :=
  ((cs.dropWhile Char.isWhitespace).reverse.dropWhile Char.isWhitespace).reverse

/-- The name, in lower case, and the trimmed value of a line that has a colon. -/
def field (line : List Char) : Option (List Char × List Char) :=
  match line.dropWhile (· != ':') with
  | _ :: value => some ((line.takeWhile (· != ':')).map Char.toLower, trim value)
  | [] => none

/-- What the next line is read as. -/
inductive Stage where
  /-- A status line is expected; any other line is skipped. -/
  | status
  /-- The lines of a head, up to its blank line. The fields of an interim head are dropped. -/
  | head (interim : Bool)

/-- The fields of the final head among `lines`. `acc` holds the fields of the current head,
last first. Whatever follows the blank line of the final head is a trailer and is not read. -/
def scan : Stage → List (List Char × List Char) → List (List Char) → List (List Char × List Char)
  | .status, _, [] => []
  | .head interim, acc, [] => if interim then [] else acc.reverse
  | .status, _, line :: rest =>
    match statusCode line with
    | some code => scan (.head (FinalHeaders.interim code)) [] rest
    | none => scan .status [] rest
  | .head interim, acc, [] :: rest => if interim then scan .status [] rest else acc.reverse
  | .head interim, acc, line :: rest =>
    scan (.head interim)
      (if interim then acc else match field line with | some found => found :: acc | none => acc)
      rest

/-- The fields of the final response head in a header text, in order. -/
def fields (text : List Char) : List (List Char × List Char) :=
  scan .status [] (lines [] [] text)

end FinalHeaders

/-- The fields of the final response head in a header text: names in lower
case, values trimmed, duplicates kept, in order. The head of an interim response (1xx other than
101) before it and the trailer lines after its blank line are left out. Lines may end in carriage
return and line feed or in a bare line feed. -/
def parseFinalHeaders (headerText : String) : Array (String × String) :=
  ((FinalHeaders.fields headerText.toList).map fun (name, value) =>
    (String.ofList name, String.ofList value)).toArray

end HttpRust
