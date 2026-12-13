# Tilt

Tilt turns an iPhone into a remote screen, keyboard and trackpad for your Mac. It mirrors your existing desktop or a window. In portrait the controls sit below the picture. On iPhone Duo they fit below the fold. Pair on your local network and use an existing Tailscale network for remote access.

**Tilt 1.0** pairs the iOS app (build 18) with the [signed and notarised Mac companion](https://tilt.nanthai.tech/download/mac) (build 18). See [App Store export compliance](ENGINEERING.md#app-store-export-compliance) for the exempt encryption declaration and the setting for future iOS builds.

**Upgrading from a build before 0.3** requires physical access to the Mac. Version 0.3 introduced a new protocol and a separate Keychain account. Earlier invitations and pairings are ignored. For a clean upgrade, revoke the old pairing from both old apps before replacing them, then pair again. Leave the old builds in place if you need remote access while away.

Try a blank TextEdit document first. Test on mobile data before relying on remote access and keep an independent way back into the Mac. Tilt ends the session on lock and has no remote unlock path.

## First run

The new welcome screen lets you practise moving the pointer and clicking entirely on your iPhone. It requests no camera access and starts no connection. Choose **Set up my Mac** for guided setup, or **I have a pairing code** to go straight to the scanner. A Mac already paired with this phone opens in **Your Macs** next time. The question mark reopens practice and the controls guide.

Run `Scripts/snapshots.sh` before opening the [component review](Design/Review.html). The images are generated locally.

## Verification

| Check | Result |
| --- | --- |
| Mac companion | Built and verified with Apple Development signing. An isolated signed test exercised Keychain creation, readback and removal. |
| Duo client | Xcode 27.2 built the signed iPhone target. The earlier 0.2.2 build also ran on the iPhone Duo simulator. |
| Automated suite | 945 checks passed, including keyboard, gesture and per-Mac draft coverage. Two loopback hosts, in-memory credentials, synthetic video and simulated input. |
| Project | Both schemes, build file references, source membership and property lists checked. Xcode also built the unsigned Mac target. |
| Desktop shortcuts | On the Mac mini, the build 14 input code opened and closed Mission Control and App Windows. The same live test with build 13’s flags showed no change. This test exercised the host directly. Duo button taps and moving between multiple Spaces still need live checks. |
| Live environment | Signed 0.3.0 builds on a physical Duo (9) and Mac mini (8) paired via Paste. Both screens showed the same six digits. The Mac confirmed a live connection and remote control permission. Keyboard switching and Scribe handoff still need hands-on testing. |

The project has two native targets, **Tilt Mac** and **Tilt**. They share Swift sources directly. There are no external package dependencies. The Mac deployment target is macOS 15. The phone deployment target is iOS 27.1. Bundle identifiers use the prefix `tech.nanthai.tilt`. Both targets share the Canopy Fade icon. Select your own signing team in Xcode.

## iPhone simulator checks

On iOS 27.2, build `24B91016s` supplies the iPhone Duo runtime. Build `24B114` was used for the iPhone 17 and 18 Pro Max checks. Check the supported device types with `xcrun simctl list runtimes -j` before downloading a runtime. Run the Tilt scheme with normal Simulator signing. The unsigned builds from `Scripts/check-xcode.sh` are compile checks. Installing one directly caused a Keychain access error.

On iPhone 17 and 18 Pro Max, check onboarding with the normal app. For layout checks, use an isolated fixture with a fictional desktop and in-memory devices. Portrait must show the Mac and controls together. Landscape must give the picture the full area below the toolbar. These checks do not exercise a physical Mac connection.

In Device Hub the closed display showed the Mac list, and opening revealed the practice screen. A practice click changed the heading to “You’ve got it.” The setup steps led to the scan and paste options. The paste screen survived opening and rotation, and closing the phone hid it. The new touch handling is covered by synthetic tests. Repeat the checks below on hardware.

## Run on your own devices

1. Use Xcode with iOS 27.1 or newer. The last verification used Xcode 27.2.
2. To reproduce the unsigned builds from this directory run `Scripts/check-xcode.sh`. It lists schemes and builds the iOS device, Mac and iOS simulator targets without signing.
3. Open [Tilt.xcodeproj](Tilt.xcodeproj). In Signing & Capabilities choose the development team for both targets. If an App ID is unavailable, change that target's bundle identifier before granting permissions. Select the **Tilt** scheme and the physical Duo. Use Xcode's normal device trust and development signing flow.
4. Build the **Tilt Mac** scheme with the same signing team on each Mac. Use a registered Mac and a matching provisioning profile for the protected Keychain. The ad-hoc verification bundle from `Scripts/build-mac.sh` is for compilation checks only.
5. Launch Tilt Mac. Grant Screen & System Audio Recording for video and Accessibility for input. In the Accessibility pane use the add button if Tilt Mac is absent. Reopen the Mac app if macOS asks. Use **Check access**. Keep standard screen lock enabled.

## Menu bar

Click the Canopy Fade mark and choose **Show Tilt** to reopen the Mac window. A dim mark means sharing is off. A ring means the Mac is listening. An eye means your Duo is connected in view-only mode, and a pointer means it can control this Mac. Use **Stop sharing** in the menu to disconnect.

## Pair and connect

Enable **Lock Tilt** on Duo to require device authentication on launch and after returning from another app. If enrollment is interrupted, check whether the Mac shows a saved Duo. Retry connecting if both sides saved. If only one did, use Forget there and create a new invitation.

1. Start Tailscale on the Duo and mini using your existing network. Leave the Mac awake. Allow local network access on both devices. Ensure Tailscale policies and the Mac firewall allow the selected port between them.
2. On the mini choose **Pair a device**. On the open Duo, tap **I have a pairing code** and scan the QR. If you already have the invitation on the Duo clipboard, tap **Paste**. Neither method needs a keyboard. Confirm the named Mac. Compare the six digits on both screens. Only if they match, tap **The digits match** on the iPhone and **Approve device** on the Mac. Cancel and start again if they differ. The QR expires after two minutes. Copy invitation uses the Mac’s local clipboard, so it won’t transfer through Universal Clipboard. Keep the invitation out of chat and screenshots.
3. The phone reconnects and opens a display. New pairings start view-only. Enable **Allow remote control** on the Mac and grant Accessibility to use the pointer, keyboard or display wake. That choice persists per pairing. Window selection and audio each require separate permission. Enabling windows reveals window titles. Window mode changes the picture only. Shortcuts and audio can still cross apps.
4. Repeat on the MacBook. The phone keeps several Macs. Each Mac remembers several approved devices and accepts one active controller at a time. Switch from the Mac name menu. Each Mac has its own draft, monitor, zoom and control choice. Drafts stay in memory and disappear when the phone app terminates.
5. **Stop sharing** closes all incoming listeners and keeps your pairings. **Forget device** revokes just that device. To re-pair, also remove the old record from the phone. If saving a pairing is interrupted, forget on both sides before starting again.

## Using another Mac as the controller

Open **Share this Mac** on the host. Choose **Pair a device** or, if already paired, **Start sharing** and then **Pair another device** while idle. Copy the invitation and transfer it privately. On the other Mac choose **My Macs → Pair a Mac**, paste the invitation and choose **Pair**. Compare the six digits. Only if they agree, choose **The digits match** on the viewer and **Approve device** on the host. Give each controller a distinct name and grant control individually. Repeat in the opposite direction only if both Macs need to act as hosts.

Closing **My Macs** ends the outgoing session. Closing **Share this Mac** keeps the host in the menu bar. **Quit Tilt** ends both. In **Startup**, **Open Tilt at login** registers the app with macOS. **Start sharing when Tilt opens** is a separate opt-in after pairing and requires screen recording permission. Test with the signed application in its permanent installation location.

### Two-Mac regression checklist

- Pair the MacBook with the mini while keeping the Duo pairing. Confirm a second controller cannot take over an active connection.
- Test view-only first. Enable control for the MacBook and check pointing, drag release, scroll, text, keyboard modifiers, audio and screenshots. Switch windows, displays and network routes.
- Close the viewer and verify that its own incoming sharing settings survive. Revoke just the MacBook, reconnect from the Duo and verify that the MacBook can no longer connect.
- Verify login with automatic sharing off, then with it on. Quit from the menu and check that all sessions end.

## First physical session

- **Laptop** uses the horizontal fold. Fully open portrait keeps the desktop above the controls. Flat landscape gives the desktop the full area with a keyboard button. A vertical fold uses a basic side-by-side fallback. Closing the hinge should hide the desktop and require a new selection.
- **Trackpad and desktop** both move the pointer with one finger. Tap the trackpad to click at the pointer. In full screen, the first tap within 450 ms of lifting after pointer movement also clicks at the pointer. Otherwise, a tap on the picture clicks at that location. To drag, place the pointer first, hold for a moment, slide and lift. The Drag button is also available.
- **Two fingers** scroll in either direction or tap for a secondary click. Pinch to zoom the local view and move the pinch to reframe. Fit resets framing.
- **Keys** and **View options** have buttons for Previous Space, Mission Control, App Windows and Next Space. They use the default macOS Control–arrow shortcuts. Use Mirror to see the whole desktop. Previous and Next require another Space in that direction. Custom Mac settings and focus can change the result. The picture and trackpad ignore gestures with more than two fingers. **Reset input** clears held buttons, touches and modifiers while staying connected.
- **Direct typing** opens in full-screen landscape when a tap focuses a supported editable Mac field. All fields use the same direct keyboard. Tap elsewhere or use the keyboard down button to dismiss. In **View options**, use **Type directly on Mac** for unsupported editors or turn off **Open on text fields**. Laptop and portrait layouts keep their existing controls.
- **Keyboard** accepts overlapping taps and lets you slide to another letter before lifting. Double-tap Shift to lock capitals, hold Delete to repeat, or hold Space and slide to move the insertion point. Choose 123 then #+= for symbols. Slide on the narrow pad to move the pointer. A tap expands it without clicking. A subsequent tap clicks. The Keyboard button restores the keys. **Keys** provides one-shot Mac modifiers, navigation and Return. The physical key mapping assumes a US-style Mac keyboard.
- **Globe** or **View options → Compose a draft** opens the same local draft as Write, next to the Mac picture. Use the Apple keyboard for spelling and dictation. Insert sends a single line without Return. Review opens longer or multiline text in Write. Mac playback mutes before composing and stays muted until you turn it on again.
- **Display or window** refreshes when opened and every three seconds while visible. The list contains on-screen windows, not individual tabs. With Safari active, use **Keys** then **⌃** and **tab** to switch tabs. Add **⇧** before **tab** to go back.
- **Mirror** sends keystrokes to the current macOS focus, even on another monitor or in a system dialog. Verify the active field before typing. macOS decides whether to accept the input. Window mode still requires the selected window to be frontmost.
- **Lock** switches back to direct typing. Corrections and dictation are off in this mode. If Tilt cannot queue a direct keystroke or paste, it warns you and discards that input. Your existing draft stays untouched. Each new tap invalidates the previous typing session. Confirm a lone Return before sending it. Never enter passwords or tokens during testing.
- **Mic** opens a local draft. Select Scribe and tap **Talk**, or use Apple Dictation. The mic button itself starts no recording. These options are also available in the view menu.
- **Write** lets the system keyboard handle composition and dictation. Tap Done to review, then Insert. Replace line breaks and tabs explicitly before insertion. Inspect the Mac before pressing Return. Insertion is a request, with no automatic retry or guarantee that an app accepted the text. Avoid passwords and destructive commands during the trial.
- **Camera** copies the entire selected display or window at stream resolution to the Duo clipboard, even when zoomed. Tilt controls and drafts are excluded. Nothing goes to Photos or Universal Clipboard.
- **Listen** starts muted. Allow audio on the Mac first, then use the speaker icon. All captured apps can be audible, including in Window mode. The Mac speakers are unchanged. Switching machines or displays resets listening. The phone microphone is not routed into macOS.

### Dictating with Scribe

Enable the Scribe keyboard and finish microphone setup in Scribe. In the updated Scribe app, choose **Settings → Return to → Tilt** if you want to return here after activating the microphone. That choice also applies when starting Scribe from other apps. The `nanthaitilt://` link only brings Tilt forward.

Temporary interruptions such as the screenshot editor conceal the picture and disarm input while keeping the connection. Switching apps ends the live stream. Return to an open Duo within five minutes and Tilt automatically reconnects to the same paired Mac and source, muted, after any required unlock. Closing the cover cancels automatic return. If the original window disappeared, choose another source. Your per-Mac draft stays in memory while Tilt remains running. Finish the draft, tap **Done** and check the focused field before tapping **Insert** in **Write**. Return remains a separate key. Force quitting Tilt or forgetting the Mac discards its draft.

## Remote access checklist

Check each Mac separately. A listed Tailscale device is insufficient evidence of remote control. Keep a separate way to connect until you have tested the networks you plan to use.

- [ ] No other keyboard or pointing activity on the Mac. Open a blank TextEdit document. Move, click, right-click, scroll, drag and release. Verify that Copy, Paste, Undo, arrows, Shift and Command work. Try three- and four-finger swipes on both the picture and the pad. Immediately click a Safari tab and check that no context menu appears. In Mirror, check Mission Control and App Windows each open and close, then check Previous and Next with two Spaces. Try both Keys and View options, then confirm a tap still left-clicks. Type quickly with both thumbs and test holding Space and Delete.
- [ ] In full-screen landscape, tap an editable field, type a few letters, delete one and tap outside. Check dismissal and rotation. Confirm automatic typing goes directly to the Mac. Open the globe and verify that only your explicit draft appears. Repeat with a dummy password field and harmless sample text. Try a search field, a read-only label and the manual fallback in your usual editor. Confirm laptop mode keeps the existing deck.
- [ ] Enter a safe phrase with dictation. Check emoji, punctuation and multiple lines. Insert once and verify that no Return appears. Test the real agent field only after TextEdit.
- [ ] In Mirror, focus a blank document on another display and check that typing follows focus. In Window mode, move or close the selected window and confirm input stops. Change another monitor's resolution and repeat.
- [ ] Expand the pad, arm Shift, start a drag and fold or rotate. Repeat with a draft and with the system keyboard. Expect no stray click, text, modifier or held mouse. Test portrait, flat landscape, a narrow split window, the cover and the inner camera region.
- [ ] In landscape and open portrait, check that the status bar is hidden during sharing and no control sits under a camera cutout. Slide on the full-screen image and immediately tap elsewhere, then wait and tap directly. Copy a zoomed window and paste into Notes. Confirm only the full window appears. Try the iOS screenshot editor, switch apps with Lock Tilt on and off, and close the cover while away.
- [ ] Switch ten times between the mini and MacBook. Check the name, picture, saved framing and draft before each input. Disconnect mid-drag and reconnect. Confirm no replay and no audio from the previous Mac.
- [ ] Turn off Wi-Fi on the phone. In each Mac's menu choose **Test via Tailscale**. If needed, add the Mac's Tailscale IPv4 address or full `.ts.net` name. The test restricts destinations by address. It cannot certify the underlying VPN or mobile route. Confirm only after seeing the text on that Mac. Results are per Mac for the current app run.
- [ ] Check listening with an agent reply, mute, headphones and a disconnect. Test dictation and Scribe separately. Test Low bandwidth quality in poor reception.
- [ ] Try a display that has turned off while the Mac is still awake and unlocked. Use **Wake Mac display**. Repeat after ordinary lock, system sleep and the MacBook's intended lid/power arrangement. The optional keep-awake control only requests prevention of idle system sleep while sharing. It does not remove the normal lock, wake a sleeping computer, bypass FileVault or restart Tilt after a reboot.

**Known limits.** A locked or sleeping host prevents remote control. Do not weaken the lock to work around it. Adaptive virtual displays, a virtual Mac microphone, remote unlock, full system wake, and dedicated Scribe changes are out of this build. Window focus checks are conservative. Physical gestures, accessibility behaviour, camera permissions, actual Keychain storage, Tailscale reachability, audio quality and battery use still need hands-on testing.

For engineering details see [Implementation and verification](ENGINEERING.md).
