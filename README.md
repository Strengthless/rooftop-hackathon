# Control Pivot

A native iPhone controller for your Mac, with two modes:

- **Desk mouse:** slide the whole iPhone across a desk using gravity-compensated acceleration. Stationary calibration and brief pauses between strokes reduce drift. An experimental camera option remains available for comparison.
- **Air remote:** hold the iPhone like a TV remote and aim its top edge to move the pointer, with click, drag, and scrolling. It uses the gyroscope and gravity, and works without a desk or camera. Media, presentation, and keyboard tools are under **More controls**.

Version **0.2.13 (15)** restores the Desk mouse behavior from **0.2.8 (10)**. Use manual Pause or Lift & move to reposition the phone.

**Pause** sits just below the midpoint in full-screen Desk mouse for manual repositioning. The top half contains the click areas, scroll strip, and Exit button. The rest of the lower half is a palm rest. Exit requires five quick taps, with visible progress. A gap over 0.6 seconds or a total over two seconds restarts the sequence. Full screen rotates the interface 180° and reverses both movement axes for the charging port pointing away from you. The direct **USB cable** demo requires both apps at 0.2.6 (8) or later.

Desk tracking retains the 0.2.4 improvements: delivery for each 100 Hz motion sample, shorter onset filtering, retained steady-slide velocity, continuous direction reversal, expanded speed range, and a continuous cursor target on the Mac. Motion output is packet-driven rather than synchronized to display refresh; occasional uneven pacing remains a prototype limitation.

The iPhone app and Mac companion are separate targets in [ControlPivot.xcodeproj](ControlPivot.xcodeproj). No packages, backend, account, API keys, or subscription are needed. Minimum versions: iOS 18 and macOS 15.

The [demo video](demo.mp4) is a placeholder for the hackathon recording.

## Run

1. Open `ControlPivot.xcodeproj` in Xcode 16 or later. This project has been built with Xcode 27.2.
2. Select **Control Pivot Mac**, choose **My Mac**, and run. Keep the companion running; its menu bar icon provides pause, disconnect, and reopen controls.
3. In the companion, click **Allow Accessibility access**, then enable **Control Pivot** in **System Settings → Privacy & Security → Accessibility**. Allow **Local Network** access if requested.
4. Select **Control Pivot iOS**, choose your connected iPhone, and run. Select your development team under **Signing & Capabilities** for both targets. Use unique bundle identifiers if needed.
5. With Wi-Fi enabled on both devices, preferably on the same network, tap **Connect your Mac → Scan Mac code** on the iPhone. Allow camera and Local Network access. Scan the QR in the companion window.

If you don’t want to scan, click **Copy pairing link** on the Mac and paste it into the iPhone connection sheet. Pairing links contain a secret: only share one with the phone you intend to use. **New pairing code** disconnects the current phone and revokes the previous link. Only one phone can connect at a time. Pairing credentials are held in memory; pair again after restarting either app.

If discovery fails, check Local Network permission on **both** devices and disable any Wi-Fi client isolation. A personal hotspot or another local network can help at venues that isolate devices. Tap the connection bar to retry. A long press on the bar also offers Disconnect.

Wi-Fi mode explicitly requires a Wi-Fi interface. The Mac’s QR includes its current Wi-Fi IPv4 address and listener port; the phone tries that endpoint, then fresh Bonjour discovery, with bounded retries. Legacy QR links still use Bonjour. Plugging in a charging cable while Wi-Fi is selected does not change the route.

## Demo over USB

1. Plug one iPhone into the Mac using a data-capable USB cable. Unlock it and accept Trust/Allow if asked. Keep both apps open.
2. Click **Use USB cable** in the Mac companion. Select **USB cable** below the connection bar on the iPhone.
3. Scan the Mac’s current QR code as usual. The pairing secret still authenticates both devices. Both apps must report **USB cable** before treating the connection as wired. No Personal Hotspot, internet connection, or USB network adapter is needed.
4. Choose **Desk mouse → Full screen · cable away**. Place the phone screen-up with the charging port and cable pointing toward the Mac, away from you. The interface faces you in this position. Motion-sensor tracking starts automatically; keep the phone flat and still for its first calibration.
5. Slide to move, hold Left click to drag, tap Right click, and swipe the center strip to scroll. Tap **Pause** before lifting. It releases any held click and stops movement, clicks, and scrolling. Set the phone flat and tap **Resume** to use your saved calibration.
6. Tap **Exit full screen five times quickly** to stop tracking, release buttons, and restore the normal desk orientation. Full screen works over both USB and Wi-Fi.
7. To return to wireless control, choose **Use Wi-Fi** on the Mac and **Wi-Fi** on the phone. USB mode waits for the cable after an interruption. Exit remains available in full screen.

