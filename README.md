# TouchMac

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/SuzalShrestha/touchmac/actions/workflows/ci.yml/badge.svg)](https://github.com/SuzalShrestha/touchmac/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/SuzalShrestha/touchmac?include_prereleases)](https://github.com/SuzalShrestha/touchmac/releases)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)](https://github.com/SuzalShrestha/touchmac)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-required-lightgrey)](https://github.com/SuzalShrestha/touchmac)

**Tap the table beside your MacBook — the desk becomes shortcut buttons.**

Website: **[suzalshrestha.github.io/touchmac](https://suzalshrestha.github.io/touchmac/)**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screens/desk-dark.jpg">
  <img alt="The Desk page: a MacBook seen from above, with a card at each of the six spots that shows what a tap there does" src="docs/screens/desk-light.jpg">
</picture>

TouchMac turns the empty desk space around your MacBook into three or six
tap spots: left, right and in front. Tap a spot on the
table and TouchMac opens an app, takes a screenshot, changes volume, toggles
music, or runs any shell command you assign.

No extra hardware. It works because Apple Silicon MacBooks ship with a hidden
accelerometer and gyroscope — a tap on the desk sends a vibration through the
chassis that the sensor picks up, and every desk spot produces a slightly
different vibration signature.

```
                 ┌─────────────────────────┐
   [Left Far]    │                         │    [Right Far]
                 │       MacBook Pro       │
   [Left Near]   │      (top-down view)    │    [Right Near]
                 └─────────────────────────┘
                   [Front Left] [Front Right]
```

---

## Download

**[Get TouchMac →](https://github.com/SuzalShrestha/touchmac/releases/latest)**

Or build from source (below).

The release is **not notarized by Apple**, so macOS blocks the first open:

1. Unzip and move TouchMac to Applications. Open it, then click **Done** in the warning.
2. Open **System Settings → Privacy & Security** and scroll down to Security.
3. Click **Open Anyway** next to TouchMac, and confirm.

You do this once for each downloaded copy. Leave Gatekeeper on.

## Updates

From 0.2.0, TouchMac updates itself. Each release on GitHub carries a signed
update feed (`appcast.xml`). TouchMac checks it once a day, shows what is new, and
installs the update when you agree. It installs an update only if the update's
EdDSA signature matches the key built into the app.

- **Settings → Updates**: turn automatic checks or automatic installs on or off,
  or click **Check Now**. The app menu has **Check for Updates…** too.
- When TouchMac sits in the menu bar, a found update shows as a badge in the menu
  bar panel; it does not interrupt you.
- **From 0.1.0**: 0.1.0 has no updater. Download 0.2.0 once by hand; later
  versions arrive in the app.
- An update check sends GitHub your IP address and the app version, as any
  download does. Nothing else leaves your Mac.
- Builds from source carry the same key, so they offer official releases too. Turn that off in
  Settings → Updates.

What changed in each version: [CHANGELOG.md](CHANGELOG.md) and the
[releases page](https://github.com/SuzalShrestha/touchmac/releases).

## Requirements

- Apple Silicon MacBook that exposes the SPU accelerometer (tested on an M1 Pro
  MacBook Pro). The app checks this on first launch; see
  [Troubleshooting](#troubleshooting) for the manual check.
- macOS 14+
- On macOS 27 nothing else. Earlier versions let only root read the sensor, so TouchMac installs a
  small helper there: one admin password, once (see [How it works](#how-it-works))
- To build: Xcode or the Command Line Tools (`xcode-select --install`)

## Quick start (from source)

```sh
git clone https://github.com/SuzalShrestha/touchmac.git
cd touchmac/app
sh make_app.sh              # builds app/build/TouchMac.app (SwiftPM, release)
open build/TouchMac.app
```

The welcome guide walks you through it:

1. **Tap your desk** — you see the signal, and TouchMac shows that it felt the tap.
   (On macOS versions that need it, this step installs the sensor helper.)
2. **Three or six spots** — three, one per side, feel the most different and are
   right most often. Six give you more actions.
3. **Calibrate** — tap each spot ten times. The guide moves on by itself, so your
   hands stay on the desk.
4. **Check accuracy** (optional) — tap the spots you are shown, in random order, and
   see how many fresh taps are right, ignored or wrong.

Then click any spot to choose what a **tap** and a **double tap** do. Permissions
are asked for only when an action needs one. TouchMac lives in the menu bar;
closing the window keeps it running.

## Features

|                      |                                                                                                                                                                                                                             |
| -------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Actions**          | Open app · open website · run a Shortcuts shortcut · screenshot · volume up/down/mute · play/pause, next, previous · Mission Control · sleep display · any shell command (runs in your login shell, so Homebrew tools work) |
| **Gestures**         | Single and double tap per zone: up to 12 buttons. A zone without a double-tap action fires instantly.                                                                                                                       |
| **Accuracy**         | A live accuracy check with fresh taps, an estimate from the calibration, and the spot each one is mistaken for. "Learn From These Taps" adds the check to the calibration.                                                  |
| **Robust detection** | Ignores typing, clicks, steady vibration, moving the Mac, and bumps that rise more slowly than your taps. Unclear taps run nothing.                                                                                         |
| **Safe**             | Taps do nothing while the screen is locked or another user is at the Mac.                                                                                                                                                   |
| **Feedback**         | Live signal, and an activity list with every action, ignored tap and error (missing permission, app not found, failing command).                                                                                            |
| **App**              | Welcome guide, inspector for each spot, menu bar panel, open at login, test mode, light and dark, keyboard, VoiceOver, Reduce Motion.                                                                                       |

## How it works

### The hidden sensor

Apple Silicon MacBooks contain a Bosch IMU managed by the Sensor Processing
Unit (SPU), exposed as undocumented IOKit HID devices (`AppleSPUHIDDevice`,
vendor usage page `0xFF00`, usage 3 = accelerometer, usage 9 = gyroscope).
The devices deliver 22-byte input reports at ~800 Hz: x/y/z as little-endian
int32 at byte offsets 6/10/14, Q16 fixed point (divide by 65536 → g for
accel, deg/s for gyro). Up to macOS 26, opening these devices requires root;
macOS 27 lets the app do it (measured on 27.3.1).

Prior art: the [Knock](https://www.producthunt.com/products/knock-7) app,
[apple-silicon-accelerometer](https://github.com/olvvier/apple-silicon-accelerometer)
/ [macimu](https://pypi.org/project/macimu/) by Olivier Bourbonnais.

### Architecture

```
┌─────────────────────────── TouchMac.app (your user) ───────────────────────────┐
│ MotionSensor ─▶ SensorClient ─▶ TapEngine ─▶ Classifier ─▶ TapGrouper ─▶ Action │
└──────▲──────────────▲───────────────────────────────────────────────────────────┘
       │ macOS 27     │ earlier macOS: Unix socket in /var/run
  accel + gyro   touchmacd (root, LaunchDaemon, the same MotionSensor code)
```

- **Direct first.** TouchMac opens the sensor itself. Only where macOS refuses that does it
  use `touchmacd`, which _emits_ samples and never executes anything.
- **The helper channel is authenticated both ways.** The socket sits in `/var/run`, where only
  root can create files, and each side checks the other with `getpeereid`: no other process can
  feed the app fake taps, and only the console user can read the motion data.
- The helper is installed once, to `/Library/PrivilegedHelperTools/com.sujal.touchmacd`
  (root-owned). The root binary never runs from the user-writable app bundle.
- **Exact time.** Each sample carries the sensor's own time stamp. Samples arrive up to tens of
  milliseconds late and in bursts; that changes nothing in the result.
- **Sleep and stalls:** if no sample arrives for 2 s, or the Mac wakes up, TouchMac opens the
  sensor again. The helper exits after 5 s without samples and launchd restarts it.
- **Energy:** samples come in bursts of 8 ms. The app needs about 2 % of one core on an M1 Pro.

### Detection pipeline

1. **Gravity removal** — per-axis moving average (0.15 s), frozen during a tap. After a pause in
   the stream it starts afresh, so a Mac that moved during sleep gives no phantom tap.
2. **Onset** — the signal crosses the threshold after at least 20 ms of calm, and 150 ms after the
   last tap. The threshold rises to 6× the background noise. A steady vibration is not a tap.
3. **Features** — over 60 ms: the summed motion of both sensors, the peak, the direction of the
   first movement, the time to the peak, and what is left at the end. The gyroscope's rest offset
   is taken from the 0.4 s before the tap and removed.
4. **Input filter** — a tap within 0.35 s of a key or a click is ignored (reads idle time, no
   permission needed).
5. **Classification** — linear discriminant analysis on your calibration taps. It uses the detailed
   features only if they tell your spots apart better. A tap that could be two spots, or that rises
   more slowly than any of your taps, is ignored.
6. **Gestures** — a second tap on the same spot within 0.45 s is a double tap.

Calibration also sets the tap strength, from the weakest taps you make. All timing comes from the
sample times, so the logic is fully testable without hardware (`swift run selftest`).

## Configuration

`~/Library/Application Support/TouchMac/config.json` — written by the app,
hand-editable. Missing keys take their defaults and an unknown action becomes
"not set", so a file from another version still loads. Taps recorded with 0.1 stay in the
file but cannot be used: they contain the gyroscope's rest offset, and the app asks you to calibrate again. An unreadable file is moved aside as `config.broken-<date>.json`
and the app tells you; it is never overwritten.

| Key                 | Default    | Meaning                                                                 |
| ------------------- | ---------- | ----------------------------------------------------------------------- |
| `thresholdG`        | `0.03`     | Minimum onset threshold in g ("Tap strength"). Calibration sets it.     |
| `adaptiveThreshold` | `true`     | Raise the threshold while background vibration is high.                 |
| `ignoreWhileTyping` | `true`     | Ignore taps right after a keystroke or click.                           |
| `matching`          | `balanced` | `careful`, `balanced` or `eager` ("When a tap is unclear").             |
| `zones`             | —          | Per spot: `id`, `name`, `action`, `doubleAction`, `enabled`, `samples`. |

Actions are tagged JSON, e.g. `{"openApp":{"_0":"/Applications/Safari.app"}}`,
`{"shortcut":{"_0":"Focus"}}` or `{"volumeUp":{}}`.

## Project layout

```
touchmac/
├── app/                          # the macOS app (SwiftPM, no Xcode project)
│   ├── Package.swift             # 4 targets, macOS 14+, Swift 5 language mode
│   ├── make_app.sh               # release build → build/TouchMac.app; signs and notarizes with SIGN_ID
│   ├── Info.plist, TouchMac.entitlements, AppIcon.icns
│   ├── tools/make_icon.swift     # renders the app icon
│   └── Sources/
│       ├── TouchMacCore/         # no UI, tested
│       │   ├── MotionSensor.swift #  the hidden HID devices, for the app and the helper
│       │   ├── TapEngine.swift   #   onset detection, features
│       │   ├── Classifier.swift  #   discriminant analysis, reports, outlier pruning
│       │   ├── TapGrouper.swift  #   single / double tap
│       │   └── Model.swift       #   config, spots, actions (lenient Codable)
│       ├── touchmacd/main.swift  # root helper for earlier macOS: sensor → Unix socket
│       ├── selftest/             # deterministic replay, limits, real-tap fixture
│       └── TouchMac/             # SwiftUI app
│           ├── AppState.swift    #   sensor → engine → classifier → gestures → actions
│           ├── Training.swift    #   calibration and accuracy check
│           ├── SensorClient.swift, ActionRunner.swift, Helper.swift, Updater.swift
│           ├── Snapshot.swift    #   --snapshot <dir>: every screen to PNG, demo data
│           ├── Design/           #   tokens, desk map, live signal
│           └── Views/            #   desk, inspector, training, activity, settings, welcome, menu
├── docs/                         # product website (GitHub Pages), screens/
├── scripts/                      # update signing setup, appcast writer
├── .github/workflows/            # ci (lint, test, build), release, PR title
├── package.json                  # lint and format tools, git hooks
├── touchmac.py, test_touchmac.py # earlier Python CLI prototype + its tests
└── README.md
```

## Verification

```sh
cd app
swift run selftest              # no hardware needed
swift run -c release selftest   # same checks; they use precondition, so they stay on
python3 ../test_touchmac.py     # Python prototype's detector tests
```

`selftest` replays the 60 recorded taps of an M1 Pro as full sensor streams, 20 times each, with noise
and with late, bursty delivery. It fails when one tap is missed or counted twice, when a tap is known
later than 110 ms after it began (99th percentile), or when delivery changes a result. It also covers
steady vibration, moving the Mac, sleep gaps, the gyroscope's rest offset, every double-tap spacing from
160 to 600 ms, wrong-zone limits on the recorded taps, and config upgrades.

These are synthetic streams around recorded features. The accuracy on **your** desk is what
**Check Accuracy** measures.

## Troubleshooting

**Does my Mac have the sensor?**

```sh
ioreg -c AppleSPUHIDDevice -r -d1 | grep -c PrimaryUsage
```

Non-zero → present. Intel Macs and the M1 (non-Pro) MacBook Air/Pro 13" don't
expose it.

**"No data from the motion sensor"** — choose Restart Sensor. With the helper, Settings → Sensor → Show Log
opens `/var/log/touchmacd.log`: "no SPU accel/gyro devices" means your model does not have the sensor.

**Taps detected but wrong spot** — run Check Accuracy, then Learn From These Taps. Move spots that are
mixed up further apart, remove one, or choose three spots in Settings → General. In Settings → Detection,
"Be careful" ignores more unclear taps.

**Typing or the trackpad triggers taps** — keep _Ignore typing and clicking_ on,
and raise _Tap strength_.

**Nothing detected** — watch the live signal in Settings → Detection while you
tap. If the bars stay inside the dashed lines, lower _Tap strength_.

**An action does nothing** — the Activity page shows why (for example a
missing permission or an app that moved).

**Build fails with "plugin for module 'SwiftUIMacros' not found"** — the
Command Line Tools 27 SDK lacks SwiftUI's macro plugin. `make_app.sh` falls
back to the 26 SDK the tools also ship. With plain `swift build`, run
`SDKROOT=$(xcode-select -p)/SDKs/MacOSX26.sdk swift build`, or use Xcode.

**macOS says it cannot verify TouchMac** — the release is not notarized. Follow the steps under
[Download](#download).

**Remove everything** — Settings → Sensor → Uninstall (if a helper is installed), then delete the app
and `~/Library/Application Support/TouchMac`.

## Known limitations

- Accuracy depends on the desk, the spots and how evenly you tap. Three spots on three sides are the
  most reliable. Near and far on the same side differ mostly in strength.
- A hard bump of the MacBook or the desk can still look like a tap. In 25 minutes of ordinary use of
  one Mac, 9 to 17 bumps passed the tap filter, before zone matching.
- Calibration belongs to one desk. Calibrate again when you move.
- The `.app` is ad-hoc signed, not notarized, so the first open needs a step in System Settings
  (see [Download](#download)). macOS ties privacy permissions to the signature, so after an update
  you may need to grant them again.
- Media keys use a synthesized system event and need Accessibility permission.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, the commit convention and how
releases work. Please follow the [code of conduct](CODE_OF_CONDUCT.md).
Security reports: [SECURITY.md](SECURITY.md). Does TouchMac work on your Mac?
[Send a hardware report](https://github.com/SuzalShrestha/touchmac/issues/new?template=hardware.yml).

## License

MIT — see [LICENSE](LICENSE).

Prototype by [Sujal Shrestha](https://github.com/SuzalShrestha). Sensor
reverse-engineering credit to
[Olivier Bourbonnais](https://github.com/olvvier/apple-silicon-accelerometer)
(macimu) — the helper's report parsing follows his documented format.
