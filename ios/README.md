# On-device iPad package

This directory contains the rootless iPadOS application and background service.
It is deliberately separate from the macOS/Python worker so the device package
cannot accidentally import a desktop-only dependency.

## Current milestone

Version `0.2.0~beta94` provides:

- a native SwiftUI iPad control app;
- a persistent `mobile` launch daemon;
- a fixed 256-MB worker memory budget, verified against the kernel before
  scanning; a narrowly scoped setuid helper can adjust only its root-owned
  organizer parent, never a caller-selected process or a shell command;
- atomic task checkpoints that retain verified totals across worker restarts,
  preserve Pause/Stop intent, and restart from read-only detail verification
  instead of replaying an erase, text input, or OK;
- whole-screen overlay precedence, so visible title/HP text underneath an
  appraisal trainer cannot be mistaken for an unobstructed detail page;
- stable species/HP proof when a location banner hides CP; newly visible CP
  requires three agreeing detail observations instead of replacing the
  baseline with a single post-Cancel OCR read;
- post-OK observations retain the fresh exact native field and whole-dialog
  button geometry; a dropped OK can be retried once only while the field
  remains exactly the target, with no repeated text input;
- local MCP health checks at `127.0.0.1:8090`;
- foreground verification and bounded screenshot/OCR requests;
- lightweight accessibility-only field confirmations that avoid redundant
  476 KB screenshots until the final pre-action observation;
- pixel-only appraisal sampling without redundant whole-screen OCR;
- safe recovery when a prior run leaves an exact generated nickname field open;
- next-item paging on calibrated upper-artwork lanes with the corrected
  right-to-left direction and proof before every bounded retry;
- focused post-Cancel detail OCR plus conservative recovery of equal-sided
  full-HP rows when Vision reads the slash as `1`;
- stateless local MCP tool calls so an expired long-running session cannot
  freeze an otherwise healthy device service;
- dynamic support for both the legacy 1366x1024 normalized HID surface and
  the fixed 1024x1366 coordinate space exposed after an MCP/SpringBoard reload;
- local MCP Traditional Chinese/English OCR with a calibrated detail crop;
- the same bundled exact Traditional Chinese species table and IV nickname
  generation rules as the desktop version;
- live preview, screen classification, status, counters, and OCR inspection;
- start from the current detail page, inspect-only, pause, resume, and stop commands;
- System/English/Chinese language and System/Light/Dark appearance settings.

The batch engine requires three independent matching detail and appraisal
frames, exact accessibility text in the edit field, and a second exact read
from the saved nickname before counting a rename. Transient observation misses
return to a read-only recovery checkpoint without replaying a write. Unsafe
conditions must not authorize a rename. The package is a beta until an uninterrupted
50-Pokémon on-device run is verified on the target iPad.

Do not run this scanner concurrently with an active Mac rename batch on the
same iPad: the two independent MCP clients would compete for screenshot and AX
resources. Installing the package alone does not start a scan.

## Build

Requirements:

- Apple silicon macOS 27 with Xcode, the macOS 27 SDK (used by the shared
  icon renderer), an iPhoneOS SDK, and Python 3.11+;
- Theos with Swift support;
- rootless target support.

Prepare the shared Python test/runtime dependencies before the first build:

```bash
python3 -m venv .venv
.venv/bin/python -m pip install -e .
```

Run from the repository root:

```bash
./scripts/build-ios-package.sh
```

The build script looks for an ignored `.toolchains/theos` checkout by default.
If Theos is installed elsewhere, provide its path:

```bash
THEOS=/path/to/theos ./scripts/build-ios-package.sh
```

The output is:

```text
ios/packages/com.tonytan.pogo-organizer_0.2.0~beta94_iphoneos-arm64.deb
```

The DEB uses gzip payload compression for compatibility with older rootless
`dpkg` builds. Theos installs every payload file below `/var/jb` and assigns the
package architecture `iphoneos-arm64`.

The build script then checks the DEB archive layout, executable maintainer
scripts, exact rootless prefix, required binaries/icons, and absence of
AppleDouble or extended tar entries without installing it.

## Install

Install the package with Sileo or from an iPad terminal:

```sh
dpkg -i /path/to/com.tonytan.pogo-organizer_0.2.0~beta94_iphoneos-arm64.deb
```

The post-install script registers the app and bootstraps
`com.tonytan.pogo-organizerd`. It does not reload SpringBoard and does not stop
Pokémon GO.

The package recommends the patched `com.witchan.ios-mcp` package but avoids a
hard version dependency. A missing or unhealthy MCP service is shown in the app
instead of making package installation fail.

## Files on the iPad

- `/var/jb/Applications/PokemonGOOrganizer.app`
- `/var/jb/usr/libexec/pogo-organizerd`
- `/var/jb/usr/libexec/pogo-memory-budget`
- `/var/jb/Library/LaunchDaemons/com.tonytan.pogo-organizerd.plist`
- `/var/mobile/Library/Application Support/PokemonGOOrganizer/`

The final directory contains settings, state, the latest preview, and the daemon
log. Removing the package intentionally leaves that user data available for
diagnosis and a future reinstall.

## Diagnosing a stopped run

Read `state.json` first; do not request parallel screenshots/AX/OCR while the
worker is active. `memory_budget_ready` must be true and `memory_budget_mb`
must be 256. The helper's successful startup log confirms both active and
inactive limits with a kernel read-back; a launchd proxy may still display its
cached 6-MB job default, so that display alone is not the live kernel limit.

`progress` retains completed totals; `continuous_current` resets after a
worker restart and is the uninterrupted-run acceptance counter. `worker_pid`,
`worker_restarts`, `batch_checkpoint`, and `batch_intent` distinguish slow
observations, restarts, and explicit Pause/Stop. A recovery rechecks the exact
current nickname and does not count the last completed card again. This
recovery never launches Pokémon GO or reopens a storage list.

`identity_expected` and `identity_observed` expose the concrete CP/HP and
measurement comparison. The engine's reason is retained while an observation
is in flight; `observation_started_at` distinguishes an ongoing MCP request
from a stalled transition.
