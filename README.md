# Night Signal

Night Signal is a free, open-source, standalone Apple Watch app for exploring sleep stages, overnight vitals, and personal trends. It reads the sleep and biometric samples already recorded by Apple Health and keeps its calculations, summaries, and history on the watch.

## Features

- Nightly sleep summary, personal baselines, and adaptive recommendations grounded in a bundled research library.
- Sleep stage durations, recorded interruptions, sleep efficiency and latency when supported by matching in-bed records.
- Time-aligned sleep stage, heart-rate, and respiratory-rate charts with Digital Crown scrubbing.
- HRV (RMSSD and SDNN), wrist temperature, breathing disturbances, and blood oxygen where available.
- Historical summaries and 7-, 30-, and 90-day trends.

## Install on your own Apple Watch for free

The app is installed directly from Xcode with your free Apple Account. A paid Apple Developer Program membership is unnecessary for this personal installation. An Apple Watch app installed this way remains in your watch's app list, and you can use it independently of your Mac.

### Requirements

- A Mac running Xcode 27.3 or later, with watchOS development support installed.
- An Apple Watch running watchOS 27.3 or later, paired with your iPhone. Night Signal was developed and tested on Apple Watch Series 12. Other compatible models may offer fewer biometric measurements.
- Your Apple Account and a Wi-Fi network that allows the Mac and watch to communicate. A home network is a good choice.

A watchOS simulator is optional for physical installation.

### 1. Download the project

Use the green **Code** button on GitHub and select **Download ZIP**, then unzip it. You can also clone the repository with Git.

```sh
git clone https://github.com/Fatblabs/night-signal.git
```

Open **Night Signal.xcodeproj** in Xcode by double-clicking that file in Finder. This opens the installable watch app target.

### 2. Set up free development signing

1. In Xcode, open **Xcode → Settings → Apple Accounts** and sign in with your Apple Account. Accept Apple's developer agreement if prompted.
2. Select the blue **Night Signal** project in the left navigator, then select the **Night Signal** target and open **Signing & Capabilities**.
3. Enable **Automatically manage signing** and choose your **Personal Team**.
4. Set a unique **Bundle Identifier**, such as `com.yourusername.nightsignal`, replacing `yourusername` with your own identifier. Keep this identifier for future updates. The HealthKit entitlement and read permissions are already configured in the project.

