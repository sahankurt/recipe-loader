# Recipe Loader

A free Mac app that sends film recipes to a Fujifilm camera over Bluetooth. Tested on the X-T30 III; other models are experimental.

Pick a recipe, click one of the camera's custom slots (C1–C7), and send. Several slots can go in one send. You can also write your own recipes.

## Use at your own risk

**This app changes settings on your camera. You use it entirely at your own risk.**

- It is an independent hobby project. It is not made, endorsed or supported by FUJIFILM or Fuji X Weekly.
- It comes with no warranty of any kind. If something goes wrong with your camera or its settings, that is on you, not on the authors.
- It writes through the camera's own backup-and-restore function, using a file format worked out by observation, not from official documentation. A firmware update could change that format.
- Before every send the app saves your camera's current settings to
  `~/Library/Application Support/Recipe Loader/Backups`. Keep those files.

If you are not comfortable with that, do not use it.

## What has and hasn't been tested

| | Status |
|---|---|
| X-T30 III, firmware 1.10, Bluetooth: read slots, send recipes, read back | Works on one camera |
| Undo after a send | Written, not yet tried on a camera |
| USB | Written, **never tried on a camera** |
| Any other camera model | **Experimental and untested.** See [Other cameras](#other-cameras) |

## Other cameras

**The app has only ever been tested on the X-T30 III. On any other model you are experimenting, and the risk is higher.**

When another model connects, the app stops and tells you it is untested. If you choose "Try Anyway", it carries on in an experimental mode. Read this first.

**Why it is risky.** Each Fujifilm body keeps its settings in its own layout. Between the few models that have been studied in the open, the position of the slot names, the checksum and even the codes for the film simulations all differ, and some bodies have four custom slots, not seven. The app only knows the X-T30 III's layout. On a different layout a send could put wrong values into a slot, or change a setting outside the slots.

**What still protects you in experimental mode**

- The settings file must have the same size and header as the X-T30 III's. A camera whose file is a different size cannot be read at all and is refused.
- Every slot must decode to values the app knows. One unknown byte and the app refuses to write.
- You are asked to compare what the app read with the camera's own EDIT/SAVE CUSTOM SETTING menu. **If anything differs, even slightly, the layout is not the same. Do not send.** This comparison is the real test.
- Your settings are backed up before every send, and Undo sends that untouched backup back.

**What does not protect you.** If the slots match but the checksum lives somewhere else on your model, the camera will most likely reject the send. That has not been observed on any model here, so treat it as unknown. Film simulation codes can also differ between models even when everything else matches, so check the film simulation on the camera after a send.

**If you try it,** start with one recipe into a slot you don't care about, check that slot on the camera, and only then go further.

**Tell us how it went.** Open an issue with your model, firmware and what happened, whether it worked or not. Please **do not attach your camera's settings file publicly**: it can hold personal details such as the name in your copyright field, the camera's serial number and saved network names.

## How it tries to stay safe

- It stops at any camera that isn't an X-T30 III and continues only if you choose to. The settings file must always have exactly the expected size and header.
- It reads the camera immediately before writing, and refuses if anything differs from what you were shown.
- It changes only the slots you chose, plus the file's checksum. Any other difference stops the send.
- After sending it reads the camera back and compares.
- It refuses values it cannot confirm for this camera (currently Color −2, −3 and −4), empty slots, and slots holding something it cannot read.
- D-Range Priority is always sent as Off; the app tells you when a recipe wants it on.

## Where the recipes come from

Recipes are not included in this project. The app loads them when you use it from [Fuji X Weekly](https://fujixweekly.com/recipes/), by Ritchie Roesch, one page at a time and only when you open a recipe.

Every recipe in the app links back to its original page. The recipes belong to their author. If you like one, visit the site.

You can also write your own recipes in the app; those stay on your Mac.

## How the camera side was worked out

Fujifilm does not document how settings are stored or transferred. The details here come from the open-source [FujiKit](https://github.com/maam00/fujikit) protocol notes, from studying how an existing recipe app talks to this camera, and from comparing settings files saved by a real X-T30 III. Anything that could not be confirmed on the camera is refused, not guessed.

## Download

Get the zip from the [latest release](https://github.com/sahankurt/recipe-loader/releases/latest), unzip it, and move **Recipe Loader** to your Applications folder. It runs on Apple silicon and Intel Macs with macOS 14 or later. The Intel build has not been tried on an Intel Mac.

The app is not signed with an Apple Developer ID, so macOS will refuse to open it the first time and say it cannot check it for malicious software. If you decide to trust it:

1. Try to open the app once, then close the warning.
2. Open **System Settings › Privacy & Security** and scroll down to the message about Recipe Loader.
3. Click **Open Anyway** and confirm.

If you would rather not do that, build it yourself from the source below. The result is the same app.

## Build

Requires macOS 14 or later and Xcode (for the Swift toolchain).

```bash
./make-app.sh
```

That produces `Recipe Loader.app` in this folder. The first time you connect, macOS asks for Bluetooth permission.

Run the tests with:

```bash
swift test
```

`slotcheck` is a small command-line tool that rehearses an edit on a saved settings file without touching a camera:

```bash
swift run slotcheck "path/to/settings.fujibackup"
```

## License

MIT. See [LICENSE](LICENSE).
