# MenuBarStats

![MenuBarStats in the macOS menu bar](docs/menubar.png)

A macOS menu bar app that shows live system stats:

- CPU usage and temperature
- GPU usage and temperature
- Memory usage and RAM temperature
- Network download and upload speed

Each reading updates every second. Click the menu bar item to see the same values in more detail, then choose **Quit** to close the app.

## Requirements

- macOS 14 or later
- Xcode Command Line Tools

## Build and run

```bash
swift build -c release
./scripts/package.sh
open ./MenuBarStats.app
```

`package.sh` creates `MenuBarStats.app` in the project folder. The app runs only in the menu bar and does not appear in the Dock.