[Apple's signing and installation guide](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

### 3. Pair your Apple Watch with Xcode

1. Connect the Mac and watch to the same Wi-Fi network, keep the watch unlocked, and open **Xcode → Open Developer Tool → Device Hub**.
2. In Device Hub, select **+ → Pair Nearby Device…**, choose Apple Watch, and follow the prompts. Select the watch when it appears and enter the pairing code if requested.
3. If prompted, enable **Developer Mode** under **Settings → Privacy & Security** on the watch. Restart the watch, then confirm that you want to turn on Developer Mode. Follow any remaining trust and pairing prompts. The Developer Mode switch may appear only after you begin pairing in Device Hub.
4. Wait for the watch to show as paired and available.

When discovery or connectivity is unreliable, try a regular home Wi-Fi network. Keep both devices on that network and the watch awake during installation. [Apple's Device Hub guide](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub/) · [Developer Mode instructions](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device/)

### 4. Build, install and use the app

1. In the Xcode toolbar, select the **Night Signal** scheme and your physical Apple Watch from the run-destination menu.
2. If Xcode offers to register the device for your Personal Team, accept it.
3. Keep the watch unlocked and press **⌘R**. Xcode builds, signs, installs, and launches Night Signal.
4. On the watch, tap **Connect Health** and grant read access to the measurements you want to see. Enable sleep tracking in Apple Health and watch settings if needed.

Once installed, open Night Signal from the watch's app list.

### Updating to a new release

1. Save any local changes you want to keep, note your Personal Team and bundle identifier, and close the old project in Xcode.
2. **Delete the entire previous Night Signal project folder from your Mac** before downloading or cloning the new version from GitHub. Extract the new download into a clean folder.
3. Open the new **Night Signal.xcodeproj**, select the same Personal Team and bundle identifier, and press **⌘R** with your watch selected.

Keep the existing app installed on your watch so Xcode can update it in place and preserve its local history.

### Free signing expires every seven days

Apple's Personal Team provisioning profiles expire seven days after issuance. Reconnect the watch to Xcode and press **⌘R** again to renew the installation. Use the same Apple Account, team, and bundle identifier to update the existing app in place. This also applies when installing new versions of Night Signal. [Apple's Personal Team documentation](https://developer.apple.com/help/account/basics/about-your-developer-account/)

## Use Night Signal

Read the combined **Sleep summary** on the front page. Tap **Night details** for the sleep breakdown, vitals, and timeline, or tap the calendar to browse **History and trends**. Historical dates open the same summary layout with their dated recommendations.

Expand **Timeline**, scroll it into view, and tap the bottom scrub bar. Rotate the Digital Crown to inspect elapsed time. Touch the page to return the Crown to scrolling while retaining the selected readings.

For a demo, select **Preview sample data** in Settings or on the empty-data screen. Preview data is labeled, kept in memory, and excluded from personal history.

## Privacy and data availability

HealthKit access is read-only. All analysis, recommendation generation, and archived summaries stay on the watch. There is no account, server, or API key for Night Signal.

Features such as blood oxygen and breathing disturbances depend on setup, permissions, and which samples the watch can read. If HealthKit access cannot be confirmed on a refresh, Night Signal hides the affected readings and retains its protected archive. Routine refreshes query recent nights. The first and weekly refreshes query the full available window, as does **Refresh Health data** in Settings. Use **Clear app history** to start fresh, or **Reimport Health history** to read the previously available nights again.

## Summaries and sleep goals

- **Sleep summary** combines the night's baseline comparisons with recent patterns, progress on earlier recommendations and one actionable suggestion when justified. The local engine evaluates concurrent patterns independently and prioritizes them using frequency, magnitude, recency, coverage and corroborating observations.
- **Sleep goals** under Settings lets you set a preferred duration or bedtime. Targets adapt to recorded outcomes across recent nights. Three recent usable nights showing recovery can retire a recurring issue; stable, sufficient sleep does not generate a new timing goal by itself.
- **History** stores nightly recaps and actual recommendations for up to 90 days. Imported nights receive retrospective pattern reviews based on data available through that night. Clearing app history clears the saved guidance. Reimporting Health history rebuilds historical reviews from available samples.
- For workout context, allow **Workouts** in **Settings → Review Health access**. First-hour sleeping pulse is compared with previous nights without recorded late workouts. Repeated associations require usable readings and comparison data. The engine can also examine overlapping changes to sleeping heart rate, breathing rate, HRV, temperature, timing and continuity. Apple's breathing disturbance categories are evaluated separately.

The local decision engine uses personal statistical baselines and the outcomes of issued recommendations. Pattern thresholds, ranking weights and target adjustments are app heuristics. The bundled evidence library in [CoachingEvidence.swift](SleepCore/CoachingEvidence.swift), accessible under **Settings → Research sources**, contains 32 distinct peer-reviewed publications and five official guidance or regulatory sources grouped by duration, regularity, continuity, exercise, temperature, vitals, breathing, and measurement accuracy. Each entry includes its study type, publication, interpreted finding, and reference. The engine uses the evidence to guide selection of interventions, interpretation of associations, adequacy of measurement coverage and escalation of persistent concerns. All analysis and recommendation generation operate offline.

## Verify

Run the analysis tests on macOS with `swift test`. To build the watch app without signing, run:

```sh
xcodebuild -project 'Night Signal.xcodeproj' -scheme 'Night Signal' \
  -destination 'generic/platform=watchOS' -derivedDataPath /tmp/night-signal-build \
  CODE_SIGNING_ALLOWED=NO build
```

For device acceptance, compare a reported night with its recorded stage intervals and readings in Apple Health. Check a night with limited permissions, open the app again after a reading arrives or is deleted, then try the timeline and trends with the paired iPhone disconnected. With VoiceOver, check the timeline reading log, Crown inspection, and units in the nightly and trend views.

## License

Night Signal is available under the [MIT License](LICENSE).
