# Security Policy

## Supported versions

TouchMac is an early open-source prototype. The latest release on
[GitHub Releases](https://github.com/SuzalShrestha/touchmac/releases) is the
only supported line.

## Architecture notes

- On macOS 27 the app reads the sensor itself, and no root helper is installed.
- **`touchmacd`**, for earlier macOS, runs as root solely to open the Apple SPU HID devices. It
  only _emits_ accelerometer/gyroscope samples to the app. It never
  runs shell commands or opens apps.
- **Actions** (open app, shell, media keys, etc.) run inside the user-level
  `TouchMac.app` process under your account.
- **Sensor channel.** Since v0.2.0 samples travel over a Unix socket at
  `/var/run/com.sujal.touchmacd.v2.sock`, not localhost UDP. Only root can create
  it, and both ends check each other with `getpeereid`: the app accepts only a
  root peer (no fake taps from other processes, accounts or sandboxed apps),
  and the helper streams only to the console user or root (no motion data,
  which can leak keystrokes, to anyone else). The helper checks the console
  user again every second, so a fast user switch cuts off the previous user
  within about 1 s. v0.1.0 used unauthenticated UDP
  on 127.0.0.1:48291; any local process could inject samples or read them.
- **Install location.** Since v0.2.0 the helper is installed once, with an
  admin prompt, to `/Library/PrivilegedHelperTools/com.sujal.touchmacd`
  (owner root:wheel, mode 755) and started by launchd from
  `/Library/LaunchDaemons/com.sujal.touchmacd.plist`. Earlier versions ran the
  helper as root straight from the app bundle, which any process running as
  the user could replace before the next start. Update to v0.2.0 and use
  Settings → Sensor → Reinstall to move to the safe location.
- **Lock screen.** Taps run nothing while the screen is locked or another user is at the Mac.
- The install script receives the bundle path as a POSIX-quoted argument, so
  unusual folder names (with spaces or quotes) cannot change the command.

## Updates

- TouchMac installs an update only if the update's EdDSA (ed25519) signature matches
  `SUPublicEDKey` in the app's Info.plist. The feed and the archive come over HTTPS from GitHub Releases.
- The private key exists only in the maintainer's keychain and as the `SPARKLE_PRIVATE_KEY`
  secret, which only the release workflow reads. Pull requests from forks cannot read it.
- A new app version can ship a new sensor helper. The helper runs as root, so macOS asks for an
  administrator password before TouchMac replaces it.

## Reporting a vulnerability

Please **do not** open a public issue for security problems.

Email the maintainer via GitHub
([@SuzalShrestha](https://github.com/SuzalShrestha)) with a private
vulnerability report, or use GitHub's **Security → Report a vulnerability**
on this repository if available.

Include:

- Affected version / commit
- Steps to reproduce
- Impact (e.g. unexpected privilege, persistence of root helper)

You should hear back within a few days. Please give us time to patch before
public disclosure.
