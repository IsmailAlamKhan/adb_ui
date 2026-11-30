## 0.0.24

- Fixed: ADB UI could stop at "Couldn't read your shell environment" on start-up with zsh setups (Powerlevel10k, oh-my-zsh and similar). It now asks your own login shell, and if that still fails it starts anyway with its own environment
- Fixed: a right-click on a file that no longer exists could open a second ADB UI window
