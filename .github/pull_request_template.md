## What changes

<!-- What the crate, its widget or its docs do now, and why. Link the issue it closes. -->

## Requirements

<!-- The IDs in docs/spec.md this adds or changes (AK-…), or "none". -->

## Checked

- [ ] A test that fails without the change, naming its requirement
- [ ] `cargo fmt`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `sh tools/spec-coverage.sh`
- [ ] For the Swift layer: `bash tests/swift/run.sh`, `tests/ios-host/run.sh`
- [ ] On a phone, if only a phone shows it: <!-- device and iOS -->
- [ ] Conventional commit subjects (`tools/release.sh check origin/main..HEAD`)
