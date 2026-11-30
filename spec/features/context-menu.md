# Feature: Right-click menu (Install APK / Send to Android from the file manager)

**Status:** Shipped in 0.0.23 · **Code:** `lib/app/features/incoming/` (handoff, controller, shell
integration), `macos/Runner/AppDelegate.swift`, `macos/Runner/Info.plist`,
`Installers/installer.iss`, `lib/app/app.dart`
**Owner / requested by:** owner · **Last updated:** 2026-11-30

## Problem

To install an APK or copy a file to a phone, you open ADB UI, pick the device, click Install
or Push, and find the file again in a file picker. The file is usually already in front of
you in Finder / Explorer / Files.

## Behaviour

### What appears in the file manager

| Entry | Shown on | Does |
|-------|----------|------|
| **Install with ADB UI** | `.apk` files (one or many) | Installs them on a phone |
| **Send to Android with ADB UI** | any files or folders | Pushes them to a folder on a phone |

Per platform:

- **macOS:** Finder → right-click → **Quick Actions** (or **Services**) → the two entries
  (`NSServices` in `Info.plist`; the app is the service provider). They're available once the
  app has been opened from /Applications; macOS lets the user turn them off in System Settings
  → Keyboard → Keyboard Shortcuts → Services. Also: `.apk` is a document type the app opens
  (Viewer), so **Open With → ADB UI**, double-click (if chosen as default) and dropping files
  on the Dock icon all work: `.apk` files install, other files are sent.
- **Windows:** Explorer → right-click → the two entries (Windows 11: under **Show more
  options**; the compact menu needs a signed package, out of scope). Written to the current
  user's registry (`HKCU\Software\Classes`), no admin rights:
  - `SystemFileAssociations\.apk\shell\ADBUI.Install` → `"<exe>" --install "%1"`
  - `*\shell\ADBUI.Send` and `Directory\shell\ADBUI.Send` → `"<exe>" --send "%1"`
  - each with `MUIVerb` (label), `Icon` (`<exe>,0`) and `MultiSelectModel=Player`.
- **Linux:** files in the user's home, no root:
  - GNOME Files (Nautilus): `~/.local/share/nautilus/scripts/Install with ADB UI` and
    `…/Send to Android with ADB UI` (right-click → **Scripts**).
  - KDE Dolphin: `~/.local/share/kio/servicemenus/adb-ui.desktop` (executable).
  - Cinnamon Nemo: `~/.local/share/nemo/actions/adb-ui-install.nemo_action`,
    `adb-ui-send.nemo_action`.
  - `~/.local/share/applications/adb-ui.desktop` with
    `MimeType=application/vnd.android.package-archive;` so **Open With → ADB UI** works.
  - Thunar and others: not covered (see Out of scope).

### Turning it on and off (Windows, Linux)

Nothing is written to the system without the user's OK.

- **Setup & requirements** (also in onboarding step 2) gets an optional card **Right-click
  menu** (`RightClickMenuRow`, after the Optional requirements; not a `Requirement`, so the
  readiness ring doesn't count it) · purpose "Install APKs and send files to your phone from <Explorer / your file
  manager>." Status `Added` / `Not added`; button **Add** (and **Remove** when added). No
  consent dialog beyond the click: the row says exactly what it adds.
- **Settings → Setup** gets a switch **Right-click menu** with the same subtitle.
- macOS: the row shows `Built in` (success) with "Right-click a file in Finder → Quick
  Actions." and no button; the Settings switch is replaced by that line.
- The entries point at the running executable's path. If the app has moved since (e.g. a
  portable zip extracted elsewhere), the row shows `Needs updating` with **Update**.
- Uninstalling with the Windows installer removes the registry keys.

### What happens when an entry is used

1. **Handing over to a running ADB UI.** The OS starts the app with arguments
   (`--install <paths>`, `--send <paths>`, or bare paths from Open With / Dock drop). Before
   any window shows, the new process looks for a running ADB UI (see Handoff). If one
   answers, it passes the request on and exits; the running window comes to the front.
   Otherwise this process becomes the app and handles the request itself.
2. **Gathering.** Windows starts one process per selected file; requests of the same kind
   arriving within 600 ms are merged into one.
3. **Waiting for home.** If onboarding or Setup is showing, the request waits and runs when
   home opens.
4. **Which phone.**
   - No device online → toast "Connect a phone first" · "Then use <Install / Send> again."
     with **Add device**. The request is kept and offered again when a device connects:
     toast "Install app.apk on Pixel 10 Pro?" with **Install** / **Dismiss**.
   - One device online → that one.
   - More than one → dialog **"Install on which phone?"** / **"Send to which phone?"**,
     subtitle "app.apk" or "3 files", one radio row per online device (name + model +
     connection), the selected device pre-chosen; **Cancel** / **Install** or **Next**.
5. **Install:** the existing install flow (`AdbController._install`), so the profile picker
   appears on phones with a work profile. Non-APK files in an install request are ignored
   with a toast "Only .apk files can be installed".
6. **Send:** the device file browser opens in a new **send** mode at the last push folder:
   title "Send to <device>", a banner "Choose a folder for app.apk" / "…for 3 files", and the
   primary button **Send here** (pushes the files into the open folder, then closes). Cancel
   or Close sends nothing. Folders are pushed as folders (`adb push` copies recursively).
7. Everything runs through `AdbController`, so it shows in Activity with the usual toasts.

### Drop on the window (improvement)

Dropping files on the window today installs `.apk`s and refuses anything else. Now:
`.apk`s install as before; other files and folders go to the **send** flow (step 6) on the
selected device. A mixed drop does both, installs first.

