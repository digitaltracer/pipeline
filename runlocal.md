# Running Pipeline Locally

## Prerequisites

- **macOS**: 14.0 (Sonoma) or later
- **Xcode**: 15.0 or later
- **Apple ID**: Required for signing (free account works for development)
- **Apple Developer Account**: Required for CloudKit/iCloud sync (optional for local-only use)

## Quick Start

### 1. Open the Project

```bash
open Pipeline/Pipeline.xcodeproj
```

Or open Xcode and select File > Open, then navigate to `Pipeline/Pipeline.xcodeproj`.

### 2. Configure Signing

1. Select the **Pipeline** project in the navigator (blue icon at top)
2. Select the **Pipeline** target
3. Go to **Signing & Capabilities** tab
4. Check **Automatically manage signing**
5. Select your **Team** (your Apple ID)
6. Xcode will create a provisioning profile

### 3. Run on macOS

1. Select **My Mac** from the device dropdown (top of Xcode)
2. Press **Cmd+R** or click the Play button
3. The app will build and launch

If you are testing the Chrome extension from an Xcode **Debug** build, this macOS build also refreshes the per-user Chrome native messaging manifest automatically. Reload the unpacked extension once in `chrome://extensions` after pulling extension changes.

### 4. Run on iOS Simulator

1. Select an iOS simulator from the device dropdown (e.g., "iPhone 15 Pro")
2. Press **Cmd+R** or click the Play button
3. The simulator will launch with the app

### 5. Test Discover Background Checks on macOS (Optional)

Background checks run the embedded native host as a login item, so they need a signed build: use the Cmd+R build from step 3 (automatic signing), not a `CODE_SIGNING_ALLOWED=NO` command-line build. Running it from `/Applications` avoids a stale path after later builds.

1. Launch Pipeline once so it shares its Discover settings, then turn on **Check for new jobs in the background** in Settings > Search profile, under Background checks.
2. If the row says it's waiting for approval, click **Open Login Items** and allow Pipeline.
3. Quit Pipeline and force a run:

   ```bash
   launchctl kickstart -k gui/$(id -u)/io.github.digitaltracer.pipeline.discovery
   launchctl print gui/$(id -u)/io.github.digitaltracer.pipeline.discovery | grep "last exit code"
   ```

   Exit code 0 covers "ran", "not due", "another run in progress" and "nothing to check"; anything else means the run failed. launchd discards the job's output, so to see the one-line summary, run the same mode from Terminal:

   ```bash
   "/Applications/Pipeline.app/Contents/MacOS/PipelineNativeHost" --discovery-run
   ```

   A run only fetches when the shared 12-hour throttle has passed or a job alert is waiting; otherwise it prints `Pipeline discovery: not due`.
4. Reopen Pipeline and check Discover for the new postings. Turning the setting off unregisters the login item, and `launchctl print` then reports the service isn't found.

## iCloud Sync Setup (Optional)

To enable data sync between devices:

### 1. Enable iCloud Capability

1. Select the Pipeline target > **Signing & Capabilities**
2. Click **+ Capability**
3. Add **iCloud**
4. Check **CloudKit**
5. Click the **+** under Containers and create: `iCloud.com.pipeline.app`
   - Or use your own identifier, and change it in the code as described in the next step

### 2. Update Container Identifier

If using a different container ID, update `PipelineKit/Sources/PipelineKit/Utilities/Constants.swift`:

```swift
public enum iCloud {
    public static let containerID = "iCloud.com.YOUR_CONTAINER_ID"
    // leave the other values as they are
}
```

The same ID is listed in `Pipeline/Pipeline.CloudKit.entitlements` (Mac) and `Pipeline/Pipeline.CloudKit.iOS.entitlements` (iPhone). Change it there too.

### 3. Turn on Sync in App Settings

1. Launch Pipeline
2. Open **Settings** (on iPhone, the settings list is in the Toolkit section)
3. Open **Privacy and sync**
4. Under iCloud sync, turn on **Sync with iCloud**
5. Restart the app to apply the change

### 4. Enable Push Notifications (for sync)

The iOS target already declares the push entitlement and the remote notification background mode. With automatic signing Xcode adds the Push Notifications capability to the App ID on the first device build.

For macOS, add them by hand if you want changes pushed while the app is open:

1. Add **Push Notifications** capability
2. Add **Background Modes** capability
3. Check **Remote notifications**

## Running on Physical iOS Device

1. Connect your iPhone/iPad via USB
2. Select your device from the dropdown
3. Trust the computer on your device if prompted
4. Press **Cmd+R**
5. On first run, go to Settings > General > Device Management on your device and trust the developer certificate

## Configuration

### AI Parsing (Optional)

To use AI-powered job parsing:

1. Launch the app
2. Go to **Settings** (on Mac, Cmd+, or Settings in the sidebar; on iPhone, the Toolkit section)
3. Open **AI providers**
4. Choose your provider (OpenAI, Anthropic, Google Gemini, or Custom)
5. For Custom, enter the https address of a service that speaks the OpenAI chat API, for example `example.com/llm`
6. Paste your API key; it is checked straight away
7. Click **Add**, then choose a model for each job if one model shouldn't do them all

