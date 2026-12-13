# Implementation and verification

## Reproduce locally

Run these in the project directory on Apple silicon with the macOS 27.2 command-line SDK used here.

| Command | Work |
| --- | --- |
| `Scripts/verify.sh` | Check references and plists, run the suite, link the Catalyst compatibility build and build the Mac bundle. |
| `Scripts/test.sh` | Run the standalone Swift harness in a logged-in, unlocked Mac session. No screen capture or posting of keyboard and mouse events. |
| `Scripts/build-mac.sh` | Build an ad-hoc compile check in Build. Use the signed Xcode scheme for pairing. |
| `Scripts/check-duo.sh` | Compile and link phone sources for arm64 Catalyst. The output is an SDK check. |
| `Scripts/check-xcode.sh` | Run real unsigned iOS, Mac and simulator builds after Xcode is installed. |
| `python3 Scripts/project.py` | Regenerate the checked-in project, Info files and schemes. Only needed when changing source membership. Update the generator first if retaining custom project settings. |

The tests use synthetic pixels with known colours, an actual VideoToolbox encode and decode, QR generation and decoding, PCM conversion, a stub speaker, a simulated screen catalog and isolated loopback connections. One test uses the production Client against a scripted peer. Another enrols the production Client with two production Host instances using empty capture catalogs. The suite checks an incorrect TLS key, approval number agreement, credential rotation, a large stale packet, frame credits, stale control rejection, draft isolation, ten stream changes, ten host switches and revocation. Input is inspected as messages. The test cannot establish that macOS accepted an event or that a Duo rendered the picture.

## App Store export compliance

The account holder classifies Tilt’s current iOS encryption as **exempt from App Store Connect encryption documentation**. Tilt uses Apple’s Network and Security frameworks for TLS and Apple CryptoKit for the encrypted channel described below. The app supplies its own pairing protocol and uses the system implementations of the cryptographic algorithms.

For iOS 1.0 builds 16 and 17, the declaration was recorded directly in App Store Connect as `usesNonExemptEncryption = false`. For subsequent builds, `Scripts/project.py` writes the Boolean `ITSAppUsesNonExemptEncryption = false` into `Config/Duo.plist`. The project check verifies that setting. This declaration leaves encryption enabled. Review it when changing the protocol, cryptographic dependencies or their implementation.

See [Apple’s Info.plist reference](https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption) and [encryption documentation table](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption/).

## Touch input

