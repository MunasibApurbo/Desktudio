<p align="center"><img src="assets/icon.png" width="72" alt=""></p>
<h1 align="center">Desktudio</h1>

[**Download the 2.1 preview**](https://github.com/MunasibApurbo/Desktudio/releases/download/v2.1-preview.216/Desktudio-2.1.dmg) · Apple silicon · macOS 26 or later

This build hasn’t been notarized by Apple. [macOS may block it from opening.](https://support.apple.com/en-us/102445)

I wanted to remap a few keys on my Mac. Somehow I ended up modelling the whole desk.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/night.png">
  <img src="assets/day.png" width="100%" alt="Desktudio’s 3D desk with the numpad, keyboard and mouse arranged as they are on a real desk">
</picture>

Click a device to change how it works. Press <kbd>⌘ 0</kbd> to come back to the desk.

- **⌘ 1 · CZMAO DS21** — Give the four knobs different jobs in each profile.
- **⌘ 2 · Furycube E-68 PRO** — Remap keys, record macros and adjust the backlight.
- **⌘ 3 · MCHOSE G7** — Tune pointer speed, scrolling and button shortcuts.

On the DS21, standalone mode saves changes to the numpad. [Keep your original layout](HELP.md#before-changing-a-layout).

[Setup, privacy and uninstall](HELP.md) · [Releases](https://github.com/MunasibApurbo/Desktudio/releases) · [Report a bug](https://github.com/MunasibApurbo/Desktudio/issues/new/choose)

### Build from source

On an Apple silicon Mac with macOS 26 or later and Xcode 26 or later, run these commands in the repo.

```sh
bash Scripts/check-release.sh
open dist/Public/Desktudio.app
```

The script builds the app and runs offline checks. No hardware is required. The shared interface package lives in `Packages/MunasibSuiteUI`.

[MIT license](LICENSE) · [Asset credits](Resources/ASSET_CREDITS.md)
