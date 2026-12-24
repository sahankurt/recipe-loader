# Recipe Loader

A free Mac app that sends film recipes to a Fujifilm X-T30 III over Bluetooth.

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
| Any other camera model | **Not supported. The app refuses to write to it.** |

The model check is deliberate. Other Fujifilm cameras store their settings differently, and writing this camera's layout to another model could scramble its settings.

## Other cameras

Only the X-T30 III is supported today, and the app will not write to anything else. This is not a switch that can simply be turned off: each Fujifilm body keeps its settings in its own layout. Between the few models that have been studied in the open, the position of the slot names, the checksum and even the codes for the film simulations all differ, and some bodies have four custom slots, not seven. Writing one camera's layout to another would put wrong values into its settings.

A model can be added once two things exist:

1. **Its layout, checked against a real camera.** That means settings files read from that model, compared with what the camera's own menu shows.
2. **An owner willing to test.** Someone has to confirm the app reads their slots correctly, then try a first send to a slot they don't mind losing.

If you own another Fujifilm body and want it supported, open an issue saying which model and firmware you have. Please **do not attach your camera's settings file publicly**: it can hold personal details such as the name in your copyright field, the camera's serial number and saved network names.

## How it tries to stay safe

- It only talks to a camera that identifies itself as an X-T30 III and whose settings file has exactly the expected size and header.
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

Get `Recipe-Loader-0.1.0.zip` from the [latest release](https://github.com/sahankurt/recipe-loader/releases/latest), unzip it, and move **Recipe Loader** to your Applications folder. It runs on Apple silicon and Intel Macs with macOS 14 or later. The Intel build has not been tried on an Intel Mac.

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
