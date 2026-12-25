# Cut and curve: redesign, background cooking and safety fixes

Status: approved for build by Lucas on 2026-12-23 ("build it and fix").
Mockups: PerfecTemp redesign canvas, rows "A+C. The cut is the curve" and "A+C. Every protein".

## Why

1. The app must keep tracking and alerting with the phone locked. Today a cook lives inside
   `CookView`, so opening History ends tracking silently.
2. The look should be modern and should show the two things a cook wants to know: how it looks
   inside, and when to act.
3. Two safety defects were found while drawing the poultry and pork screens (below).

## Safety defects being fixed

| Defect | Cause | Fix |
|---|---|---|
| Chicken breast, tenderloin, thigh and turkey never reach `pull_now` on a normal oven climb. They go to `overshot` at target + 2 °C with 7 to 37 % of the required log reduction | Overshoot is tested before safety, against the target temperature | A doneness with a required log reduction cannot overshoot before the integral closes. Closing it gives `pull_now` at whatever temperature that happens |
| Pork "Rare (55 °C hold)" says pull at 55 °C with no hold | `binding` ignores a required log reduction when the cut is surface-contaminated only | A required log reduction is always binding |
| A cook can reach `done` ("Serve") although the required reduction was not met | `resting -> done` never looks at safety | `done` requires safety to be satisfied |
| A warm probe put into cold meat ends the cook as `done` within minutes, at 5 °C | The probe cooling down to the meat looks like meat resting | A rest needs a real climb first |
| A probe that is hot when it goes in, or slides into oven air, makes raw chicken "pull now" and later "ready to eat" | Every plausible reading counts as the core | `ProbeWatch` decides whether the probe is in the meat (engine.md §11). Outside it nothing counts, and the app asks to check the probe |
| A dip of 0.8 °C, or the probe out for 4 minutes, ends a steak or pork cook as "ready to eat" at 33 °C | Any 30 s of cooling was a rest, and a rest never ended | A rest needs a real drop near the end of the cook, and is taken back when the meat heats up again |

The first defect also exists in the web engine (`app/src/lib/cook-engine.ts`) and is fixed there too.
The web engine also no longer counts held-back readings and gaps, but it has no `ProbeWatch`.

## Approaches considered (background)

| Approach | Trade-off | |
|---|---|---|
| Add a Live Activity to the current structure | Quick, keeps every lifetime bug | |
| **App-wide cook session** | Moves code, removes the bug class | **Chosen** |
| Server push | Needs a backend and internet, no gain for a local probe | |

## Design

**Engine (`PerfecTempEngine`)** stays pure and is where the decisions are tested.
- `CookFrame` gains `etaToReadyS` and `readyCoreC`: when, and at what core temperature, it is right
  to pull. For a hold doneness this is the later of "at target" and "log reduction complete",
  forecast along the current heating rate.
- `markPulled()` and `markBackOnHeat()` are explicit user inputs. Cooling is still detected.
- `CookEngine.forecast(pullingAfterReadyS:)` gives the temperature curve ahead of now.
  `CookAlertPlan` says which alerts should be pending. Neither changes any state.

**App**
- `CookCoordinator` is created at launch by the app delegate, before any scene. It owns the probe
  manager, the running cook, saving, alerts and the Live Activity. Views only read it.
- An unfinished cook resumes by itself at launch, including a background relaunch by Bluetooth.
- Reconnect is a pending `connect`, which iOS keeps open while the app is suspended. It is issued
  again when Bluetooth comes back on.
- Alerts are local notifications with sound. Pull, past-target, not-safe, lost-probe and probe-moved are Time Sensitive.
  A backup pull alert is always scheduled for the predicted time, so it fires even if the app or
  the probe drops out.
- iOS 26+: an opt-in alarm that also sounds in silent mode (AlarmKit).
- Live Activity on the Lock Screen and in the Dynamic Island, with an "I've pulled it" button.

**Screens**: Pick (four pages: meat, cut, how done, probe; pages with one answer are skipped), Live cook, Pull now, Resting, Result, History. No tab bar.

## Limits

- A probe resting where it is only a few degrees hotter than the core cannot be told from the core.
- Setting the phone's clock back during a cook makes the app ignore readings until the clock has caught up.
- Force-quitting the app stops Bluetooth. The backup alert still fires.
- A Live Activity ends after 8 hours.
- The simulator has no Bluetooth. Locked-phone tracking must be confirmed on a real phone and probe.
- When iOS suspends the app, the Lock Screen card shows "Pull in 0:00" until iOS marks it stale, about
  2 minutes after its last update. Then it says "Check it now". The backup alert does not wait for that.
- The simulator's home screen crashes on any custom alarm sound (iOS 26.2), so simulator builds ring
  with the default tone. The iOS 27.3 simulator refuses alarm permission to every app.
- D and z values are the engine's own. They have not been checked against official guidance here.
