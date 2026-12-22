# MyMac guide

[项目首页](../README.md) · [Development](#development) · [Reset pairing](#reset-pairing)

## Mac controls and Shortcuts (development builds)

Build both ends from this checkout. The iPhone and Apple Watch each connect to
one nearby Mac over Bluetooth LE. Pair the watch separately, even if the phone
is already approved. An older approval needs a new **Allow** for system access.
All devices approved for system controls, including existing ones, can run
every current and future Mac shortcut. An approved phone can run system actions,
shortcuts and its authorized scripts while locked after the first unlock following a restart.

- On the iPhone, tap the Mac name to reconnect or forget it. **Trackpad**
  and **Remote** have separate entries on the home screen. Swipe from the leading edge
  to return to the previous screen. Remote keys commit on release. Sliding
  more than 10 points before a hold cancels the press. Hold an arrow, Space,
  brightness or volume for 350 ms to begin holding or repeating it. Open the
  Mac row for connection settings.
  On Mac, click the menu bar icon to check the connection, approve a pairing
  request or turn **Allow Remote Control** on or off. Choose **Settings…**
  (⌘,) to manage devices and Launch at Login under **General**.
  The isolated build uses a laptop
  and phone icon. Expand hidden menu bar items or reopen the running app in
  Finder to bring its settings window forward.
- Switching away from the phone app leaves an approved BLE session subscribed
  to status updates. Input stops. A background shortcut that needs to send a
  command connects with its automation credential. Returning after a link
  loss, process termination or a change of identity requires a fresh handshake.
- Open **Settings… → Permissions** on the Mac. If you have multiple
  builds, check the app path under **Troubleshooting**. Bluetooth connects devices. Accessibility enables locking, keyboard,
  trackpad, media keys and Spotlight. For Wi-Fi controls, choose **Request Access** under
  **Wi-Fi & Location** to see network names and scan. If previously denied,
  enable this copy in System Settings → Privacy & Security → Location Services.
- Automation is optional. For a script that controls another app, launch the
  target, select it under **Automation** and request access. macOS handles
  consent per target. Opening System Settings alone does not add an entry.
- The home screen groups volume and brightness in one section. Dragging
  writes absolute levels on the Mac without injecting extra keys. The Mac
  shows the system volume or brightness indicator near the bottom center
  when the system service is available.
  The phone sends the exact target on release for confirmation. The buttons
  beside both sliders send regular hardware keys.
  Brightness requires a built-in display with DisplayServices support.
  Open the device row for lock and display state. The bolt indicates
  external power, including a full battery or charging on hold.
- On the trackpad, tap the middle toolbar control for Mission Control or
  swipe across it to switch desktops. Keyboard and Spotlight appear over
  the trackpad. Tap outside either panel to dismiss it.
- Tap **Type to Siri** beside the lock button at the bottom of the home screen to open Siri on the unlocked Mac.
  Tap the microphone for on-device speech recognition without opening the keyboard.
  Pause to finish, then review the draft and tap Send. Tap the text to type instead.
  Leaving the field closes the matching Mac panel if it has no local draft. Enable Siri, Type to Siri and MyMac
  Accessibility access on the Mac. MyMac shows new text from supported
  Siri response cards. When Siri accepts an action and closes without
  a reply, the phone dismisses the empty field without retrying. For visual
  or spoken-only results, check the Mac.
  Opening Control Center pauses dictation and keeps the draft. During a BLE
  reconnect, you can keep typing. Send becomes available again after the same
  Mac authenticates and its controls refresh. A question still waiting to be
  sent returns to the field if it is empty. If you have started another draft,
  the previous question stays above it. If a submitted question loses its reply,
  check the Mac before sending again. MyMac never resends the question for you.
  Dismissing the field, backgrounding the app or changing Macs clears the conversation.
- In **Shortcuts**, filter by name using the search field below the title.
  Tap a card to run it immediately without input.
  Tap its ellipsis for optional text or JSON and an explicit Run button.
- Remote Unlock is off by default. On the Mac, go to **MyMac Settings →
  Remote Unlock**, enter the Mac login password locally and grant Accessibility
  access. This enables manual unlock for **all current and future paired
  iPhones and Apple Watches**, including when upgrading a Mac previously
  configured for one phone. Remove any untrusted devices before upgrading.
  Tap the closed padlock on iPhone or **Unlock Screen** on Apple Watch and
  authenticate on that device. Tap the open padlock on iPhone to lock
  immediately. The Mac needs to be awake and at the same user’s login
  screen with a secure password field. If the field cannot be identified,
  sign in locally. Removing one device leaves the others enabled. **Disable
  and Delete Password** and **Forget All Devices** both clear the saved password.
- Open **Wi-Fi** to scan nearby networks from the Mac. While the page is
  active it checks again every 15 seconds when idle. A checkmark indicates
  the current network. **Known Networks** shows nearby networks that match
  macOS profiles. Tap one to use its saved connection. Open networks join
  directly. The phone asks for a password for a new secured network.
  **Personal Hotspots** includes devices discovered through Instant Hotspot
  and visible networks that macOS identifies as saved personal hotspots.
  Tapping a discovered device wakes it. A saved-only hotspot uses its saved
  Wi-Fi connection and must already be broadcasting. Pull down to refresh.
  During a switch the Mac waits for two seconds of stable association before
  reporting success. Only one device can change Mac Wi-Fi at a time. If the
  result is unconfirmed, check the current network before trying again.
  MyMac never automatically reconnects to the previous network. Use
  **Other…** to enter a name manually.
  Tap the info button for read-only network details. On the connected
  network, tap IP Address under IPv6 or Configure DNS for the address list.
  Manage saved networks in macOS System Settings. MyMac no longer
  reads or updates its old preset store. Existing data is left untouched.
- Add **Mac Status** to the iPhone home screen or a rectangular watch face
  slot. Each widget emphasizes the Wi-Fi name or power state and shows
  battery and the last reported screen lock state. The medium phone widget
  also names the Mac. The watch keeps the snapshot time. Lock state comes
  from separate status reads and can be older than the network reading.
  A lock request alone cannot confirm it. Each device caches its own
  readings, and Bluetooth delivery and WidgetKit refresh can be delayed.
- On the watch, use lock, unlock, volume, Wi-Fi power, **Known Networks** or
  **Actions** to run a shortcut or approved script without dynamic input.
  Scanning all networks and joining new networks require the phone.

### Build a shortcut

In Shortcuts, search for **MyMac**. Update both apps for the new controls.

- In **Get Details of Mac**, tap **Device Name** to select one detail.
  The action returns the selected value as text. Volume, brightness and
  battery use 0–100 without a percent sign. Use **Get Numbers from Input**
  for numeric comparisons. Screen dimensions are in points. Boolean readings
  use localized Yes or No. An unavailable value returns empty text. Saved
  **Get Mac Status** actions retain their structured properties.
- **Set Mac Volume** accepts 0–100. A positive level also clears keyboard
  mute on the same output. Setting zero leaves the mute switch alone.
- **Set Mac Wi-Fi** opens with **Turn On** or **Turn Off**. Expand the card
  and change **Wi-Fi Mode** to **Toggle** to invert the Mac’s current power.
- **Scan Wi-Fi Networks Near Mac** returns the nearby networks directly.
  Connect **Choose from List** to the result, then pass the chosen item’s
  **Wi-Fi Name** to **Connect Mac to Wi-Fi Network**. Each item also exposes
  signal, security and known status. Replace old references to the enclosing
  **Wi-Fi Networks** property. When the response is full, the strongest
  networks are returned. Failure returns an empty list with a message.
- Omit the password to use saved credentials or join an open network.
  Expand the card to enter a password. Sharing the shortcut may share that
  password. For Personal Hotspot, enable it on the phone first and wait
  for the network to become visible. On an unlocked Mac with Accessibility,
  saved networks use the same Wi-Fi menu selection as the app. Success
  confirms association with the specified network. It does not guarantee
  Internet access or captive portal sign-in. Check the Mac before retrying
  an unknown result. MyMac never resubmits a join automatically.

Control and script actions expose **Success**, **Status** and **Error Message**.
For **Lock Mac**, success means the lock request was sent. If the OS refuses
to launch the intent or terminates it, Shortcuts may receive no result.

### Run a Mac shortcut or script

Choose **Run Mac Shortcut or Script**, then select a shortcut from the paired
Mac. At launch the phone checks the catalog once after it connects. Opening
**Shortcuts** checks for additions and removals about every two seconds.
Artwork checks run between catalog requests, with a 15-second break after a full sweep. Leaving the page stops polling. It fetches missing icons first,
then checks cached fingerprints in batches of four, including offscreen items.
Only changed thumbnails are downloaded. In **Settings… → Permissions** on the Mac, select
**Shortcuts Events** under **Automation** and request access to enable icons.
The phone keeps cached icons or local symbols without this permission. macOS
can still require confirmation or access to an app used by a shortcut.
For local scripts, pair a device first. On the Mac, open
**Settings… → Shortcuts & Scripts → Add Script…** and choose
a device and a trusted zsh, Python 3 or AppleScript file. Grant input and
output only as needed. Supply plain text or
serialized JSON. Select **Output** to read the returned text directly. For a zsh round-trip test, a script containing just `cat` echoes
stdin. Input and output each allow 2 KiB including any newline, within the
3,000-byte encoded message limit. Local execution times out after 12 seconds.
Review actions carefully. They run as the Mac user, can have side effects
after a disconnect, and should treat input as untrusted data. Changed script
bytes require reauthorization. Shortcut IDs follow edits. To revoke access, open
**Settings… → General → Paired Devices** and click **Remove** next to the device.

## Reset Pairing

To remove access for every phone and watch and pair again:

1. On the Mac, choose **Settings… → General → Forget All Devices…** from the MyMac menu.
2. Confirm **Forget All Devices**. All saved device approvals are removed.
3. On the iPhone, tap the Mac name and choose **Reconnect**. Reconnect the watch separately.
4. On the Mac, compare codes and select **Allow** for each device you want to pair again. Reauthorize its scripts.

The reset works even when **Allow Remote Control** is off. It preserves the Mac's
identity, remote control setting, Launch at Login preference and Accessibility permission.
Turn **Allow Remote Control** back on before reconnecting if it was off. The iPhone normally
does not need **Forget Mac**, because the Mac's identity has not changed.
This resets MyMac approvals, not system Bluetooth bonds.

If the menu shows **Pairing Reset Failed…**, open it for details and retry
**Forget All Devices…**. Access stays blocked for the current app run until the
reset succeeds. Do not assume restarting clears approvals: a failed deletion
can leave them saved.


## Development

### Languages

English and Simplified Chinese follow system language preferences. On iPhone
use **Settings → Apps → MyMac → Language** for the app language. To add a language,
translate the same locale in `Localization/Localizable.xcstrings`,
`Localization/InfoPlist.xcstrings` and `SharedApp/AppShortcuts.xcstrings`.
Preserve format tokens and intent parameter names. Run
`python3 scripts/check-localizations.py` and rebuild with XcodeGen and Xcode.
Keep JSON keys and status codes stable. Translate display messages at the UI
boundary and preserve device names, SSIDs and script output verbatim.

### Architecture and builds

Shared, testable behavior lives in the Swift package under `Sources/`:
`RemoteProtocol` defines wire encodings, `RemoteSecurity` handles encrypted
sessions and Keychain trust, and `RemoteClientCore`/`RemoteServerCore` implement
the iPhone central and Mac peripheral. The SwiftUI shells are in `iOSApp/` and
`macApp/`. There is no Wi-Fi or Bonjour transport.

The package supports macOS 13, iOS 17 and watchOS 10. The apps target macOS 14,
iOS 17 and watchOS 10. `WatchApp/` and `SharedApp/` implement the watch app and
shared controller and intents. `StatusWidget/` contains both widgets.
Swift 6 strict concurrency is enabled. Both apps require Bluetooth permission;
Mac input injection also requires Accessibility access and a stable code identity.
The Mac app is a non-sandboxed, hardened-runtime menu-bar app.

```sh
swift build
swift test
swift test --filter RemoteSecurityTests
swift test --filter SecureHandshakeTests/testPinnedHandshakeAndKeyConfirmation

xcodegen generate
xcodebuild -project MyMac.xcodeproj -scheme MyMac-macOS \
  -configuration Debug -derivedDataPath .build/dd -quiet build
xcodebuild -project MyMac.xcodeproj -scheme MyMac-iOS \
  -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/dd -quiet build
xcodebuild -project MyMac.xcodeproj -scheme MyMac-watchOS \
  -configuration Debug -destination 'generic/platform=watchOS Simulator' -derivedDataPath .build/dd -quiet build
open .build/dd/Build/Products/Debug/MyMac.app
```

For manual unlock, compare the `screen-control` category on both devices.
The client logs authentication, activation, display recheck, BLE write and
receipt stages. A BLE acknowledgement alone does not confirm an unlock.
The isolated iPhone Debug build keeps up to 96 recent diagnostic entries
under `Library/Caches/MyMac-unlock.log` in the app container. Events exclude
credentials, device names, biometric data and request payloads.

For intermittent BLE loss, compare the iPhone `client` and Mac `server` events
under `com.altay.lazyremote` in Console. On the iPhone check the link duration,
foreground/background state, initial RSSI sample, write limits, system retry
flag and time to fresh approval. On the Mac compare subscription duration, time
since the last write, pending notifications and whether a request was executing.
Compare the timestamps with the Mac's `bluetoothd` connection events. A server
unsubscribe alone does not tell you which side ended the link. Keep typed text
and response content out of diagnostics.

`swift test` covers the package targets; filter by target, class, or
`ClassName/testMethodName`. There is no configured lint command.
`project.yml` is the XcodeGen source of truth, including app versions. Generate
before opening/building a fresh checkout and after changing project settings or
adding/removing app files. The Xcode project and target Info.plists are generated
and ignored; keep lasting configuration changes in `project.yml`.

For physical devices, set the signing team and provide profiles for the iPhone
app, watch app and their two extensions. Use a common App Group for the four
targets. The project defaults to `LAZY_APP_ID=com.altay.lazyremote` and
`LAZY_STATUS_GROUP=group.$(LAZY_APP_ID).status`. Override these project settings
and `DEVELOPMENT_TEAM` for a local team. The four bundle IDs use the base ID
and suffixes `.status`, `.watchkitapp` and `.watchkitapp.status`. The Mac target
has a separate bundle ID and requires a stable signature for permission testing.
For compile-only checks append `CODE_SIGNING_ALLOWED=NO` to the build commands.

To keep an installed release running, create an ignored `Config/Local.xcconfig`
using your team's own identifiers. The file is included only by Debug builds.
The following example derives a separate Mac ID and widget group from the app ID.

```xcconfig
LAZY_TEAM = YOUR_TEAM_ID
LAZY_APP_ID = com.example.mymac.dev
LAZY_MAC_ID = $(LAZY_APP_ID).mac
LAZY_DISPLAY_NAME = MyMac
LAZY_ISOLATED_BUILD = YES
```

Run `xcodegen generate` and build both sides with the same configuration.
The isolated Mac advertises a separate BLE service and stores separate
approvals and credentials. Keep the phone app in the foreground and compare
the code with the **MyMac** window before choosing **Allow**.
If the connection expires, choose **Reconnect** after tapping the Mac name.
Release builds use `Config/Signing.xcconfig`. An identifier in a built plist
alone does not establish registration. Check the signed entitlements and
embedded provisioning profiles before testing shared widget data.

After pairing, the isolated iPhone Debug build supports a read-only device
check. Launch it with Xcode's environment variable `LAZY_VERIFY_INTENTS=1`
and `devicectl device process launch --no-activate --terminate-existing` to
test a cold background start. The app reads status, counts available actions,
scans nearby networks and passes a malformed action ID to exercise failure
handling, then reads status again. It stores only timing, app state, the
action count and outcomes under `IntentDiagnostics`
in the app's standard preferences. Test triggering from Shortcuts and from
the lock screen separately. Ordinary launches skip the check.

The retained `remotectl` harness exercises `keytest`, `swipe`, `serve`, and `send`
without a phone. Package it with `scripts/make-app.sh` before Mac injection tests:
a bare executable lacks the stable code identity needed for dependable events.
Its `serve --allow-new` option is for testing input-only clients. Use the Mac
app to approve a new phone or watch with system access.

Trackpad gain, direction, gestures, and phone-side momentum are tuned in
`Sources/RemoteClientCore/Resources/TrackpadTuning.json`, bundled with the client.
`RemoteClientCoreTests` covers this behavior. The Mac posts continuous scroll
events rather than calculating momentum.

Read [docs/secure-protocol.md](secure-protocol.md) before changing wire bytes,
handshake, trust, or transport. Builds and unit tests do not establish physical
secure-v2 BLE behavior or complete the documented release gates. Custom key mapping
and controlling multiple Macs simultaneously from one phone remain out of scope.

## Distribution

The Pages workflow copies `docs/assets/mymac-cover.png` and the recordings from
`readme-gifs/` into `site/`. The cover shows MyMac and the demos show the upstream
interface. The site links to source builds.
Use your own signing identities and provisioning profiles for distribution.
`scripts/release-mac.sh` produces a signed and notarized `MyMac.dmg` with a configured notarytool profile.
See the [release gates](secure-protocol.md#outstanding-release-gates) before distributing builds.
