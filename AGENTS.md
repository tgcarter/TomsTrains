Read [README.md](README.md) for the app overview and local setup.

# Tom’s Trains agent instructions

## Finishing app changes

- After making and testing app changes, build the `TomsTrains` scheme from `TomsTrains.xcodeproj` as a signed Debug build for a physical iOS device.
- Identify Tom’s paired iPhone in Xcode or with `xcrun devicectl list devices`. Install the build over the existing app with the same bundle identifier and launch it to verify it starts. Use Xcode Run or `xcrun devicectl device install app` followed by `xcrun devicectl device process launch`.
- Report whether the device build, install, and launch succeeded. If the phone is unavailable or locked, report which step is blocked.
