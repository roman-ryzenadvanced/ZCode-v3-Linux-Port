# How the port works — technical deep-dive

This document explains *why* swapping v3's app code into a v2.13 Linux Electron
shell is safe and how the native-module ABI story holds together.

## 1. Electron app anatomy

An Electron application on disk is split into two layers:

```
/opt/ZCode/
├── zcode                      ← shell: Electron + Chromium runtime (platform ELF/Mach-O/PE)
├── libffmpeg.so               ← shell media libs (platform-specific)
├── libGLESv2.so, libEGL.so …  ← shell GPU libs (platform-specific)
├── locales/*.pak              ← Chromium locale data
└── resources/
    ├── app.asar               ← application code: platform-agnostic JS (ONE archive)
    ├── app.asar.unpacked/     ← native Node addons that can't live inside asar:
    │   └── node_modules/
    │       ├── node-pty/      ← terminal emulator (prebuilt per-platform .node)
    │       └── ssh2/          ← SSH client (prebuilt per-platform .node)
    ├── glm/                   ← GLM host adapter
    ├── model-providers/       ← (v3) model catalog JSON
    ├── tools/ripgrep/rg       ← bundled ripgrep binary (platform-specific)
    └── app-update.yml         ← electron-builder update feed URL
```

The **shell** is platform-specific. The **`app.asar` is pure JavaScript** and is
byte-identical conceptually across mac/win/linux builds (it's the same source
compiled once). The native addons in `app.asar.unpacked/` are platform-specific.

## 2. The version match that makes this safe

Node native addons (`.node` files) are compiled against a specific
`NODE_MODULE_VERSION` (the V8/Node ABI). Electron embeds its own Node, so each
Electron major version has a fixed `NODE_MODULE_VERSION`. A native addon compiled
for Electron N will only load under Electron N (unless rebuilt).

| Build | Electron | Chrome | `NODE_MODULE_VERSION` |
|-------|----------|--------|-----------------------|
| ZCode **v2.13.0 Linux** | **41.0.3** | 146.0.7680.80 | 134 |
| ZCode **v3.0.0 macOS**  | **41.0.3** | 146.0.7680.80 | 134 |
| ZCode **v3.0.0 Windows**| **41.0.3** | 146.0.7680.80 | 134 |

All three are Electron 41.0.3 → identical ABI. That means v2.13's prebuilt Linux
`node-pty`/`ssh2` addons load without complaint under v3's JavaScript.

This is also confirmed by the dependency versions in each build's `package.json`:

```jsonc
// v2.13.0 (Linux)
{ "dependencies": { "node-pty": "^1.0.0", "ssh2": "^1.16.0" } }

// v3.0.0 (mac/win) — identical
{ "dependencies": { "node-pty": "^1.0.0", "ssh2": "^1.16.0" } }
```

No `better-sqlite3`, no `keytar`, no `sharp` — the only native surface is
`node-pty` + `ssh2`, both of which ship Linux prebuilds in v2.13's
`app.asar.unpacked/`.

## 3. Why the mac-arm64 zip (not Windows) as the v3 source