The Duo uses the available keyboard height in each pose. Like Scribe’s [key resolver](https://github.com/thevarsek/nanthai-scribe/blob/main/iOS/Keyboard/TypingKeyResolver.swift) and [touch tracker](https://github.com/thevarsek/nanthai-scribe/blob/main/iOS/Keyboard/TypingTouchTracker.swift), Tilt separates visible caps from hit areas and preserves touch-down order. Direct typing has no language model or text history. Repeat is limited to unmodified character deletion because the remote text context is unknown.

The full-screen picture and both trackpad sizes share one gesture classifier. A third contact cancels the gesture until all fingers lift. The classifier never sends a keystroke. Desktop buttons release any active gesture before sending one Control–arrow shortcut. Keyboard and pointer events have independent sources. Arrow events retain the Fn and numeric pad flags that Quartz adds for shortcut matching. Key-up clears the requested modifiers. Pointer and scroll events carry no modifiers. Two-finger scrolling uses continuous pixel events with began, changed and ended phases. A release or idle timeout closes the scroll. These events do not register a virtual trackpad. Pinching changes the local viewport. The existing wire messages and saved quality strings are compatible with 0.2.2.

Full-screen primary taps can carry an optional request ID. After a short delay, the Mac checks the frontmost app’s focused accessibility element, role, bounds, enabled state and whether its value is writable. This check never copies the field value or selection. Only a Boolean and the stream and request IDs return to the phone. The phone accepts the latest reply for up to 1.4 seconds. Switching sources, lag, rotation or dismissal invalidate pending requests. The optional directFocus request replaces focus. Mixed builds still deliver clicks but skip automatic opening, since earlier Duo versions used the response to open a visible editor.

A positive editability hint only opens the direct keyboard. Tilt never classifies fields by password status. The globe and Compose a draft open a visible iOS text field backed by the per-Mac Write draft. Local corrections and interim dictation stay on Duo. Insert validates the whole line before queueing it. A local enqueue does not acknowledge delivery. All direct keyboard sessions use a secure iOS receiver with text checking disabled. Rejected input is discarded with a generic notice and never copied to Write. Direct Return needs confirmation. A new click invalidates both kinds of editor. Starting composition switches a listening stream to silent video before focus to avoid resetting the editor on a playback interruption.

## Design and onboarding

Both apps use [Edge’s NanthPrimary](https://github.com/thevarsek/nanthai-edge/blob/main/NanthAi-Edge/NanthAi-Edge/Assets.xcassets/NanthPrimary.colorset/Contents.json) (#FF6B3D) for primary fills on white and [Scribe’s compiled coral](https://github.com/thevarsek/nanthai-scribe/blob/main/Sources/ScribeUI/Brand.swift) (#FF7A59) on dark surfaces. Tilt chooses between them by appearance. Edge defaults to its orange in both appearances. [Scribe on iOS](https://github.com/thevarsek/nanthai-scribe/blob/main/iOS/App/ScribeApp.swift) and [Mac onboarding](https://github.com/thevarsek/nanthai-scribe/blob/main/Sources/ScribeMac/Onboarding.swift) use Brand.coral. Remote controls stay dark even when onboarding uses a light appearance.

Dark mode uses [NanthAi Studio’s palette](https://github.com/thevarsek/nanthai-edge/blob/main/web/src/styles/studio.css). The canvas is #080B10, the control deck is #0D1118, panels are #111620 and raised keys are #171E2B. [Scribe’s site](https://github.com/thevarsek/nanthai-scribe/blob/main/website/src/styles/brand.css) uses a similar #0A0E14 page background. The Mac companion, Duo setup, connection status and remote controls share these colours.

Small links on white and soft grey use #B33617 for contrast. Sky marks a live or confirmed connection. The Mac header uses a standard system divider. Amber indicates temporary modifier or drag state. Tests/Palette.swift checks the resolved primary fills and label contrast against light and dark surfaces.

Use `Scripts/snapshots.sh` to render the review images with SwiftUI on macOS. They use the shared design components, deck views and synthetic content. Static samples omit iPhone system chrome and use an illustrative remote image. No phone screenshots or live Mac data are captured.

On device, check the first-run path before granting any permissions. Test denied camera access, paste fallback, expired code, declined pairing, a Mac without Accessibility, returning after background, switching to a new Mac and access to the guide after dismissal. Also check Larger Text, light and dark appearance, Reduce Motion and VoiceOver. The lead illustration is onboarding artwork only. Canopy Fade is the selected mark.

## Ownership and trust

- Shared contains the wire types, layout functions, Network.framework transport, Keychain storage and H.264 decoder. Mac owns the listener, permission UI, ScreenCaptureKit capture and input posting. Duo owns route selection, composition, controller state, gestures, presentation and playback.
- A two-minute invitation carries a fresh 256-bit PSK, UUID, port and optional routes. The Mac advertises an hourly HMAC-derived Bonjour name. The phone recognises adjacent time buckets. Invitation copying is local-only and concealed. Clearing checks ownership on approval, cancellation, timeout and normal quit. Clipboard managers may ignore hints.
- Network.framework pins TLS 1.2 PSK with AES-128-GCM. That outer cipher lacks forward secrecy. Protocol v2 requires a second, ephemeral CryptoKit X25519 exchange inside TLS on every connection. Peers exchange SHA-256 commitments before revealing keys. HKDF-SHA256 binds both ordered public keys and a TLS exporter. Separate labels derive comparison digits, a pairing key bound to the invitation ID and per-direction AES-256-GCM keys. Every packet uses an implicit ordered record counter. Framing lengths and timing remain visible. This custom composition needs independent cryptographic review before public distribution.
- A TLS-ready route cannot claim a session until its hello arrives. Each invitation allows three key reveals total, covering staggered connection routes. The Mac charges each attempt before revealing its ephemeral key. The user must confirm the digits on both devices, in either order, before the controller stores its key. The Mac cancels the invitation listener on host approval and keeps the digits visible until the controller responds or the original two-minute deadline expires. Build 18 adds these local checks without changing protocol v2, stored pairings or encryption algorithms. Use build 18 on both ends for both checks. Each device derives its own copy of the retained key. Only after the controller confirms storage does the Mac save and confirm. Retry or forget incomplete pairings. Version 2 uses a separate, device-only, unlocked data-protection Keychain item. There is no legacy fallback. Old records stay in their original stores until revoked in the old apps.
- Sharing starts manually unless the owner has opted into sharing on launch. Login registration is independent. Control defaults off and is remembered per pairing. Audio and window titles default off. Window selection limits video only. Each session is visible on the Mac. Use trusted LAN or Tailscale access with no public port forwarding. Port 43879 is preferred for new pairings. A busy saved port leaves Bonjour available on a temporary port. Free the saved port and restart sharing to restore direct access. The listener excludes loopback and cellular outside tests, preserves virtual network routes and caps pending connections globally and per source. Refresh, wake and display changes have separate limits.
- Hinge status drives closure. The initial fallback uses physical screen proportions until a hinge status arrives. Active division regions guide placement, with a midpoint split in flat portrait. A vertical division gets a side-by-side fallback. Confirm privacy during system transitions and app-switcher snapshots on hardware. See Apple's [reserved regions](https://developer.apple.com/documentation/uikit/uiview/reservedregion) and [hinge guidance](https://developer.apple.com/videos/play/tech-talks/111464/).
- Session lock and sleep events end control. Lock detection includes session dictionary and distributed notification behaviour that needs validation across macOS versions. Frame acknowledgement means the client decoded and published the image. It cannot prove the display compositor presented it to a person. Avoid unattended use until tested.

## Stream and controls

A big-endian length prefixes a typed packet. The Mac accepts only bounded control messages. Video is H.264 AVCC with parameter sets, token and sequence. The client acknowledges each decoded frame. At most four frames can be outstanding. When congested the host keeps the latest unencoded image so the final desktop state can still arrive. The host rejects input before the first acknowledgement, for mismatched tokens, for stale timestamps and when the frame queue stalls. Heartbeats echo host monotonic time. A session timeout or disconnect releases held mouse state.

| Quality | Long side | Target frame rate | Video bitrate target |
| --- | --- | --- | --- |
| Low bandwidth | 960 px | 12 fps | 0.75 Mbps |
| Balanced | 1440 px | 24 fps | 2.4 Mbps |
| Sharp | 1920 px | 30 fps | 5 Mbps |

Optional audio adds approximately 384 kbps before transport overhead at 24 kHz, mono, 16-bit PCM. Audio has a bounded playback queue and shares a TCP connection with video. Check jitter, format negotiation and latency on cellular. No local recordings are created. See Apple's [ScreenCaptureKit sample](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos).

Pointer bounds use display coordinates. Window control requires a matching foreground window, process and bounds. Mirror forwards keyboard events to macOS regardless of the front window’s layer, application or monitor. A click’s field metadata only affects automatic keyboard presentation on Duo. A changed desktop arrangement can require reselection. Unicode insertion uses keyboard events in small batches. Paste uses the Mac's own clipboard. Drafts are never automatically submitted.

## Work after the first session

1. Validate physical lock and reachability first. An awake but locked workstation still prevents the intended unattended workflow. Keep a separately tested fallback.
2. Measure frame delivery, input latency, sound and power use on both networks. Verify keyboard layout, split keyboard support, camera cutouts and interruption behaviour on the Duo. Exercise [Tailscale connectivity](https://tailscale.com/docs/how-to/connect-to-devices) on mobile data.
3. Investigate a supported independent workspace only after Mirror and Window are reliable. A virtual audio input needs its own installation, signing, routing and removal tests. Keep both separate from the core remote session.


## Mac viewer and multiple controllers

The My Macs window uses a distinct mac-client vault and the shared Client. Incoming pairings remain in the host vault. The host listens per credential and admits a single controller at a time. The controller identity selects the remembered control grant. Forgetting a device removes its credential and preferences. The multi-host tests use isolated stores, simulated input and encrypted loopback. They exercise busy refusal, cancellation, restart and targeted revocation. Real two-Mac networking, the viewer’s AppKit event handling and Login Items still need a hardware pass.
