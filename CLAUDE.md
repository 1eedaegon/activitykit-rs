# activitykit

iOS Live Activities from Rust. The crate describes an activity as a layout tree and values; a Swift package that
`build.rs` compiles draws it with a ready-made SwiftUI widget and talks to ActivityKit through eight C functions. iOS
only: no Android.

## Commands

```sh
cargo test --locked                                   # the API against a fake bridge, contract, fixtures, docs
cargo clippy --locked --all-targets -- -D warnings
cargo fmt --all -- --check
cargo llvm-cov --locked --summary-only --fail-under-lines 80
sh tools/spec-coverage.sh                             # every requirement has a test, every test names one
tools/release.sh check origin/main..HEAD              # commit subjects, and what merging releases
bash tests/swift/run.sh                               # macOS: Swift models, lifecycle, C bridge
sh tests/build/run.sh                                 # macOS: build.rs for the device and both simulators
tests/ios-host/run.sh                                 # macOS: end to end on a simulator (ONLY=Class/test)
```

`ACTIVITYKIT_SKIP_SWIFT=1` type-checks the iOS code without Xcode, e.g.
`cargo clippy --locked --target aarch64-apple-ios --lib -- -D warnings`.

## Layout

```
src/kit.rs, src/kit/   the API: start, update, end, events, options; *_tests.rs drive it against src/fake.rs
src/layout/            the layout tree (nodes, colors, styles)
src/contract/          what a request may carry, checked before it is sent
src/native.rs          the iOS side of the C bridge; src/bridge.rs the trait the fake also implements
src/push.rs            APNs payloads for a server (the crate sends nothing)
swift/Sources/         the Swift package: shared models, bridge, core, UI, views, intent, widget
templates/ios/         the widget extension an app copies
contracts/             the request's JSON schema; tests/fixtures/ the cases both languages test
tests/ios-host/        a test app with Rust scenarios, UI tests and phone-only scenarios
docs/                  spec.md (requirements and their tests), testing.md, usage.md, the rest
```

## Rules

- A behavior is a requirement in `docs/spec.md` with the tests that prove it; each test names the ID (`// AK-EVENT-5`).
  Write the test first.
- No `unwrap`, `expect`, unchecked indexing or `panic!` outside the tests: `src/lib.rs` denies them.
- Rust 1.90 is the oldest supported version; do not raise it.
- Commit subjects are conventional commits and decide the release on merge (CONTRIBUTING.md); a change that breaks
  callers is marked `!` and waits for a major version released by hand.
- Keep keys, push tokens and `.p8` files out of the repository.

See [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/testing.md](docs/testing.md).