Either would work for extracting `app.asar` (it's platform-agnostic JS). The
mac `.zip` is chosen because:

- It's a plain zip (trivial to extract on Linux), whereas the Windows build is a
  self-extracting NSIS `.exe` (harder to unpack).
- The macOS `Resources/` layout (`ZCode.app/Contents/Resources/`) maps 1:1 to the
  Linux `resources/` layout.
- `app.asar` inside is byte-for-byte the same JS regardless of source platform.

## 4. The `app.asar` vs `app.asar.unpacked` distinction

`app.asar` is a single concatenated archive (electron-builder's format). Code
inside it can `require()` normally — Electron patches Node's module loader to
read from the archive. **Native addons cannot live inside asar** (they must be
mmap-able real files), so electron-builder places them in a sibling
`app.asar.unpacked/` directory with the same internal path structure. When app
code does `require('node-pty')`, the loader finds the JS in asar but resolves the
`.node` binary from `app.asar.unpacked/node_modules/node-pty/...`.

This is exactly why we **keep v2.13's `app.asar.unpacked/`** but replace
`app.asar`: the new v3 JS references `node-pty`/`ssh2` at the same module paths,
and the Linux-native binaries are already sitting there from v2.13.

## 5. The `node-pty` prebuild layout

```
resources/app.asar.unpacked/node_modules/node-pty/
├── prebuilds/
│   ├── linux-x64/pty.node      ← USED on Linux x64
│   ├── linux-arm64/pty.node
│   ├── darwin-x64/pty.node
│   ├── darwin-arm64/pty.node
│   ├── win32-x64/{pty,conpty,conpty_console_list}.node
│   └── win32-arm64/…
├── build/Release/pty.node      ← legacy fallback path
└── bin/linux-x64-145/…         ← alternative resolution
```

`node-pty` uses Node's `prebuild-install` resolution: it picks the prebuild
matching `process.platform + process.arch`. On Linux x64 that's
`prebuilds/linux-x64/pty.node` — present in v2.13's deb. ✅

## 6. The oddly-aarch64 `sshcrypto.node`

Curiosity: in the v2.13 **amd64** deb, `ssh2`'s
`lib/protocol/crypto/build/Release/sshcrypto.node` is actually an **aarch64**
ELF (it won't load on x86-64). This is a packaging quirk upstream. It is
**harmless**: `ssh2` detects load failure and transparently falls back to its
pure-JavaScript crypto implementation (`lib/protocol/crypto.js`). SSH still
works; remote workspace connections are unaffected.

## 7. What v3 changed in `resources/glm/`

```
v2.13.0:  resources/glm/zcode-acp        ← native ELF binary (Linux)
v3.0.0:   resources/glm/zcode.cjs        ← Node script (#!/usr/bin/env node)
          resources/glm/packages/         ← bundled plugins:
            ├── skill-creator-plugin/
            ├── ios-simulator-plugin/
            ├── document-skills-plugin/
            └── android-emulator-plugin/
          resources/glm/.node-bundle-meta.json
```

v3's GLM host is now a portable Node script, so it runs on any platform with
Node on `PATH`. `/usr/bin/node` (or equivalent) must be installed — it is on
most desktop Linux systems. The v3 changelog notes the self-built agent core
replaces the previously bundled third-party agent adapters.

## 8. The update-feed mismatch (and why we keep the Linux one)

`app-update.yml` tells electron-builder's `electron-updater` where to poll for
new versions:

```yaml
# v2.13 (Linux) — KEEP
url: https://cdn.zcode-ai.com/zcode/electron/releases/update/linux/x64/

# v3 (mac) — do NOT copy
url: https://cdn.zcode-ai.com/zcode/electron/releases/update/mac/arm64/
```

If we copied v3's mac `app-update.yml`, the app would poll the mac feed, find
mac artifacts, and either offer a mac download or error out. Keeping v2.13's
means it polls the Linux feed — which still reports `2.13.0` as latest. Since
`3.0.0 > 2.13.0`, electron-updater correctly reports "already up to date" and
does nothing. Harmless, and correct behavior.

## 9. End-to-end verification evidence

After the port, the runtime log (`~/.zcode/v2/logs/<date>.log`) shows:

```
[arms] electron initialized env=prod version=3.0.0
[auto-update] initializing, current version: 3.0.0
[auto-update] already up to date (local=3.0.0, remote=2.13.0)
[host-log] … zcode-task.getTaskNativeSessionLogFile OK   ← GLM host answering RPC
[coding-plan-availability] … "plan_id":"zcode-v3-start-plan" … "app_version=3.0.0"
```

No `MODULE_NOT_FOUND`, no `was compiled against a different Node.js version`,
no native-module load errors. The V3 Start Plan entitlements (GLM-5.2 /
GLM-5-Turbo) fetch successfully through the v3.0.0-tagged API.
