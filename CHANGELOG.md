## Unreleased

- Fixed: ADB UI could stop at "Couldn't read your shell environment" on start-up with zsh setups (Powerlevel10k, oh-my-zsh and similar). It now asks your own login shell, and if that still fails it starts anyway with its own environment
- Fixed: a right-click on a file that no longer exists could open a second ADB UI window

## 0.0.23

- Right-click menu: "Install with ADB UI" on .apk files and "Send to Android with ADB UI" on any file or folder, from Finder (Quick Actions), File Explorer or your Linux file manager. Turn it on in Setup or Settings (built in on macOS). With several phones connected, ADB UI asks which one
- Open With ADB UI for .apk files, and dropping files on the Dock icon
- Dropping files that aren't APKs on the window now sends them to a folder you choose on the phone
