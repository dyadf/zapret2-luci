# Security policy

## Supported versions

Only the latest release is supported. Routers with the plugin's own update switched on receive it by themselves.

## Release signatures

Every release carries `sha256sums` and its signature `sha256sums.sig` (usign / signify, Ed25519). The public key is
`root/usr/libexec/zapret2-luci/release.pub` in this repository and in every package; the plugin's own update installs
nothing that is not on a list signed with it or with the spare key next to it (`release2.pub`). To check by hand: `usign -V -m sha256sums -x sha256sums.sig -p release.pub`.

## Reporting a vulnerability

Please do not open a public issue for a security problem.

Use **Security → Report a vulnerability** on this repository (GitHub private vulnerability reporting). Describe
what is affected, how to reproduce it and what an attacker gains. You will get an answer in the advisory thread;
a fix is published as a new release and the advisory is made public after it.

## What the plugin trusts

- A LuCI user who is allowed to use the plugin's pages can change what runs as root on the router (strategies,
  custom.d scripts, updates): give that access only to someone you would give root.
- zapret2 itself is installed from the releases of its author; its binaries are checked against the checksum list of
  the same release, and a release without that list is not installed. Those releases are not signed.
- The optional curl with HTTP/3 (used only by the QUIC checks) is a third-party build. It is downloaded only when
  its button is pressed and is checked against the checksums its publisher states.

## Scope

The package runs as root on the router: its helper scripts, the LuCI pages and their access list, the update
of the plugin and of zapret2. Problems of zapret2 itself
belong to <https://github.com/bol-van/zapret2>.
