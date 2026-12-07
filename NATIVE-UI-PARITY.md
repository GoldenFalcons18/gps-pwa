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
