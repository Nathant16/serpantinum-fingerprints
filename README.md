# Fingerprints

[Russian instructions](README.ru.md)

A plugin for [Serpantinum](https://github.com/ilyamiro/serpantinum) that adds a
**Fingerprints** settings tab (under **Settings → Plugins → Fingerprints**),
like the one in Selion-dots.

![Fingerprints settings tab](preview.png)

## What it does

- Shows whether `fprintd` is installed. If it is missing, the tab shows an
  install card. **Install fprintd** opens Serpantinum's native polkit/password
  dialog; once the password is accepted, a terminal opens with live package
  installation output. The plugin detects `pacman`, `apt-get`, `dnf`, `zypper`,
  `xbps-install`, `apk` and `emerge` automatically (on NixOS it explains that
  the package has to be added manually).
- Shows whether a fingerprint reader is present and its name. When no reader is
  found, or `fprintd-list` fails, it shows the error instead of a fake reader.
- Turns fingerprint login on or off for the lock screen
  (`lockscreen.fingerprintEnabled` in the shell settings). The switch is shared
  with **Settings → Display → Lock screen** and is disabled with a notice when
  the `shell-settings` permission is not granted.
- Lists enrolled fingers, keeps the list expanded and lets you delete them even
  when fingerprint login is turned off.
- Enrolls a new finger in a native modal: choose a finger, start the scan,
  follow the stage progress bar and get feedback when the finger should be
  lifted, centred or pressed again.
- Cancels an unfinished enrolment cleanly (including the underlying
  `fprintd-enroll` process) when the modal or tab is closed, and shows a clear
  message when polkit authentication is cancelled or denied.
- Installation is orchestrated by the plugin's `Main.qml`, so it continues even
  if the Settings window is closed. When installation actually starts, the tab
  closes Settings so the terminal is fully visible.

The plugin changes no Serpantinum files. Turning it off removes the tab and
returns the stock settings. Installing `fprintd` is the only system change and
only happens when you press **Install fprintd**.

## Requirements

- Serpantinum with plugin settings tabs (`settingsTabs` / `SettingsTab`). It is
  in the current `master` and newer builds; the 2.8.0 release from before
  December 28, 2026 skips the tab and reports an unsupported contribution.
- `python3`
- `busctl` from systemd (optional; used to read the reader's name and stage
  count)
- A fingerprint reader supported by `fprintd`
- `fprintd` (`fprintd-list`, `fprintd-enroll`, `fprintd-delete`). If it is not
  installed yet, use **Install fprintd** in the tab; `pkexec` and Serpantinum's
  polkit agent are used to run the package manager with administrator rights.

On Arch Linux: `sudo pacman -S fprintd python`. On machines without a reader
the tab still opens and shows **No sensor detected**. On NixOS install `fprintd`
declaratively.

## Stock Serpantinum notes

- `fprintd` ships the default polkit policy: verification is allowed for the
  active session, while enrolling and deleting fingerprints require
  authentication. On stock Serpantinum, pressing **Start Scan** or deleting a
  finger therefore shows Serpantinum's native polkit password dialog first. The
  plugin does not install extra polkit rules and does not modify PAM files.
- The lock screen integration comes from Serpantinum itself (`/etc/pam.d/serpantinum`
  and the lock screen settings). The tab only manages the switch and enrolled
  fingers.

## Install

From the marketplace (after it is listed):

```sh
serpantinum plugin install nathant.fingerprints
```

Directly from this repository (unchecked):

```sh
serpantinum plugin install Nathant16/serpantinum-fingerprints
```

For local development:

```sh
git clone https://github.com/Nathant16/serpantinum-fingerprints.git
cd serpantinum-fingerprints
serpantinum plugin validate .
serpantinum plugin link .
```

After installing, open **Settings → Plugins → Fingerprints**, or:

```sh
serpantinum settings open plugins nathant.fingerprints/fingerprints
```

## Permissions

- `exec` **Run any program with your user rights** — runs the bundled
  `fingerprint_manager.py` helper, which calls `fprintd-list`,
  `fprintd-enroll`, `fprintd-delete`, `busctl`, and (only when you press
  **Install fprintd**) `pkexec` with the detected package manager and its fixed
  install arguments. The package manager is the only program run as root.
- `shell-settings` **Read and change the global shell settings** — reads and
  writes `lockscreen.fingerprintEnabled` when the master switch is toggled.

No network requests are made. The install flow writes a temporary log file in
the plugin runtime directory (as your user) so the terminal can follow the
package installation.

## How it works

- `FingerprintTab.qml` is the `SettingsTab` page. It adapts Selion-dots'
  `FingerprintTab.qml` to the plugin API (`SettingsTab`, `qs.reusables`), uses
  Serpantinum's native `SettingsBlob`, `SettingsGroup` and `SettingsRow`
  controls for the sensor state and registered fingerprints list, and uses
  `plugin.exec` for the short helper commands (status, list, delete). It checks
  the `exec` permission before running any helper or streaming process, checks
  `shell-settings` before changing the toggle, shows delete errors from the
  helper in the tab, and reports `fprintd-list` failures instead of pretending a
  reader was found. Failed sensor probes are retried automatically while the
  tab is open.
- `Main.qml` is the plugin entry point (`PluginMain`). It owns the install
  process and reports `installStage` / `installErrorCode` to the tab so closing
  the tab does not cancel a running installation.
- `FingerprintEnrollPopup.qml` is the enrolment modal, built with
  `qs.reusables`' `GuideModal` and native controls: centered in Settings, with a
  compact icon tile, stage progress bar, finger picker and subtle press/color
  transitions matching Serpantinum. It shows **Choose a finger** before the
  scan starts and switches to **Starting scanner...** / **Place your finger on
  the sensor** only once fprintd is actually waiting for a finger.
- `fingerprint_manager.py` is the helper used by Selion-dots, extended with a
  `status` / `install` flow and JSON progress for `fprintd-enroll`. It reads the
  real stage count from the reader, suppresses the Synaptics baseline
  calibration scan, and terminates `fprintd-enroll` when cancelled.
- Installation runs `pkexec <package-manager> <fixed arguments>` directly (no
  root helper script and no root writes into user folders). The helper captures
  the package manager output into the runtime log, opens the terminal once
  polkit authentication succeeds, and lets the terminal follow the log until
  the helper exits.

## Credits and license

- Plugin code: Copyright (C) 2026 Nathant.
- Adapted from [Selion-dots](https://github.com/Nathant16/Selion-dots)
  (`FingerprintTab.qml`, `FingerprintEnrollPopup.qml`,
  `fingerprint_manager.py`) and Serpantinum's
  reusable controls; Serpantinum is Copyright (C) 2026 Illia Miroshnichenko.

Licensed under the **GNU Affero General Public License version 3 or later**
(`AGPL-3.0-or-later`). See [LICENSE](LICENSE).