The Mac bridge uses the local usbmuxd device service and accepts only devices listed with `ConnectionType = USB`. It forwards encrypted bytes between a temporary Mac loopback endpoint and the iPhone’s loopback-only port 49175. TLS-PSK remains end-to-end, with the Mac initiating TLS in this mode. The bridge uses no lockdown services, pairing records, external executable, or device-file access. This is a hackathon Mac demo using the [usbmuxd protocol described by its open-source client](https://github.com/libimobiledevice/libusbmuxd/blob/master/src/libusbmuxd.c); it has not been validated for App Store distribution.

The connection bar shows application-level round-trip time. Compare measurements while using each route; it is not a measurement of sensor-to-display latency. A cable can remove Wi-Fi contention and radio delay but does not change the motion estimator or guarantee display pacing.

## Use the desk mouse

1. Place the iPhone **screen-up**, in portrait orientation, on a smooth desk or mat. Keep the top of the phone pointing away from you.
2. Leave **Motion sensors** selected. The first time in an app session, tap **Start mouse** and keep the phone still for about one second. Wait for **Calibrated. Make a short slide.** This base is reused until you tap **Recalibrate** or restart the app.
3. Slide the phone left/right and toward/away from you in short strokes, pausing briefly between them. Adjust the speed slider as needed. Settings offers independent axis reversal.
4. Tap the left/right screen areas to click. Press and hold the left area while sliding the phone to drag. Two quick taps perform a double-click. Swipe the center strip to scroll.
5. **Hold Lift & move** while repositioning the phone, then set it flat and release. A brief settling interval clears movement and uses the saved calibration. The desk calibration is reused when pausing, opening settings, switching modes, and returning from the background within the same app session. **Pause mouse** stops tracking. Switching modes, opening settings, losing Mac permission, and leaving the app release buttons.
6. Use **Recalibrate** beside the desk tracking status whenever you want to replace the base. Desk axis reversal is under **Settings → Desk pointer**; air direction settings have their own section. The update flips both existing desk directions once and retains subsequent adjustments.
7. **Test cursor** sends two fixed movements, left then right, without using motion sensors. If this works but sliding does not, the problem is in desk tracking. If the test does not move the pointer, check the connection, Mac pause state, and Accessibility permission first.

The desk speed range is now 8–104. At the same slider value its gain is doubled; the maximum available gain is four times the previous maximum. The improved stroke estimator also retains more movement. Start around the middle and adjust. This is a cursor-speed control, not a calibrated physical DPI measurement.

**Accelerometer desk tracking is experimental.** Core Motion removes gravity, and stationary calibration estimates remaining bias and noise. A bounded stroke estimator integrates acceleration over short movements, rejects resting noise, suppresses braking recoil, discards momentum on sample gaps and tilts, and ends strokes during quiet intervals. The tracker accepts yaw and vertical vibration during flat slides. Use **Lift & move** or full-screen **Pause** while repositioning. Acceleration alone cannot establish constant-speed translation, so long, slow slides and tiny corrections can track poorly.

Selecting **Camera** uses the original front-camera scene translation approach. It needs a bright, detailed, stationary view above the phone. A blank ceiling, darkness, motion above the phone, occlusion, tilting, or exposure changes can impair tracking or cause unwanted motion. It remains available for comparison; both methods need a hands-on trial before relying on their accuracy.

Camera frames are processed locally, kept briefly in memory, and never recorded or sent to the Mac. Camera access is requested only for QR scanning or explicitly starting camera tracking. Neither motion-sensor mode starts the camera.

## Use the air remote

1. Choose **Air remote** and hold the iPhone like a TV remote, screen facing upward toward you and **top edge toward the Mac**. Aiming with the phone standing straight up makes heading ambiguous.
2. Hold the large **Hold to point** pad. Keep your hand still for about one second for initial gyroscope calibration, then turn left/right or aim the top edge up/down. Pointer movement follows changes in aim, rather than lateral movement of the whole hand.
3. Release the pad to reposition your hand without moving the cursor. Press again to resume from the new angle.
4. Enable **Keep pointing** for continuous aiming. In this mode the pad becomes **Hold to reposition**: hold it to pause, release it to resume.
5. Use left/right click, hold the left button to drag, and swipe the center strip to scroll. A brief click-jolt suppression prevents a tap from immediately moving the pointer. For one-handed dragging, enable Keep pointing first.
6. Adjust the independent air-speed slider. If the pointer creeps, tap **Recalibrate** and hold still for one second. Calibration and repositioning reset the aiming baseline without teleporting the Mac cursor.

Yaw comes from the gyroscope with stationary bias correction and a small noise gate. Elevation comes from gravity; filtering steadies the aim. Heading excludes rotation around the phone’s top edge, so rolling a tilted phone does not spuriously move the pointer sideways. Gyroscope heading can still drift over time; recalibration and the explicit pointing/reposition control remain useful. No camera or surface is required.

The interaction was clarified using the user’s [WatchPointer example](https://www.reddit.com/r/AppleWatchApps/comments/1xq678x/i_turned_my_apple_watch_into_a_mouse_for_my_mac/). Its [project description](https://github.com/umarz317/WatchPointer) describes gravity/gyroscope pointing; this app retains its own authenticated local transport and implements separate iPhone estimators.

Known issue: Air remote can remain at its initial stillness-calibration prompt while held. The current work prioritizes desk tracking; the air calibration issue remains open.

## More controls

Open **More controls** from Air remote for the media, slides, and keyboard tools. Opening this sheet stops pointing and releases held buttons.

**Media** provides play/pause, previous/next track, and volume up/down on the circular pad. Shortcuts mute sound, open Spotlight, and switch applications. Media keys target the Mac’s active player; some external audio devices do not support system volume keys.

**Slides** sends arrow keys and Space to the focused presentation. **Keynote** sends Option-Command-P to start Keynote playback, **Blackout** sends B, and **End** sends Escape. Start and blackout shortcuts depend on the presentation app; arrow navigation works in many apps. Bring the presentation to the foreground on the Mac first.

**Type on your Mac** sends a text message to the focused Mac field, with separate Escape, Delete, and Return buttons. Select the intended field on the Mac before sending.

Locking or backgrounding the iPhone releases held buttons and closes the connection. Returning reconnects automatically while the in-memory pairing remains valid. Start normal tracking again. Full-screen Desk mouse resumes tracking when ready unless you tapped Pause, in which case it waits for Resume. Explicit Disconnect disables automatic reconnection. Restarting either app requires pairing again. The Mac independently releases held mouse buttons on disconnect, pause, sleep, session lock, or heartbeat timeout.

## Build and check from Terminal

On this machine, Xcode’s developer directory is:

```sh
export DEVELOPER_DIR=/Applications/Xcode-27.2.0.app/Contents/Developer
```

Run the checks from the repository root:

```sh
bash scripts/check.sh
```

The checks cover 73 protocol, framing, pointer, and optical cases, plus 78 motion/direction cases. These include stationary noise, retained calibration, smooth 2 cm strokes over 0.8–1.3 seconds passed through pointer scaling and fractional accumulation, flat strokes with yaw and vibration, movement onset within two modeled 100 Hz samples, coast accuracy, continuous direction reversal, braking, bounded integration, coalesced cursor events, and cable-away axes with every normal reversal setting. Real loopback connections verify Wi-Fi interface policy, encrypted message delivery, server-side TLS rejection of an incorrect secret, and fresh Bonjour discovery. A fake usbmuxd service verifies USB-only device selection, fragmented protocol replies, reversed TLS roles, and 600 ordered movement messages through multiple relay buffers. Tests never inject mouse or keyboard input. Apple’s image-processing and socket services must be available to the process.

Build without signing:

```sh
xcodebuild -project ControlPivot.xcodeproj -scheme 'Control Pivot Mac' \
  -destination 'platform=macOS' -derivedDataPath build/Mac \
  CODE_SIGNING_ALLOWED=NO build
xcodebuild -project ControlPivot.xcodeproj -scheme 'Control Pivot iOS' \
  -destination 'generic/platform=iOS' -derivedDataPath build/iOS \
  CODE_SIGNING_ALLOWED=NO build
```

Use Xcode’s normal signed Run for the physical phone and the Mac’s permissions flow. This Mac has a connected iPhone 16 Pro but no installed Simulator devices. Compilation and synthetic tests do not validate the live desk experience, camera permissions, media behavior, or actual Mac event delivery.

Automated checks verify estimator behavior on generated sensor sequences; they do not establish live pointing accuracy. The relative-movement protocol remains compatible with earlier versions, but the 0.2.2 Mac receiver accumulates subpixel deltas before producing whole-point cursor events.

The stationary probe on the connected iPhone 16 Pro in 0.2.0 (`motion-v2-20261128-b`) delivered 416 desk samples and 411 air samples at about 100 Hz. Both modes completed calibration and reported zero estimator output while the phone rested. This verifies sensor delivery and short-term rest behavior. Hands-on feedback confirmed cursor movement, and prompted the retained calibration and desk-axis correction in 0.2.1.

In the 0.2.2 flat-table trial, the user reported that Test cursor worked but slides did not. The receiver confirmed input delivery and Accessibility permission. Of 809 phone samples, 197 were rejected as repositioning and only 26 produced movement; the measured peak rotation was 1.76 rad/s, above the old 0.5 rad/s rejection gate. A regression with a flat phone, yaw, and vertical vibration failed before that gate was removed and passes in 0.2.3. Live slide behavior still requires confirmation; an event-post count is not proof of a useful on-screen cursor response.

The user confirmed movement in 0.2.3, but reported lag and insufficient speed. Its live run delivered 329 pointer batches for 680 moving samples, confirming the roughly halved output rate. In the 0.2.4 deterministic 2 cm / 1 s stroke, estimated distance increases from about 0.93 cm to 1.89 cm; movement onset is within two modeled samples. These are estimator checks, not measured end-to-end latency. The 0.2.4 live report includes network round-trip time to help distinguish remaining transport delay from motion filtering.

The user confirmed sufficient responsiveness and speed in 0.2.4. In 0.2.5, wireless operation was verified with the iPhone absent from the Mac’s USB registry: the receiver reported Wi-Fi, 1,742 received pointer messages, and 1,576 posted pointer events. Before the 0.2.6 USB demo update, a single Wi-Fi heartbeat reported 170 ms round trip while the cable was attached. That snapshot is a baseline observation, not an average or proof of cable performance.

The physical USB demo in 0.2.6 recorded 40 authenticated heartbeat samples with **2.64 ms median** and **3.18 ms p95** application-level round trip. Phone diagnostics reported USB cable, no Wi-Fi requirement, zero retries, and an active full-screen session. This demonstrates the direct cable transport; it does not measure sensor-to-display latency. The earlier 170 ms Wi-Fi reading is a single observation, so it is not a controlled average-to-average comparison.

Debug builds can run an eight-second sensor acceptance probe with launch arguments `--check-motion-sensors UNIQUE_TOKEN`. It collects four seconds each of actual desk and air sensor/estimator data while disconnected, then writes aggregate counts, bias sums, peak motion, and estimator output to `Library/Caches/MotionAcceptance.json`. No raw trace, image, pairing secret, or Mac input is produced. Keep the phone still on the desk during the probe and match the token/build when reading its report. This check is excluded from Release builds.

While motion tracking runs, Debug builds refresh `Library/Caches/LiveMotion.json` with aggregate sensor counts, horizontal acceleration, emitted movement, pointing/calibration flags, connection readiness, outgoing pointer-message counts, and full-screen orientation. `Library/Caches/LiveConnection.json` records route, retries, connection state, and up to 60 heartbeat readings as sample count, median and p95 round-trip milliseconds. The Mac refreshes `~/Library/Caches/ControlPivot/HostDiagnostics.json` with route, Wi-Fi address, USB relay byte counts, connection/permission state, and received/posted pointer counts. These contain no pairing secrets, images, raw motion traces, or typed text. Check build numbers and timestamps: a stopped tracker’s last report can be stale. These reports distinguish sensor rejection from connection or Mac event problems.

## Device acceptance check

- Grant Mac Accessibility and both Local Network permissions. Scan the QR, confirm the phone shows Connected, and verify Mac pause/resume is reflected on the phone.
- With Wi-Fi selected, disconnect USB and verify control remains connected over Wi-Fi. Select USB on both devices, pair, and verify USB route and relay bytes. Test cable removal/reconnection without silently falling back to wireless.
- Enter full screen, rotate the phone so its cable points away, and test both movement axes, left/right clicks, dragging, and scrolling. Tap Pause during a drag and verify the Mac releases the click. Lift and replace the phone while paused, then verify Resume keeps calibration. While paused, reconnect and verify tracking waits for Resume. Exit must release held buttons and restore the normal desk layout and directions.
- Start the desk mouse with Motion sensors selected. Wait for the first calibration, slide the phone along each axis in short strokes, and pause between strokes. Confirm a stationary phone leaves the pointer still, braking does not reverse it, and the new left/right and up/down directions match the phone’s movement.
- Lift/reposition, pause/resume, and switch to Air remote and back. Confirm that desk tracking keeps its calibration instead of requesting another one. Tap Recalibrate and confirm that only this explicit action requests a new stationary base within the app session.
- Switch to Air remote, point the top edge toward the Mac, and hold to aim. Test yaw, pitch, rolling without changing aim, releasing/re-aiming, continuous pointing, and recalibration. Keep the camera covered to confirm it is not needed.
- Click, double-click a Finder item, drag a window, right-click, and scroll in both modes. Hold Lift & move to reposition on the desk; release the aim pad or hold its reposition control in Air remote.
- Play media and test play/pause, previous/next, volume, and mute. Focus a presentation and test slide navigation. Focus a text field and send Unicode text.
- While dragging, pause the Mac companion, switch modes, background the phone, or disconnect Wi-Fi. Confirm the Mac releases the button, and reconnect before continuing.
- Rotate the pairing code and confirm the previous link no longer connects. Quit and relaunch the Mac companion and pair with its new code.

## How it works

- `Shared/MotionPointer.swift`: bounded desk-stroke estimation and gyroscope/gravity air pointing as deterministic, independently tested components.
- `iOS/MotionMouseTracker.swift`: 100 Hz Core Motion sampling and per-sample pointer delivery on a serial worker queue, UI-status updates limited to 10 Hz, calibration, click-jolt suppression, and stale-output invalidation on pause or reposition.
- `iOS/DeskMouseTracker.swift`: front-camera capture at 640 × 480 / 30 fps, portrait unmirrored output, motion gating, camera lifecycle.
- `Shared/OpticalFlow.swift`: optional Vision image translation, scene-detail and alignment checks, bounded relative pointer deltas.
- `Shared/Connection.swift`: Network framework, Bonjour discovery, TLS 1.2 PSK authenticated with a random 256-bit QR secret, and a bounded framed TCP stream. No plaintext control channel or certificate-verification bypass.
- `macOS/USBCableBridge.swift`: USB-only device discovery and a bounded loopback forwarder for the end-to-end authenticated cable stream.
- `iOS/FullScreenMouseView.swift`: rotated cable-away desk controls with automatic motion startup and button release on exit.
- `Shared/Protocol.swift`: versioned, validated commands. The receiver accepts specific input actions, never arbitrary scripts or shell commands.
- `macOS/HostModel.swift`: one active controller, hello timeout, heartbeat watchdog, pause and permission state, credential rotation.
- `macOS/InputInjector.swift`: Quartz mouse/keyboard events and system media keys, gated by Mac Accessibility permission; cached display geometry and a software cursor target preserve rapid relative updates even while WindowServer position queries lag.

The checked-in Xcode project can be regenerated with `python3 scripts/generate_project.py`. App icons are included; regenerate them with `swift scripts/generate_icons.swift .` from this folder.

Apple references: [processed device-motion data and coordinate frames](https://developer.apple.com/documentation/coremotion/getting-processed-device-motion-data), [gravity-removed user acceleration](https://developer.apple.com/documentation/coremotion/cmdevicemotion/useracceleration), [Vision image registration](https://developer.apple.com/documentation/vision/aligning-similar-images), [local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy), and [Network framework transport choices, including TLS-PSK limitations](https://developer.apple.com/documentation/technotes/tn3213-moving-from-multipeer-connectivity-to-network-framework).
