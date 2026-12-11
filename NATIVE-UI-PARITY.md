# iPhone / Android parity checks

iPhone is the reference for app-owned screens and actions. Permission prompts, the OS share/file sheets, sensors, map tiles and platform navigation chrome are allowed to differ. The same GPS test coordinates, UTC reference time, unit settings, and fixtures must be used when judging differences. Do not infer an operation passed from a screenshot.

| Area | Screen and action acceptance checks |
| --- | --- |
| Dashboard and menu | Open and dismiss main menu; open and cancel the mode picker; select each of six modes. Inspect labels, ordering, control colors and truncation with a stock and a narrow display. |
| Recording and tracks | Start, pause and resume on the same track, stop, start a distinct track, and reset trip totals without losing saved tracks. Reopen the app. Verify file count, samples and GPX export; inspect the track list and removal confirmation. |
| Sailing and speed | Verify absent GPS, 1.9/12.3/99.9/100.0, knot and metric, heading reference, target bearing/range and unit labels. Do not clip readings. |
| Maps and waypoints | Compare pan, zoom, follow, long press and coordinate copy. Tap a marker without changing target. Create, save, rename and reopen; maintain ID/mark/color and folder. Only explicit Go confirms a selected candidate; quick-current-location save selects the saved waypoint. Test group/feature hide, import, export, and restart. |
| Timer | Select 1/3/5/10, start, pause, resume, align to nearest minute, reach START and reset. Confirm stale GPS prevents endpoint logging; current fixes create/update the same start-line endpoint waypoint. |
| Signal | Compare the same start rule and profile; verify the schedule and visible flags over the countdown, recall, AP and N, interruption, and horn settings. Compare ordered event and horn pulses without a live race or audible alert. |
| Wind and mark | Check both tabs, no/stale GPS, blank mark, valid and invalid numeric entries, 360° normalization to 0°, persistence after restart, and CSV opened through the share sheet. Verify existing CSV headers/units and unchanged row contents. |
| Settings and lists | Compare displayed values, multi-level settings, and selected items after restart. Verify portrait, supported landscape and text scaling; distinguish iPhone-only Apple Watch and Android system behavior. |

The repository's CI runs production model tests and captures emulator/simulator screens; the matrix above also names manual or not-yet-automated cases. Confirm each case on both platforms before treating full parity as complete.

## Detailed settings and scheduled signals
- Both settings flows expose speed/coordinate/time switches, sailing speed coloring, ETA/ETE, course-line options, and notification/area controls in the corresponding sections. Turning on speed coloring must enable the target-speed row immediately; settings changes must persist after an app restart.
- Android exposes OpenFreeMap and its map style; Apple Maps is only available on iPhone. OpenFreeMap is the common provider to use for visual comparisons and offline operation.
- Signal reservation must offer a date as well as a time, both schedule modes, a non-mutating cancel operation, and a visible rejection for past or too-close times. Both platforms must round to a corrected clock minute and subtract the actual class-flag-lowering offset when a race-start time is requested. This offset includes the configured orange-flag lead/delays.
- The emulator/simulator tests cover changing and reloading a settings switch, opening and cancelling the reservation form, and committing a future reservation. Unit tests cover minute rounding and the configured lead. Physical device background operation, actual notifications/audio, and handoff to a share recipient are separate acceptance checks.

### Map file scope and import detection
- Blank legacy folders and the named main folder represent one export choice. A group KML/KMZ export includes its shapes and any referenced vertices. JSON exports only the selected points. An Android Save picker returned after its selection is lost must not fall back to exporting all saved points.
- Both import entry points accept UTF-8 JSON with a byte-order mark and leading blank space, and choose KML/KMZ from file content. The round-trip tests check IDs, the group selection, and which geometry/vertices are included.
- Both virtual platforms now verify the local native file picker with a fixture: cancel leaves the library untouched, confirmed import adds only new points, reimport skips duplicates, and the saved file contains only the chosen scope. External destinations and system consent on physical devices are not covered.

### Map library navigation
- Opening group actions or a shape editor must not close the parent library. Cancel returns without changing any points, shapes or selected target. Deleting a group keeps the former members in the main folder.
- The Android emulator scenario cancels and then confirms removal of a synthetic group; it checks that the library remains visible and that stored waypoint/shape IDs and the selected target survive. This does not cover every group or shape action.
- Compare visible circles, areas and lines with both iPhone providers. Both renderers use the same model filter; OpenFreeMap draws the stored color, fills polygons, and excludes hidden shapes or groups. Check the OpenFreeMap overlay capture as well as the unit geometry checks.

- On Android, emulator tests use native DocumentsUI to verify cancel, actual synthetic JSON file selection, cancelling the in-app confirmation, importing only new points, reimport without duplicates, and group-scoped Save to Downloads. This does not verify cloud providers, real-device permissions or external share recipients.
- An archive entry without a folder goes to the main folder on both OSes. The user-selected default for newly created waypoints is not an import destination.

- The iPhone simulator group scenario exercises the same cancellation and confirmation as Android. The saved library must still contain all three synthetic shapes and the existing points; the group is removed, and its shapes are assigned to the main folder.

## Device acceptance still required

The 24 iPhone simulator interaction cases passed, including reopening the group menu after cancelling deletion, then confirming without losing the group's points or shapes. On iPhone and Android phones, a simulated landscape rotation request leaves the dashboard in portrait; the menu can still be opened and dismissed. This does not check iPad landscape or physical rotation. Run any iPad landscape check separately, without using it to infer a phone parity failure.

Use the same unshipped candidate and test fixtures on both phones. Record OS/device, build, permissions, visible result and a local evidence file. Use a disposable group and track; do not delete existing user data or send files to an outside recipient.

| Physical-device case | Pass condition |
| --- | --- |
| Location permission and recovery | From a clean test installation, deny location while on the dashboard. Verify no stale readings are presented as live. Grant location from system settings, return to the same mode, and verify a fresh fix enables recording. Compare behavior, not the OS prompt. |
| Screen lock and track recording | Start a test track with a fresh fix. Lock the screen and move safely for at least two minutes, unlock, then stop. GPX contains timestamps and position samples from the locked interval. Pause, wait, resume and verify that the paused interval is not recorded as new samples. |
| Horn and notifications | In a quiet test setting, use the same schedule, horn configuration and notification permissions. Verify the enabled alert arrives and the audible signal matches the intended event; repeat with the app horn disabled. Document OS mute and notification settings rather than treating a system policy as an app defect. |
| Files and share destinations | Save one disposable group and one track to local device storage, reopen them, verify file format and scope, and cancel a second share without modifying data. Test a configured cloud destination separately if available, keeping all test files private. |

Do not count a system prompt, share-sheet appearance, Watch support or Apple Maps itself as an app-owned parity pass. Keep unavailable device or account checks explicitly marked not run.
