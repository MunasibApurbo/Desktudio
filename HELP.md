# Desktudio on your Mac

Open the disk image and drag Desktudio to Applications. Start it from there. Click your device on the desk. Press **⌘0** to return.

## Before changing a layout

Connect the DS21 over USB. Standalone mode saves profile changes to the numpad, where they stay after you quit or uninstall. Keep a copy of `~/Library/Application Support/Desktudio/DS21-before-modes.json` somewhere safe. If the backup check fails, leave the layout alone and check your connection and available storage.

Use USB or the 2.4 GHz receiver to edit the E-68 PRO. Bluetooth supports battery readings and key tests. Mouse adjustments run on your Mac.

## Privacy

Open **Settings → Permissions** to see what’s enabled. Grant access as you need it.

- Accessibility and Input Monitoring support remapping, snippets and app-assisted numpad controls.
- Bluetooth helps read battery levels. Automation lets assigned controls operate other apps.
- Screen Glow samples display colours. Sound Wave uses system audio for lighting.
- The virtual monitor can show your wallpaper. Check it before sharing a screenshot.

## Remove Desktudio

Turn off **Launch at login** and **Background helper** under **Settings → General**. Quit from the menu bar, then move Desktudio from Applications to the Trash. Keep your device backup. You can revoke permissions in **System Settings → Privacy & Security**.

## Updates and support

**Settings → General → Updates** checks the latest public release on GitHub. Automatic checks are off by default. If enabled, the app checks at launch or activation at most once a day. GitHub receives a network request that includes your IP address and the app name. It does not include your files or diagnostics. You decide when to download and install.

**Support → Copy Version Details** copies only the app name, version, build and macOS version. GitHub issues are public. Leave out personal details and full logs.
