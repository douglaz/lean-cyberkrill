/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Lean Cyberkrill CoreRpc Bitcoin

def rpcPure : IO Unit := do
  check "RPC default response bound" (({ url := "http://example.invalid:18444" } : Client).maxResponseBytes == 1048576)
  IO.println "RPC default response bound: 1/1"
  check "RPC default transfer deadline" (({ url := "http://example.invalid:18444" } : Client).totalTimeoutMs == 30000)
  IO.println "RPC default transfer deadline: 1/1"
  let defaults ← getOk "RPC default flags" (RpcFlags.parse [])
  check "RPC default URL and absent credentials" (defaults == ({} : RpcFlags) &&
    defaults.url == "http://127.0.0.1:8332" && defaults.bitcoinDir.isNone &&
    defaults.user.isNone && defaults.password.isNone)
  let mut flagCount := 1
  for attached in [false, true] do
    let flag := fun k v => if attached then [k ++ "=" ++ v] else [k, v]
    let explicit ← getOk "RPC explicit flags" (RpcFlags.parse (flag "--rpc-url" "http://example.invalid:18443" ++
      flag "--rpc-user" "user" ++ flag "--rpc-password" "pass"))
    check "RPC explicit flag values" (explicit.url == "http://example.invalid:18443" && explicit.user == some "user" && explicit.password == some "pass")
    for credential in ["--rpc-user", "--rpc-password"] do
      check "RPC directory conflicts with either credential" ((RpcFlags.parse (flag "--bitcoin-dir" "explicit" ++ flag credential "value")).toOption.isNone)
      flagCount := flagCount + 1
    let directory ← getOk "RPC directory flag" (RpcFlags.parse (flag "--bitcoin-dir" "explicit"))
    check "RPC explicit directory" (directory.bitcoinDir == some "explicit")
    flagCount := flagCount + 2
  counted "RPC shared flags" flagCount 9
  let pairs := [(none, none, none), (some "u", none, none), (none, some "p", none),
    (some "", some "", some ("", "")), (some "u", some "p", some ("u", "p"))]
  for (u, p, expected) in pairs do check "RPC both credentials present" (pairAuth u p == expected)
  counted "RPC credential pairs" pairs.length 5
  let cookies := [("  u:p:q\n", some ("u", "p:q")), (":", some ("", "")), ("u:", some ("u", "")),
    (":p", some ("", "p")), ("malformed", none), ("  ", none),
    ("\u00a0u:p:q\u3000", some ("u", "p:q")), ("\u000bu:p\u000c", some ("u", "p"))]
  for (input, expected) in cookies do check "RPC cookie trim/first colon" (parseCookie input == expected)
  counted "RPC cookie parsing" cookies.length 8
  let amounts := [("1e-11", some 1), ("0.0000000000100", some 1), ("1.23456789012", some 123456789012),
    ("9007199254740993", some 900719925474099300000000000),
    ("18446744073709551617e-11", some 18446744073709551617), ("1e3", some 100000000000000),
    ("-1", none), ("1e-12", none), ("0.0000000000010", none), ("0e-20", some 0)]
  for (input, expected) in amounts do
    let value ← getOk "RPC numeric JSON fixture" (Json.parse input)
    let actual := (CoreRpc.amount value).toOption.map (·.msat)
    check s!"RPC exact incoming precision {input}" (actual == expected)
    if let some msat := expected then
      let encoded := amountJson ⟨msat⟩
      let decoded ← getOk "RPC outgoing numeric JSON" (Json.parse encoded.compress)
      check s!"RPC exact outgoing precision/type {input}" ((CoreRpc.amount decoded).toOption.map (·.msat) == some msat)
  counted "RPC exact numeric cases" amounts.length 10
  check "RPC input sequence option" (((CoreRpc.Input.json { txid := "synthetic", vout := 2, sequence := some 7 }).getObjValAs? Nat "sequence").toOption == some 7)
  check "RPC flags remain scoped" ((Cyberkrill.parseCommand ["version", "--rpc-user=x"]).toOption.isNone)
  IO.println "RPC pure optional/scoped boundaries: 2/2"
  -- Core refuses a label on a ranged descriptor and a range on a single one.
  let has := fun (ranged : Bool) (key : String) => ((importRequest "d" ranged).getObjVal? key).isOk
  check "RPC import request per descriptor kind"
    (has true "range" && !has true "label" && has false "label" && !has false "range")
  IO.println "RPC import request: range or label, never both"

end CyberkrillTests
