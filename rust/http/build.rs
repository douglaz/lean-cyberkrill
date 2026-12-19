// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

//! Takes the versions `version()` reports from the workspace's Cargo.lock, so they are the ones
//! linked.

use std::fs;

fn locked(lock: &str, name: &str) -> String {
    let marker = format!("name = \"{name}\"\nversion = \"");
    let start = lock.find(&marker).expect("crate in Cargo.lock") + marker.len();
    let end = start + lock[start..].find('"').expect("version string");
    lock[start..end].to_owned()
}

fn main() {
    println!("cargo:rerun-if-changed=../Cargo.lock");
    let lock = fs::read_to_string("../Cargo.lock").expect("Cargo.lock");
    let version = ["ureq", "rustls", "ring"]
        .map(|name| format!("{name}/{}", locked(&lock, name)))
        .join(" ");
    println!("cargo:rustc-env=LCK_HTTP_VERSION={version}");
}
