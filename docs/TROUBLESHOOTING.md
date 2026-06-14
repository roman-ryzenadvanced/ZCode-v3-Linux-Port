# Troubleshooting

## "was compiled against a different Node.js version" / terminal pane blank

The v3 build you're porting has an Electron major that differs from your
installed Linux shell's Electron major, so the Linux `node-pty` prebuild fails
ABI.

Check:
```bash
strings /opt/ZCode/zcode | grep -oE "Electron/[0-9.]+" | head -1   # shell
strings /tmp/v3-extract/ZCode.app/Contents/Frameworks/Electron\ Framework.framework/Electron\ Framework \
  | grep -oE "Electron/[0-9.]+" | head -1                            # v3
```
Both must match to the major version. If they don't, this port won't work — wait
for an official Linux build or rebuild `node-pty` for the new ABI.

## App launches but shows "version 2.13.0"

The `app.asar` swap didn't take. Re-run:
```bash
sudo ./install.sh
```
or manually confirm `/opt/ZCode/resources/app.asar` is the v3 size (~187 MB).

## `glm` host fails to start / no GLM models

v3's GLM host is a Node script (`resources/glm/zcode.cjs`). Ensure Node is on
`PATH`:
```bash
which node || sudo apt-get install -y nodejs
```

## Checksum mismatch on the v3 zip

The v3.0.0 mac zip SHA-512 in `install.sh` is hardcoded. If Z.AI re-publishes the
artifact (rare) the checksum changes. Fetch the current one from the official mac
update feed:
```bash
curl -s https://cdn.zcode-ai.com/zcode/electron/releases/update/mac/arm64/latest-mac.yml | grep sha512
```
and update `V3_MAC_ZIP_SHA512` in `install.sh`.

## App won't launch at all (Linux missing shared libs)

Electron needs GTK, NSS, ATK, etc. Install the common runtime deps:
```bash
sudo apt-get install -y libnss3 libatk1.0-0 libatk-bridge2.0-0 \
  libcups2 libdrm2 libxkbcommon0 libxcomposite1 libxdamage1 \
  libxfixes3 libxrandr2 libgbm1 libasound2
```

## The in-app updater keeps trying to "downgrade" to 2.13

This is expected and harmless. The Linux feed's latest is 2.13.0, and
electron-updater sees `3.0.0 > 2.13.0` → reports "already up to date" and does
nothing. No action needed.

## Want to go back to stock v2.13

```bash
sudo ./revert.sh
```

## Logs location

```bash
ls -t ~/.zcode/v2/logs/*.log | head -1     # latest runtime log
```
