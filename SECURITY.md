# Security

## Supported versions

The latest release on [crates.io](https://crates.io/crates/activitykit) gets fixes. There are no backports to older
versions: a fix comes as the next version.

## Reporting a vulnerability

Report it privately through [GitHub's advisory form](https://github.com/1eedaegon/activitykit-rs/security/advisories/new),
not in an issue or a pull request. Say what is affected, how it can be reproduced, and what it lets someone do.
Leave out real APNs keys and push tokens.

Once a fix is released, the advisory is published with credit to you, unless you would rather not be named.

## Scope

- The crate, its Swift package, the widget templates and the request contract.
- The APNs sender in `examples/` as far as its own code goes: the environment names its key's file, and the
  key never leaves its process.
- Not ActivityKit or WidgetKit themselves: what the system shows on a locked device is the system's. The guide says
  what was seen on a real phone ([usage](docs/usage.md)); report a problem there to Apple.