## Handoff (single instance)

- The first ADB UI process starts listening right after logging is set up, before the slow
  start-up (`App.init`), so a launch during start-up also hands over; requests that arrive
  before `IncomingController` exists are kept and added after `init`.
- It listens on a loopback TCP port (`127.0.0.1`, random port) and
  writes `{port, token, pid}` to `<app support>/handoff.json` (file readable only by the
  user on macOS/Linux, `chmod 600`).
- A process started with file arguments reads that file, connects (300 ms timeout), sends
  one JSON line `{"token", "action": "install"|"send"|"open", "paths": [...]}`, waits for
  `ok`, and exits with code 0 before `runApp`, so no window appears. It also exits when the
  running app answers `no` (wrong token or no usable paths, e.g. the files were deleted):
  starting a second app then would take `handoff.json` over from the running one. If nothing answers (stale
  file), it carries on as the app and rewrites the file.
- The token is a random 32-byte hex string made at startup; messages without it are
  dropped. Paths must be absolute and exist, or they're dropped.
- macOS doesn't need this: LaunchServices keeps one instance and delivers files to it
  (`application(_:open:)` and the services), which forward to Dart over the
  `adb_ui/incoming` method channel. Arguments are still read on macOS for `open --args`.

## adb / process commands

| Command | Success when | Message | Re-runnable from queue? |
|---------|--------------|---------|-------------------------|
| `adb install …` | as today | as today | as today |
| `adb push <path> <folder>` | as today | as today | as today |
| `reg add/delete HKCU\Software\Classes\…` (Windows, quiet) | exit 0 | — | no |

## Data & persistence

- `IncomingRequest { IncomingAction action (install, send, open), List<String> paths }`;
  `parseIncomingArguments(List<String> args)` (pure, unit tested): `--install`/`--send`
  followed by paths; bare paths → `open` (split later: `.apk` → install, others → send).
- `mergeIncoming(List<IncomingRequest>)` (pure): same action → one request, paths de-duplicated.
- `incomingControllerProvider` (`StateNotifierProvider<IncomingController, List<IncomingRequest>>`):
  the pending queue; processed when home is showing.
- `ShellIntegration` (`abstract class` + per-platform `Impl`, `shellIntegrationProvider`):
  `status()` → `added | notAdded | outdated | builtIn | unsupported`, `add()`, `remove()`.
  Pure builders for the registry commands and Linux file contents (unit tested).
- No `LocalStorageKeys` entry: the status is read from the system each time.

## Files to touch

- New `lib/app/features/incoming/`: `incoming_model.dart`, `handoff.dart`,
  `incoming_controller.dart`, `shell_integration.dart`, `incoming_view.dart` (device picker),
  `incoming.dart` barrel; `features.dart`.
- `lib/main.dart` / `App.run(args)`: parse args, hand off, init the server.
- `home_shell.dart` (`ApkDropZone`: non-APK drops → send), `adb_controller.dart` (send flow),
  `adb_file_explorer_view.dart` (send mode).
- Setup: `setup_view.dart` (`RightClickMenuRow`); Settings: `settings_view.dart`
  (`_RightClickMenuTile`, a switch; on macOS a "Built in" line).
- macOS: `AppDelegate.swift` (open files, services provider, method channel), `Info.plist`
  (`CFBundleDocumentTypes`, `UTImportedTypeDeclarations` for `.apk`, `NSServices`).
- Windows: `Installers/installer.iss` (`[Registry]` uninstall cleanup).
- Specs: this file, `README.md`, `onboarding.md`, `settings.md`, `device-actions.md`,
  `file-explorer-transfer.md`, `desktop-shell.md`, `01-architecture.md`, `03-data-models.md`.

## Acceptance criteria

- [ ] macOS: right-click an `.apk` in Finder → Quick Actions → Install with ADB UI installs it
      (app running and not running).
- [ ] macOS: Send to Android on two files opens the folder chooser and pushes both.
- [ ] Windows: after **Add**, Explorer shows both entries; selecting 3 APKs installs all 3
      in one batch with one profile question.
- [ ] Linux (GNOME): Scripts → Install with ADB UI works.
- [ ] A second launch with files never shows a second window.
- [ ] Request during onboarding runs after Continue.
- [ ] Two phones: the "which phone" dialog appears; Cancel does nothing.
- [ ] Remove takes every entry away; the Windows uninstaller removes the keys.
- [ ] Unit tests: argument parsing, merging, registry/Linux file builders, handoff token check.

## As built (2026-11-30)

- Checked on macOS: the app builds with the new `Info.plist` (document types, imported `.apk`
  type, two `NSServices`) and `AppDelegate`; the socket handoff works end to end in a test
  with real sockets (`test/incoming_test.dart`). The menus themselves were not clicked in
  Finder, Explorer or a Linux file manager: Finder's Quick Actions need the app in
  /Applications, and Windows/Linux weren't available.
- Linux: a launch that hands over still flashes its window briefly. The Flutter Linux view
  only starts Dart once the window is realized, so the native side shows it before Dart can
  decide to exit.
- Windows: the window is created hidden and shown from Dart, so a handed-over launch never
  shows one.
- `IncomingController` is created lazily (the Setup card reads it only on a button press),
  because creating it starts watching the device list.

## Out of scope

- Windows 11 compact (top-level) context menu (needs an MSIX sparse package and signing).
- Thunar, Caja, Konqueror-only menus; Linux AppImage/Flatpak paths.
- "Send to" picking a device from the menu itself (submenus per device).

## Open questions

None.
