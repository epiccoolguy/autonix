# 0006. Passwordless `switch`

Status: rejected.

## Context

Agents merge on green and fix forward, but on macOS applying a merge needs the owner's Touch ID or password, so merged changes wait until the owner returns. A sudoers rule letting the primary user run exactly `darwin-rebuild switch` as root without a password was proposed.

## Decision

Not adopted. `switch` activates whatever the user-owned main checkout holds, as root, so the rule would let any process running as the owner (an agent, a package install script or other malware) get root silently by editing the checkout and running `switch`. Touch ID is the only boundary in that path.

Agents run `switch` themselves only where sudo already needs no password (`sudo -n true` succeeds, as on NixOS-WSL, whose default lets `wheel` use sudo without one); elsewhere they hand it to the owner.

## Alternatives

- A root-owned wrapper that switches only to a vetted revision of `origin/master`, so editing the checkout cannot inject code: a real boundary, kept open for later.
