//! On a Mac the speech model's code asks which macOS it runs on, with a
//! helper that lives in the compiler's own runtime library. Xcode links that
//! library into the app by itself. Cargo also builds a shared library, which
//! rustc links without it, so it is named here for that link alone.

use std::path::Path;
use std::process::Command;

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("macos") {
        return;
    }
    let Ok(output) = Command::new("clang").arg("--print-file-name=libclang_rt.osx.a").output() else {
        return;
    };
    let found = String::from_utf8_lossy(&output.stdout).trim().to_owned();
    let library = Path::new(&found);
    // When clang doesn't know the library it gives the bare name back.
    if library.is_absolute() && library.is_file() {
        println!("cargo:rustc-cdylib-link-arg={}", library.display());
    }
}
