# MacCheck

**A macOS menu bar app that shows how your Mac is doing and flags security and privacy events.**

Built with Swift 6 and SwiftUI.

![MacCheck home screen](screenshot.png)

## Features

### Performance
- CPU, memory, network and battery monitoring
- Live CPU and memory use in the menu bar
- Top process, with code signature status and Force Quit
- Storage check and Bluetooth device battery levels
- A list of apps and processes keeping the Mac awake

### Security and privacy
- Security checkup for FileVault, Gatekeeper, System Integrity Protection and the firewall
- Watchers for new LaunchAgents, USB drives and downloaded files
- Camera and microphone activity history
- Configurable alerts

### Convenience
- Home screen with an at-a-glance status
- Customizable appearance
- Global keyboard shortcut
- Weekly report
- First-launch walkthrough

## Technical highlights

| Area | Approach |
| --- | --- |
| Interface | SwiftUI and Swift Charts, hosted from a menu bar status item |
| System statistics | Mach host APIs and `getifaddrs` |
| Battery | IOKit |
| Code signatures | Security framework |
| System events | Dispatch file watching and the unified log |
| Network checks | `lsof`, used to flag unencrypted HTTP connections |

## Getting started

MacCheck targets macOS 27 or later on Apple silicon and is built with Xcode.

1. Clone this repository.
2. Open the `.xcodeproj` file in Xcode.
3. Select **My Mac** as the destination and press **Run**.
4. Look for MacCheck in the menu bar.

The app is not notarized, so a copy moved to another Mac may need approval in **System Settings → Privacy & Security**.

## Privacy

MacCheck is not sandboxed, because it reads system information and runs built-in macOS tools. It asks for permission to send notifications.

## Limitations

- MacCheck is a monitoring aid, not antivirus software.
- Camera or microphone activity may be listed as "Unknown app".
- Some details depend on what macOS and each connected device make available.

## How it was built

I built MacCheck with help from AI tools, including Gemini, Grok Build and Claude.