Get API keys from:
- OpenAI: https://platform.openai.com/api-keys
- Anthropic: https://console.anthropic.com/
- Google Gemini: https://makersuite.google.com/app/apikey

## Build Configurations

### Debug (Default)

- Faster builds
- Debug symbols included
- Assertions enabled
- Use for development

### Release

- Optimized for performance
- Smaller binary size
- Use for distribution

To switch: **Product > Scheme > Edit Scheme > Run > Build Configuration**

## Troubleshooting

### "Signing requires a development team"

1. Go to Signing & Capabilities
2. Select your Team (Apple ID)
3. If no team appears, add your Apple ID in Xcode > Settings > Accounts

### "No such module 'SwiftData'"

- Ensure deployment target is macOS 14.0+ / iOS 17.0+
- Clean build folder: **Cmd+Shift+K**
- Rebuild: **Cmd+B**

### "CloudKit: Not authenticated"

- Sign into iCloud on your Mac: System Settings > Apple ID
- Sign into iCloud on iOS: Settings > Apple ID
- Ensure CloudKit container exists in Apple Developer portal

### App crashes on launch

1. Check Console.app for crash logs
2. Clean build folder: **Cmd+Shift+K**
3. Delete derived data: **Cmd+Shift+K** (hold Option for "Clean Build Folder")
4. Rebuild: **Cmd+B**

### SwiftData migration issues

If you change the model schema during development and the app can no longer open its store, start again with an empty one. The store is in the App Group folder, not inside the app.

On an iPhone or the simulator, delete the app. iOS removes the App Group folder, and the store with it, when the app is uninstalled:

```bash
xcrun simctl uninstall <simulator id> io.github.digitaltracer.pipeline
```

On Mac, deleting the app leaves the store in place. Quit Pipeline, then move the store files out of the App Group folder:

```bash
mkdir -p ~/Desktop/pipeline-store-backup
mv ~/Library/Group\ Containers/group.io.github.digitaltracer.pipeline/Pipeline.store* ~/Desktop/pipeline-store-backup/
# the store's companion folder for large attachments, if there is one
mv ~/Library/Group\ Containers/group.io.github.digitaltracer.pipeline/.Pipeline_SUPPORT ~/Desktop/pipeline-store-backup/ 2>/dev/null
```

This removes all Pipeline data stored on this Mac: applications, contacts, resumes and the rest. Deleting the files instead of moving them loses that data for good, so keep the backup folder until you are sure you don't need it. If iCloud sync is on, the next launch brings the synced data back. For a change to the Discover models, move `Discovery.store*` from the same folder as well.

Then rebuild and run.

### "Unable to load contents of file list"

1. Close Xcode
2. Delete `Pipeline/Pipeline.xcodeproj/project.xcworkspace/xcuserdata`
3. Reopen project

## Useful Commands

```bash
# Open project
open Pipeline/Pipeline.xcodeproj

# Build from command line (requires full Xcode, not just CLI tools)
cd Pipeline && xcodebuild -scheme Pipeline -destination 'platform=macOS' build

# Clean build
cd Pipeline && xcodebuild -scheme Pipeline clean

# List available simulators
xcrun simctl list devices

# Run on specific simulator
cd Pipeline && xcodebuild -scheme Pipeline -destination 'platform=iOS Simulator,name=iPhone 15 Pro' build
```

## Development Tips

### SwiftUI Previews

- Press **Cmd+Option+P** to resume previews
- Previews use in-memory data store (won't persist)
- Add sample data in preview providers for testing

### Hot Reload

- SwiftUI previews update automatically on save
- For full app, use **Cmd+R** to rebuild

### Debugging

- Set breakpoints by clicking line numbers
- Use **Cmd+Shift+Y** to show/hide debug console
- Print statements appear in console

### Memory/Performance

- Use **Cmd+I** to run with Instruments
- Profile for memory leaks, CPU usage, etc.

## File Locations

| Data | Location |
|------|----------|
| SwiftData store (Mac) | `~/Library/Group Containers/group.io.github.digitaltracer.pipeline/Pipeline.store` |
| SwiftData store (iPhone simulator) | `Pipeline.store` in the App Group folder that `xcrun simctl get_app_container <simulator id> io.github.digitaltracer.pipeline groups` prints |
| Discover postings | `Discovery.store`, in the same folder as `Pipeline.store` |
| UserDefaults (Mac) | `~/Library/Containers/io.github.digitaltracer.pipeline/Data/Library/Preferences/` |
| UserDefaults (iPhone simulator) | `Library/Preferences/` in the folder that `xcrun simctl get_app_container <simulator id> io.github.digitaltracer.pipeline data` prints |
| Values shared with the extensions and the background check (queued captures, Discover settings) | `Library/Preferences/group.io.github.digitaltracer.pipeline.plist` in the App Group folder |
| Keychain | System Keychain (secure) |
| Logs | Console.app or `~/Library/Logs/` |

If the App Group can't be reached, as in an unsigned build, both stores fall back to `Pipeline/` in the app's Application Support folder.
