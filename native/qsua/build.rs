use std::fs;
use std::path::Path;

fn main() {
    let version_path = Path::new("../../VERSION");
    println!("cargo:rerun-if-changed={}", version_path.display());

    let raw = fs::read_to_string(version_path)
        .expect("failed to read repository root VERSION file (../../VERSION)");
    let version = raw.trim();
    assert!(
        !version.is_empty() && !version.starts_with('v'),
        "VERSION must be non-empty semver without leading 'v', got: {version:?}"
    );
    println!("cargo:rustc-env=QSUA_VERSION={version}");
}
