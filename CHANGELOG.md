# Changelog

Versions are those of the iOS app. Web changes are marked.

## 0.2 (unreleased)

### Safety fixes

- The app could say "pull it" while meat that must be held at temperature was
  not yet safe. It now waits for the hold to finish. Also fixed on the web.
- A cook could end as ready to eat although the bacteria were not killed. It now
  says "Not safe yet" and asks to put the food back on the heat.
- A warm probe put into cold meat could end the cook within minutes.
- Heat measured outside the meat counted as bacteria killed. A probe that was hot
  when it went in, or slid into oven air, could make raw chicken "ready to eat".
  The app now notices, stops counting, and asks you to check the probe.
- A short dip in temperature could end a steak or pork cook as ready to eat, long
  before it was done, and no pull alert came.
- Web: heat was still counted while the probe was suspect or silent, and the cook
  stopped updating after 1800 readings (30 to 45 minutes).

### Added

- Tracking continues with the phone locked, and picks up by itself if iOS stops
  the app.
- Lock Screen card and Dynamic Island with the countdown and an "I've pulled it"
  button.
- Alerts with sound: 2 minutes before, time to pull, past the target, not safe
  yet, rested, probe lost, and probe out of the meat. A backup alert arrives if the readings stop.
- "Ring like an alarm" on iOS 26 and later.
- "I've pulled it" and "It's back on the heat".
- The peak you get if you pull now, in 2 minutes or in 5.
- App icon.

### Changed

- New design. The top edge of the meat is its temperature curve, and each of the
  12 cuts has its own look.
- Choosing what to cook is now one question a page: meat, cut, how done, probe.
  "Same as last time" skips to the probe.
- The time to the pull holds still. It shows whole minutes until the last five,
  appears once the forecast has settled, and moves only when it is clearly off.
- The pull temperature no longer drifts during a cook. Early on it could be up to
  1.5° off.

### Removed

- Tab bar, separate probe screen, confetti and stage badges.
