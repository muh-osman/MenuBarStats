# MenuBarStats

![MenuBarStats in the macOS menu bar](docs/menubar.png)

A macOS menu bar app that shows live system stats:

- CPU usage and temperature
- GPU usage and temperature
- Memory usage and RAM temperature
- Network upload and download speed

Each reading updates every second. Upload is shown above the line and download is shown below it. Click the menu bar item to see the same values in more detail, then choose **Quit** to close the app.

## Download

Get the latest build from the [v1.0.0 release](https://github.com/muh-osman/MenuBarStats/releases/tag/v1.0.0):

1. Download `MenuBarStats.zip`.
2. Unzip it.
3. Open `MenuBarStats.app`.

If macOS blocks the first launch, right-click the app and choose **Open**.

## Requirements

- macOS 14 or later
- Xcode Command Line Tools, if you build from source

## Build and run

```bash
swift build -c release
./scripts/package.sh
open ./MenuBarStats.app
```

`package.sh` creates `MenuBarStats.app` in the project folder. The app runs only in the menu bar and does not appear in the Dock.
