# Contributing

Fixes, tests, docs and reports are welcome. The crate is for iOS only: Android is out of scope here.

Before you write a change to the API, the request contract or the widget, open an issue to agree on it. A fix or a docs
change can come straight as a pull request. A security problem goes to [SECURITY.md](SECURITY.md), not to an issue.

## Set up

- Rust 1.95 builds and tests the crate as CI does. The crate supports Rust 1.90 (`rust-version` in `Cargo.toml`); a
  change must still build there.
- On Linux or macOS, the Rust tests need nothing else. Set `ACTIVITYKIT_SKIP_SWIFT=1` to type-check the iOS code
  without Xcode.
- The Swift tests, the iOS builds and the simulator suite need macOS with Xcode; the simulator suite also needs
  XcodeGen (`brew install xcodegen`).

## Check a change

The main checks of a pull request's CI on Linux (`.github/workflows/ci.yml` has every step):

```sh
cargo fmt --all -- --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
cargo +1.90.0 test --locked
cargo llvm-cov --locked --summary-only --fail-under-lines 80
sh tools/spec-coverage.sh
tools/release.sh check origin/main..HEAD
cargo audit --deny warnings     # cargo install cargo-audit; the CI checks every lock file
```

For a change that reaches the Swift layer (the Swift package, any Rust source or manifest, `build.rs`, the templates),
macOS runs these as well:

```sh
bash tests/swift/run.sh
sh tests/build/run.sh
tests/ios-host/run.sh
```

[Testing](docs/testing.md) explains each one and which changed paths start which CI job. It also explains how to run
the suite on an iPhone of your own. Some behavior shows only on a phone; say in the pull request what you ran and
on which device and iOS.

## What the code keeps to

- **Every behavior is a requirement.** [The specification](docs/spec.md) lists each promise of the crate with the
  tests that prove it, and each of those tests names the requirement's ID (`// AK-EVENT-5`). A new behavior adds a
  row and a test; `tools/spec-coverage.sh` fails when a requirement has no test or a test names no requirement.
- **Tests come first.** A fix starts with a test that fails without it. Rust and Swift keep 80 % line coverage each.
- **Rust and Swift agree through fixtures.** A change to what a request may carry adds its cases to
  `tests/fixtures/layout-requests.json` and to the schema in `contracts/`; both languages test every case.
- **Nothing panics outside the tests.** `src/lib.rs` denies `unwrap`, `expect`, unchecked indexing, `panic!` and
  their kin; an error goes back to the caller.
- **The docs say what is true.** `tests/docs.rs` checks what the README and the guides must and must not say.

## Commits and pull requests

Commit subjects are [conventional commits](https://www.conventionalcommits.org/), and they decide the releases: once
`main` passes CI, a workflow releases what the subjects since the last tag ask for.

| Subject | Release on merge |
| --- | --- |
| `feat: …` | the next minor version |
| `fix: …`, `perf: …`, `refactor: …`, `docs: …`, `revert: …` | the next patch version |
| `test: …`, `ci: …`, `chore: …`, `build: …`, `style: …` | none |
| `!` after the type, or a `BREAKING CHANGE:` footer | the next major version, released by hand |

- Pull requests are merged with a merge commit, so every commit's subject reaches `main`. A subject that is not a
  conventional commit would stop the releases, and the "Commit subjects" check fails on it. Reword such a commit before
  review: `git rebase -i origin/main`.
- A change that breaks callers is marked with `!` after the type or a `BREAKING CHANGE:` footer. It waits for a major
  version, which a maintainer releases by hand; until then no other release goes out. Agree on it in an issue first.
- The check's log says what merging releases. `tools/release.sh check origin/main..HEAD` says the same on your machine.
- The workflows of a first-time contributor run once a maintainer approves them.

## Reporting a bug

[Open an issue](https://github.com/1eedaegon/activitykit-rs/issues/new/choose) with the crate's version, the iOS
version, the device or simulator, the Xcode version, and the smallest code that shows the problem. Leave out APNs keys,
push tokens and anything else private.

## License

Unless you say otherwise, a contribution you submit for inclusion in the work, as defined in the Apache-2.0 license,
is dual licensed under [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE), without any additional terms or conditions.

## Claude Code

[CLAUDE.md](CLAUDE.md) gives Claude Code the commands and rules above; `claude` reads it in this directory.
