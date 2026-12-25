# Meat Temperature Tracking Engine

## Engineering Design Document

**Version:** 1.0
**Scope:** Real-time core-temperature tracking for culinary meat cooking, producing pathogen-safe, texture-optimal pull recommendations under 1 Hz probe telemetry.

---

## 1. Problem statement

Given a piece of meat with known species, cut geometry, and desired doneness, and a 1 Hz stream of core-temperature samples from an inserted probe, compute and continuously update:

1. A **target internal temperature** that is simultaneously food-safe and texture-optimal.
2. A **pull temperature** that, after carryover, lands the meat at the target.
3. A real-time **pull-time estimate** derived from the thermal trajectory.
4. A **safety ledger** tracking pathogen log-reduction accumulated across the entire thermal history (not just peak temperature).

The engine is a pure computational core with a stable input/output contract, suitable for embedding in a probe firmware, a mobile app, or a server-side cooking assistant.

---

## 2. Scientific foundations

### 2.1 Pathogen inactivation as a time-temperature integral

Food safety is not a threshold problem. It is an integral. The dominant model is first-order thermal inactivation with a temperature-dependent rate constant, parameterized by the D-value (time at temperature T to achieve one log10 reduction) and the z-value (the temperature change that shifts D by one decade).

For a reference pathogen at reference temperature `T_ref`, the accumulated log-reduction across a thermal history `T(t)` is:

```
log10_reduction(t) = integral from 0 to t of  10^((T(s) - T_ref) / z)  /  D_ref   ds
```

The regulatory target for RTE poultry is a 7-log Salmonella reduction; for RTE cooked beef, roast beef, and corned beef the regulatory requirement is 6.5-log per 9 CFR 318.17 [FSIS-A]. Ground meats require the full reduction be driven at the core because pathogens have been distributed throughout.

Reference D and z values used by the engine, sourced directly from the primary literature. Every value below is taken from a peer-reviewed thermal-death-time study on meat matrix (not broth or buffer), with the citation in the final column. These are representative values; the engine profile loader accepts fat-level-adjusted values from the same sources when composition is known.

| Pathogen target        | Matrix              | T_ref (°C) | D_ref (min) | z (°C) | Source |
|------------------------|---------------------|------------|-------------|--------|--------|
| Salmonella             | Ground chicken      | 60.0       | ~4.9        | 5.5    | [Juneja-2001b, Mazzotta-2000] |
| Salmonella             | Whole-muscle beef   | 60.0       | 2.03        | 3.94   | [Hassan-2023] |
| Salmonella             | Ground beef         | 60.0       | ~3.5        | 5.74   | [Murphy-2004] |
| Salmonella             | Ground pork         | 60.0       | ~3.5        | 5.7    | [Juneja-2001a] |
| Salmonella             | Chicken breast      | 60.0       | 4.68        | 6.45   | [OBryan-2006, via Baldwin] |
| Listeria monocytogenes | Ground beef         | 60.0       | ~6.1        | 6.01   | [Murphy-2004] |
| Listeria monocytogenes | Chicken breast      | 60.0       | 5.94        | 5.66   | [OBryan-2006, via Baldwin] |
| E. coli O157:H7        | Ground beef (lean)  | 60.0       | 3.17        | 6.0    | [Juneja-1997] |
| E. coli O157:H7        | Ground turkey       | 60.0       | 1.89        | 5.73   | [Murphy-2004] |

Notes on variance: D-values for a single pathogen vary by roughly a factor of two across matrices primarily because of fat content; higher fat has a protective effect attributed to lower water activity and thermal conductivity at the bacterial micro-environment [Murphy-2003]. Baldwin's sous-vide tables, widely used as engineering references, use D60 = 4.68 min (Salmonella) and D60 = 5.94 min (Listeria) in chicken from O'Bryan et al. 2006 [Baldwin-2012]. Whole-muscle Salmonella in beef is notably less heat-resistant than ground Salmonella in beef; the Hassan (2023) value of D60 = 2.03 min reflects this [Hassan-2023]. For engineering conservatism the engine uses the higher D-value in its category when uncertain.

The engine integrates in parallel for every pathogen relevant to the selected meat and reports the **minimum** accumulated reduction (i.e., the slowest-dying organism is binding) as the safety figure.

### 2.2 Why surface vs core matters

Whole-muscle cuts of beef and lamb have effectively sterile interiors; contamination is a surface phenomenon. A 52 °C core on a seared ribeye is safe because the surface has been held above 70 °C long enough to inactivate the only population of concern. This is the basis for "rare" being a legitimate doneness rather than a risk.

Ground, mechanically tenderized, injected, or comminuted meats have had surface flora redistributed throughout the mass, so the **core must reach** the time-temperature integral. The engine carries a boolean `surface_contaminated_only` flag per meat profile that determines whether safety is scored against the probe reading or against an assumed surface trajectory.

### 2.3 Texture and moisture

Texture is driven by three parallel processes, each with its own activation temperature. Ranges below are from differential scanning calorimetry and sensory studies on bovine muscle:

| Process                          | Range (°C) | Effect                                  | Source |
|----------------------------------|------------|-----------------------------------------|--------|
| Myosin denaturation              | 40 to 60   | Firming begins, sarcomere shrinks transversely | [Tornberg-2005, Martens-1982, Bruggemann-2010] |
| Collagen shrinkage to gelatin    | 56 to 62   | Connective tissue contracts then solubilizes over time | [Martens-1982, Lepetit-2008] |
| Actin denaturation               | 66 to 73   | Sharp moisture expulsion, meat becomes dry | [Martens-1982, Tornberg-2005] |

The window between myosin completion and actin onset (roughly 55 to 65 °C) is where tender whole-muscle cuts are juicy. Martens et al. (1982), using differential scanning calorimetry on bovine m. semimembranosus, showed that "total chewing work" and "total texture preference" scores peak in the 60 to 67 °C band, corresponding to denatured myosin and collagen with native actin [Martens-1982]. Kenji López-Alt's independent measurements of cooking loss in beef show a sharp inflection at ~66 °C where moisture loss accelerates, consistent with actin denaturation onset [LopezAlt-2015].

Tough cuts (shank, shoulder, ribs) must be held long enough above ~60 °C for substantial collagen hydrolysis; Baldwin (2012) demonstrates chuck roast held at 55 °C for 24 to 48 hours produces tender, medium-rare-doneness texture by this mechanism, and traditional braising at 85 to 95 °C achieves the same in hours rather than days [Baldwin-2012].

The engine encodes each meat profile with a target internal temperature chosen to sit in the appropriate texture window for its cut class.

### 2.4 Carryover (post-removal thermal equilibration)

When meat is removed from heat, the surface is hotter than the core. Heat continues to conduct inward until gradients equalize. Carryover magnitude scales with:

- Thickness squared (core is farther from surface)
- Surface-to-core temperature differential at removal
- Thermal diffusivity of the meat. Literature values for raw meat converge on a narrow band: beef 1.23 to 1.52 × 10⁻⁷ m²/s [Pan-2001, Markowski-2004]; pork 1.12 to 1.83 × 10⁻⁷ m²/s [Sosa-Morales-2006]; chicken white meat 1.28 to 1.42 × 10⁻⁷ m²/s [Siripon-2007]; fish 1.09 to 1.60 × 10⁻⁷ m²/s [Sanz-1987]. Baldwin's sous-vide calculations use α = 1.11 × 10⁻⁷ m²/s as a conservative worst-case, which underestimates heating rate and therefore cook time is a safe direction of error [Baldwin-2012]. The engine uses α = 1.3 × 10⁻⁷ m²/s as a species-neutral default with per-species overrides.
- Whether the meat is loosely tented (slows surface loss) or exposed

Empirical carryover for common scenarios:

| Cut class                       | Thickness  | Typical carryover |
|---------------------------------|------------|-------------------|
| Thin steak, pan-seared          | 2 cm       | 1 to 2 °C         |
| Thick steak, grilled            | 4 cm       | 3 to 4 °C         |
| Roast, oven                     | 8 cm       | 5 to 7 °C         |
| Large roast, oven               | 12 cm+     | 7 to 10 °C        |
| Sous-vide, any thickness        | any        | 0 °C (equilibrated) |

The engine models carryover with a reduced-order conduction estimate rather than a lookup, described in section 4.3.

---

## 3. System architecture

```
                +--------------------------+
  probe 1 Hz -->|  Ingest + filter         |
                +------------+-------------+
                             |
                             v
                +--------------------------+
                |  State estimator (EKF)   |<----+
                +------------+-------------+     |
                             |                   |
              +--------------+-------------+     |
              |                            |     |
              v                            v     |
   +------------------+         +--------------------+
   | Safety integrator|         | Trajectory model   |
   | (per pathogen)   |         | (1-D conduction)   |
   +--------+---------+         +---------+----------+
            |                             |
            v                             v
   +------------------+         +--------------------+
   | Safety ledger    |         | ETA + pull temp    |
   +--------+---------+         +---------+----------+
            |                             |
            +-------------+---------------+
                          v
                +--------------------------+
                |  Recommendation engine   |
                +------------+-------------+
                             |
                             v
                         output frame
```

Modules:

- **Ingest + filter** — accepts raw probe samples, rejects physically implausible deltas, runs a causal low-pass.
- **State estimator** — tracks core temperature plus its first derivative using an extended Kalman filter with a conduction-inspired process model.
- **Safety integrator** — for every relevant pathogen, maintains a running sum of the first-order inactivation integral.
- **Trajectory model** — projects forward under the current estimated rate and the meat's thermal profile to predict pull time and peak.
- **Recommendation engine** — reconciles texture target, safety ledger, and projected trajectory; emits pull advice.

---

## 4. Data model

### 4.1 Meat profile

The engine is data-driven. Every supported meat is a record of the following shape:

```yaml
meat_profile:
  id: beef_steak_ribeye
  label: "Beef steak, ribeye"
  cut_class: whole_muscle           # whole_muscle | ground | tough_cut | poultry | fish
  surface_contaminated_only: true
  pathogens_of_concern: [salmonella_beef, ecoli_o157h7]
  doneness_levels:
    - id: rare
      target_core_c: 52.0
      texture_window_c: [50, 54]
      min_required_log_reduction:
        salmonella_beef: 6.5
        ecoli_o157h7: 5.0
    - id: medium_rare
      target_core_c: 55.0
      texture_window_c: [54, 57]
    - id: medium
      target_core_c: 60.0
    - id: medium_well
      target_core_c: 65.0
    - id: well
      target_core_c: 71.0
  thermal:
    diffusivity_m2_s: 1.3e-7
    density_kg_m3: 1055
    specific_heat_j_kgK: 3500
  geometry_hints:
    shape: slab                     # slab | cylinder | sphere | irregular
```

The `texture_window_c` defines the acceptable band around the target; the engine reports the probe trajectory's position within this window. `min_required_log_reduction` is only enforced for doneness levels and pathogens where time-temperature safety is non-trivial (e.g., chicken "juicy" at 60 °C requires the integral to close).

### 4.2 Cook session input

```yaml
cook_session:
  meat_profile_id: beef_steak_ribeye
  doneness_id: medium_rare
  thickness_m: 0.04
  mass_kg: 0.45
  ambient_c: 180                    # oven, grill surface, water bath
  cook_method: oven                 # oven | pan | grill | sous_vide | smoker | braise
  start_core_c: 5.0
  rest_environment_c: 22            # for carryover modeling
  rest_tented: true
```

### 4.3 Output frame (emitted at 1 Hz)

```yaml
frame:
  t_s: 742
  probe_c: 49.8
  filtered_c: 49.76
  rate_c_per_min: 0.81
  rate_c_per_min_smoothed: 0.78

  target_core_c: 55.0
  pull_core_c: 52.3                 # back-calculated from carryover model
  eta_to_pull_s: 208

  projected_peak_c: 54.9            # after carryover, if pulled at pull_core_c now
  texture_window_position: 0.42     # 0 = lower bound, 1 = upper bound

  safety:
    salmonella_beef:
      log_reduction_accumulated: 4.1
      log_reduction_required: 6.5
      surface_credited: true        # whole muscle path, surface handles it
      binding: false
    ecoli_o157h7:
      log_reduction_accumulated: 3.2
      log_reduction_required: 5.0
      surface_credited: true
      binding: false

  state: approaching_pull           # heating | approaching_pull | pull_now | resting | overshot
  advice: "Pull in ~3.5 min. Rest 6 min tented."
  warnings: []
```

---

## 5. Signal processing

### 5.1 Ingest and outlier rejection

Probes produce occasional spikes from electromagnetic interference, partial probe dislodgement, or contact with bone. Raw samples are gated by a physical plausibility window:

```
|T_new - T_prev| <= max_physical_rate * dt + noise_margin
```

Meat cannot heat faster than roughly 3 °C/s at the probe tip under any realistic cooking condition; `max_physical_rate` is set to 0.5 °C/s which is already generous. Samples that violate the gate are held, not applied, for up to 3 consecutive samples; after that, the engine assumes the probe has moved and flags `probe_suspect` in warnings.

### 5.2 Low-pass filter

A causal exponential moving average with time-constant tau of 8 seconds is applied for display, in parallel to the EKF which is used for control decisions. This exists only to give humans a stable number to look at.

### 5.3 Rate estimation via EKF

State vector:

```
x = [ T_core, dT_core/dt ]^T
```

Process model (constant-rate with decay, because rate monotonically declines as the core approaches ambient in most cook regimes):

```
T_{k+1}    = T_k + dT_k * dt
dT_{k+1}   = dT_k * exp(-dt / tau_rate)
```

`tau_rate` is set from the meat profile and cook method (sous-vide: long tau; grill: short tau). Measurement model is direct: `z = T_k + v`, `v ~ N(0, R)` with R around 0.05 °C^2 for a well-seated thermistor.

The EKF gives a rate estimate that is responsive to genuine regime changes (e.g., water loss at 55 °C causes an apparent plateau from latent-heat-like effects) without being fooled by per-sample noise.

---

## 6. Pull-temperature calculation (carryover model)

Rather than using a hard-coded carryover lookup, the engine uses a reduced-order one-dimensional conduction model. Treat the meat as a slab of half-thickness `L` with initial core temperature `T_core` and surface temperature `T_surf` at the moment of removal.

During rest, with the oven gone, the boundary condition at the surface flips from heat-in to weak heat-out (convective loss to room air). For rest durations short relative to the diffusion timescale `L^2 / alpha`, the core continues to rise because the inward-moving thermal front is still carrying energy.

The engine estimates `T_surf` at pull time from the cook-method profile (an oven at 180 °C gives a surface asymptotically approaching 180 °C minus evaporative cooling, typically in the 140 to 160 °C band for an uncovered roast). It then solves the 1-D heat equation with insulated surface (tented case) or weakly convective surface (uncovered) for the rest duration and extracts `T_core(t_rest)`.

In practice a calibrated empirical fit is used at runtime because the full PDE is overkill:

```
carryover_c = k_meat * k_method * (T_surf - T_core) * (1 - exp(-t_rest / tau_rest))
```

with `tau_rest = L^2 / (pi^2 * alpha)` (first-mode time constant of the slab), and `k_meat`, `k_method` small dimensionless factors fitted against measured data for each cut/method pair. For a 4 cm steak pulled from a 180 °C oven and tented for 6 minutes, this reproduces the empirically-observed 3 to 4 °C carryover.

Pull temperature is then:

```
pull_core_c = target_core_c - carryover_c
```

`T_core` here is the core temperature at the pull, which is what we are solving for. The iOS engine solves it once by iterating `pull = target - carryover(pull)` (six rounds, the error shrinks about 30 times per round), so the pull temperature and the predicted peak stay put from the first reading. The web engine still recomputes carryover from the current core temperature every frame, so its pull threshold drifts by up to about 1.5 °C early in a cook. Both give the same moment to pull, because the two definitions meet exactly there.

---

## 7. ETA calculation

At each frame, given filtered rate `r` and pull temperature `p`:

```
eta_to_pull_s = max(0, (p - T_filtered) / r) * 60     # if r > 0
```

When `r` is below a minimum threshold (0.05 °C/min) the ETA is reported as `indeterminate` rather than a number trending toward infinity. This happens genuinely in sous-vide once the bath and core equalize, which is also the cue that the pasteurization clock is the binding constraint rather than temperature.

The projection is refined against the EKF's decaying-rate process model for longer horizons; naive linear extrapolation over-predicts time for cooks approaching equilibrium.

### A forecast that holds still (native engine)

The probe flickers by 0.1 °C and an oven switches on and off. Projected an hour ahead with the EKF rate, that moved the shown time up to 30 times a minute in simulated cooks. The native engine therefore keeps two rates:

- The EKF rate notices a change within seconds. It decides about the state, the rest and the probe.
- `SteadyPace` is the slope of a straight line fitted to the last few minutes (weights decay over 120 s, needs 90 s of readings). Only the forecast uses it. It has no decay term, so a steady climb is forecast without bias.

`SteadyTime` turns the forecast into the moment on screen. It shows nothing until the forecast has stayed within 10 % of the time left for 3 % of the time left, which skips the first minutes when the core has barely started to move. After that the moment only changes when it is off by more than 13 % of the time left, and at least 25 s. In simulated cooks of 35 to 143 minutes it changed 4 to 9 times.

Neither affects when the engine says to pull or what it counts as safe. The forecast is still a straight line, so when the climb slows down the time moves later in a few steps.

---

## 8. Safety integrator

For each pathogen in the meat's `pathogens_of_concern`, maintain:

```
L_p(t) = sum over samples of  (dt / 60) * 10^((T_sample_c - T_ref) / z_p) / D_ref_p
```

Only samples above a minimum meaningful temperature (48 °C) contribute; below that, the inactivation rate is effectively zero and including it just accumulates floating-point noise.

For whole-muscle cuts where `surface_contaminated_only = true`, the core integrator is informational only. A separate **surface integrator** runs against an estimated surface trajectory derived from the cook method. For direct-heat methods (grill, pan, broil), surface exceeds 120 °C within seconds of contact and the surface log-reduction closes in well under a minute; the engine simply credits this as satisfied after 60 seconds of cook time above method threshold.

For ground, poultry, or mechanically tenderized cuts, and for any doneness that lists a required log reduction (such as pork at 55 °C), the **core integrator is binding**. The engine will not emit `pull_now` until `L_p >= L_required` for every listed pathogen, even if the texture target has been reached. This is the case that makes a 60 °C "juicy chicken breast" legitimate: 60 °C held for roughly 35 minutes achieves the 7-log Salmonella reduction that 74 °C achieves instantly.

---

## 9. State machine

```
heating  --->  approaching_pull  --->  pull_now  --->  resting  --->  done
                     |                     |
                     +--> overshot <-------+
                              |
                              v
                           (advice: shorten rest or cool surface)
```

Transitions:

- `heating -> approaching_pull` when `eta_to_pull_s <= 120`.
- `approaching_pull -> pull_now` when `T_filtered >= pull_core_c` AND all binding safety ledgers closed.
- `pull_now -> resting` on user acknowledgement or when rate goes negative (meat removed from heat).
- `resting -> done` when the planned rest is over, or the rate has been below 0.1 °C/min for 60 s, AND all binding safety ledgers are closed. Food that needed a log reduction and did not get it never reaches `done`.
- Any on-heat state `-> overshot` when `T_filtered > overshoot_from + overshoot_tolerance` (default 2 °C).

`overshoot_from` is `target_core_c`, except for a doneness with a required log reduction. There it is the higher of the target and the core temperature at which the last ledger closed, and there is no overshoot before that. On a normal oven climb a 60 °C chicken breast passes 62 °C with less than half of its 7-log reduction done, so treating 62 °C as "too late" told the user to stop cooking unsafe meat. On that climb the ledger closes at about 65 to 69 °C, depending on the heating rate, and `pull_now` fires there.

`overshot` is recoverable in the sense that the engine will still report a useful final state, but it is a failure of the pull logic and should be surfaced clearly.

The native engine (`ios/PerfecTempEngine`) also has:

- Explicit input. `markPulled()` goes to `resting` from any on-heat state, `markBackOnHeat()` goes back to `heating`.
- Cooling only counts as "removed from heat" after the core has been seen to rise (0.2 °C/min for 30 s, or 3 °C in all for slow cooks). A room-temperature probe settling into cold meat cools too, and used to end in `done` with the meat at 5 °C.
- Before `pull_now`, cooling must also be deep and late enough to be a rest: 1.5 °C below the peak, and that peak within 5 °C of the pull temperature (or above 48 °C when a log reduction is required). A steak that sagged by 0.8 °C at 33 °C used to end as `done`.
- A rest the engine only assumed is taken back when the core climbs 2 °C again, or 2 °C past the expected carryover if the rest began at `pull_now`. What the user said with `markPulled()` is never overruled.
- `markPulled(atS:)` takes the moment it happened, so a pull after a silence does not count the silence as rest.
- A forecast of when it is right to pull (`eta_to_ready_s`, `ready_core_c`): the later of "at pull temperature" and "every ledger closed". For a linear climb the safety integral has a closed form, so with `k(T) = 10^((T - T_ref) / z) / D_ref` and rate `r`, the ledger closes at the `T1` where `z / (r ln 10) * (k(T1) - k(T0))` equals the missing log reduction.

---

## 10. Recommendation synthesis

The advice string is produced by a rule table over `(state, binding_safety, texture_window_position, rate_regime)`. A few representative rules:

| Condition                                                                 | Advice |
|---------------------------------------------------------------------------|--------|
| state = heating, rate high, eta > 15 min                                  | Continue cooking. |
| state = approaching_pull, safety ok                                       | Pull in ~{eta} min. Rest {t_rest} min tented. |
| state = approaching_pull, safety pending (poultry)                        | Not safe yet. Ready in ~{t_ready} at {ready_core} °C. |
| state = pull_now                                                          | Pull now. |
| state = overshot, small                                                   | Pulled late. Rest uncovered to limit further rise. |
| state = overshot, large                                                   | Past target. Serve as-is; next cook, pull {delta}°C earlier. |
| rate dropped sharply mid-cook, probe_suspect                              | Probe may have moved. Verify seating. |

---

## 11. Failure modes and handling

| Failure                          | Detection                                      | Response |
|----------------------------------|------------------------------------------------|----------|
| Probe dislodged                  | Rate spike beyond physical gate, 3+ samples    | Flag `probe_suspect`, freeze safety integrator until clean samples return. The native engine does more, see "Is the probe in the meat?" below. |
| Probe in fat pocket              | Rate anomalously high relative to model        | Flag, recommend reseating. Not auto-corrected. |
| Probe touching bone              | Reading high, rate low, below model trajectory | Flag, recommend reseating. |
| Cook interrupted (oven off)      | Sustained negative rate while state = heating  | Transition to `resting` speculatively, announce. |
| Power loss / session resume      | Gap in telemetry > 30 s                        | Do not extrapolate across gap; safety integrator resumes only from new samples. |
| Clock skew                       | Non-monotonic timestamps                       | Reject sample, log. |

The safety integrator is **monotonic**: it only ever increases, with one exception in the native engine (a probe found in a colder spot, below). Between two readings the lower one counts. Gaps in telemetry are treated as zero contribution (conservative). This means a session that was interrupted and resumed will under-report accumulated log-reduction, which is the correct direction of error.

### Is the probe in the meat? (native engine, `ProbeWatch`)

The gate above only catches jumps of more than 0.5 °C/s. A probe that slides into oven air, or was washed in hot water just before, changes more slowly, and that heat used to count as bacteria killed. In a test, a probe at 78 °C put into 5 °C chicken said "pull now" after 9 seconds.

A core changes slowly and air does not, so:

- **Left the meat**: a rise of more than 12 °C/min, a fall of more than 6 °C/min, a reading above 100 °C, or, above 40 °C, a rise of more than twice the recent pace. From then on nothing is credited, there is no forecast, and no state that depends on temperature is entered. After 60 s the app asks to check the probe.
- **Back in the meat**: calm for 30 s, and either at most 40 °C, or no hotter than the core can be by now at its old pace (+2 °C), or climbing evenly for 4 minutes. Air and water level off, meat keeps climbing. The last rule is also what a probe that was hot from the start has to pass.
- **Back, but more than 3 °C colder**: another spot, whose history nobody measured. Its log reduction starts at zero.
- Taking the probe out while the state is `pull_now` or `overshot` counts as pulling the meat.

`WanderingProbeTests` runs random cooks in which the true core is known and the probe wanders. In 6000 of them the engine said "pull" or "safe" too early in 6, each time with the probe resting where it was at most about 7 °C hotter than the core. That is the limit of what one temperature can tell. A probe that lies in air which heats up as slowly and evenly as meat is not recognised either.

The web engine has none of this. It does not credit held-back values or gaps, and shows `probe_suspect`.

---

## 12. Reference implementation sketch

```python
from dataclasses import dataclass, field
from math import exp, pow
from typing import Optional

@dataclass
class PathogenKinetics:
    name: str
    t_ref_c: float
    d_ref_min: float
    z_c: float

@dataclass
class MeatProfile:
    id: str
    cut_class: str
    surface_contaminated_only: bool
    pathogens: list[PathogenKinetics]
    doneness: dict  # id -> {target_core_c, texture_window_c, min_log_reduction}
    diffusivity_m2_s: float = 1.3e-7

@dataclass
class EngineState:
    t_s: float = 0.0
    t_filtered_c: Optional[float] = None
    rate_c_per_min: float = 0.0
    log_reductions: dict = field(default_factory=dict)
    last_sample_t: Optional[float] = None
    probe_suspect_count: int = 0

class TempEngine:
    def __init__(self, profile: MeatProfile, doneness_id: str,
                 thickness_m: float, cook_method: str, rest_tented: bool):
        self.profile = profile
        self.doneness = profile.doneness[doneness_id]
        self.thickness_m = thickness_m
        self.cook_method = cook_method
        self.rest_tented = rest_tented
        self.state = EngineState()
        for p in profile.pathogens:
            self.state.log_reductions[p.name] = 0.0

    def ingest(self, t_s: float, probe_c: float) -> dict:
        s = self.state
        dt = (t_s - s.last_sample_t) if s.last_sample_t is not None else 1.0

        # Plausibility gate
        if s.t_filtered_c is not None:
            if abs(probe_c - s.t_filtered_c) > 0.5 * dt + 1.0:
                s.probe_suspect_count += 1
                if s.probe_suspect_count < 3:
                    return self._emit(probe_c, flagged=True)
            else:
                s.probe_suspect_count = 0

        # EMA filter for display
        if s.t_filtered_c is None:
            s.t_filtered_c = probe_c
        else:
            alpha = 1 - exp(-dt / 8.0)
            new_filtered = s.t_filtered_c + alpha * (probe_c - s.t_filtered_c)
            # rate estimate
            raw_rate = (new_filtered - s.t_filtered_c) / dt * 60.0
            beta = 1 - exp(-dt / 15.0)
            s.rate_c_per_min += beta * (raw_rate - s.rate_c_per_min)
            s.t_filtered_c = new_filtered

        # Safety integrator
        if probe_c > 48.0:
            for p in self.profile.pathogens:
                contribution = (dt / 60.0) * pow(10.0, (probe_c - p.t_ref_c) / p.z_c) / p.d_ref_min
                s.log_reductions[p.name] += contribution

        s.last_sample_t = t_s
        s.t_s = t_s
        return self._emit(probe_c, flagged=False)

    def _carryover_c(self) -> float:
        # Simplified reduced-order estimate
        L = self.thickness_m / 2.0
        alpha = self.profile.diffusivity_m2_s
        tau = (L * L) / (3.14159 ** 2 * alpha)
        t_rest = 360.0  # nominal rest, 6 min
        t_surf_est = {"oven": 150, "grill": 200, "pan": 180,
                      "sous_vide": self.doneness["target_core_c"],
                      "smoker": 120, "braise": 95}.get(self.cook_method, 150)
        k_meat = 0.04
        k_method = 1.2 if self.rest_tented else 0.9
        dT_surf_core = max(0.0, t_surf_est - (self.state.t_filtered_c or 20))
        return k_meat * k_method * dT_surf_core * (1.0 - exp(-t_rest / tau))

    def _emit(self, probe_c: float, flagged: bool) -> dict:
        target = self.doneness["target_core_c"]
        carry = self._carryover_c()
        pull = target - carry
        t = self.state.t_filtered_c or probe_c
        r = self.state.rate_c_per_min
        eta = max(0.0, (pull - t) / r * 60.0) if r > 0.05 else None
        # ... state machine, advice, warnings ...
        return {
            "t_s": self.state.t_s,
            "probe_c": probe_c,
            "filtered_c": t,
            "rate_c_per_min": r,
            "target_core_c": target,
            "pull_core_c": pull,
            "projected_peak_c": t + carry if t > pull else target,
            "eta_to_pull_s": eta,
            "log_reductions": dict(self.state.log_reductions),
            "warnings": ["probe_suspect"] if flagged else [],
        }
```

This sketch omits the full state machine and recommendation table but captures the core numerical loop.

---

## 13. Calibration and validation

The engine has four categories of empirical parameters that require validation against measured cooks:

1. **Pathogen kinetics** (D, z). Taken from peer-reviewed literature and FSIS Appendix A; not calibrated per user.
2. **Thermal properties** (diffusivity, density, specific heat). Literature values per species are adequate; variation within a species is smaller than the modeling tolerance.
3. **Carryover fit parameters** (`k_meat`, `k_method`). These need per-cut-class calibration against a reference dataset of instrumented cooks. A reasonable validation set is 20 to 30 cooks per cut class with a second reference probe recording rest-period trajectories.
4. **Rate-estimator time constants** (`tau_rate` per cook method). Tuned so that EKF rate tracks finite-difference rate without lag on step changes (oven door open) but rejects sample noise.

A validation cook is considered passed if: predicted peak temperature after rest is within 1.5 °C of measured peak, and ETA error in the last 3 minutes before pull is within 30 seconds.

---

## 14. Extensions not in v1

- **Multi-probe fusion.** A second probe in a different region of the meat disambiguates probe-seating errors and gives a surface estimate directly.
- **Ambient-temperature probe.** Removes the need to assume cook-method surface temperatures from a lookup; improves carryover model.
- **Bayesian cut identification.** Given an unlabeled cook, infer cut class from the rate curve shape; useful for devices where the user does not configure the session.
- **Smoked-meat humidity coupling.** Evaporative cooling dominates the 70 to 95 °C range in barbecue ("the stall"); current model treats this as a rate anomaly rather than an explicit physical mechanism.
- **Pasteurization-time controller for sous-vide.** Actively recommend bath-temperature adjustments to hit a target pasteurization window alongside a texture window.

---

## 15. Summary

The engine treats cooking as a two-axis optimization: the texture axis (reversibly parameterized by target core temperature and carryover) and the safety axis (an irreversible integral over thermal history). The probe provides the only runtime signal; everything else is model. The 1 Hz output frame contains enough information to drive a UI, a firmware buzzer, or a larger assistant without exposing the internal state.

The scientific core is three facts: pathogen inactivation is an integral not a threshold, texture lives in a narrow window between myosin and actin denaturation, and carryover is a boundary-value conduction problem with a first-mode time constant that depends on thickness squared. Everything else is bookkeeping.

---

## 16. References

### Pathogen thermal inactivation kinetics

- **[Juneja-1997]** Juneja, V. K., Snyder, O. P. Jr., & Marmer, B. S. (1997). Thermal destruction of *Escherichia coli* O157:H7 in beef and chicken: determination of D- and z-values. *International Journal of Food Microbiology*, 35(3), 231-237. D-values in 90% lean ground beef: 21.13, 4.95, 3.17, 0.93, 0.39 min at 55, 57.5, 60, 62.5, 65 °C respectively; z = 6.0 °C. DOI: 10.1016/s0168-1605(96)01237-8

- **[Juneja-2001a]** Juneja, V. K., Eblen, B. S., & Ransom, G. M. (2001). Thermal Inactivation of *Salmonella* spp. in Chicken Broth, Beef, Pork, Turkey, and Chicken: Determination of D- and Z-values. *Journal of Food Science*, 66(1), 146-152. Foundational multi-matrix reference; D60 in pork around 3.5 min. DOI: 10.1111/j.1365-2621.2001.tb15597.x

- **[Juneja-2001b]** Juneja, V. K., Eblen, B. S., & Marks, H. M. (2001). Modeling non-linear survival curves to calculate thermal inactivation of *Salmonella* in poultry of different fat levels. *International Journal of Food Microbiology*, 70(1-2), 37-51. z-value for ground chicken = 5.5 °C; for ground turkey = 6.1 °C. PMID: 11759761

- **[Mazzotta-2000]** Mazzotta, A. S. (2000). D- and z-values of *Salmonella* in ground chicken breast meat. *Journal of Food Safety*, 20(1), 27-36. Commonly cited companion study to Juneja-2001b.

- **[Murphy-2002]** Murphy, R. Y., Duncan, L. K., Berrang, M. E., Marcy, J. A., & Wolfe, R. E. (2002). Thermal inactivation D- and Z-values of *Salmonella* and *Listeria innocua* in fully cooked and vacuum packaged chicken breast meat during postcook heat treatment. *Poultry Science*, 81(10), 1578-1583. DOI: 10.1093/ps/81.10.1578

- **[Murphy-2003]** Murphy, R. Y., Duncan, L. K., Johnson, E. R., Davis, M. D., & Smith, J. N. (2003). Thermal inactivation of *Salmonella* spp. and *Listeria innocua* in ground chicken breast meat and liquid medium. *Journal of Food Science*, 65(7), 1134-1137. Establishes fat-matrix protective effect for pathogens.

- **[Murphy-2004]** Murphy, R. Y., Martin, E. M., Duncan, L. K., Beard, B. L., & Marcy, J. A. (2004). Thermal process validation for *Escherichia coli* O157:H7, *Salmonella*, and *Listeria monocytogenes* in ground turkey and beef products. *Journal of Food Protection*, 67(7), 1394-1402. Ground beef D-values (55 to 70 °C) and z = 5.43 (E. coli), 5.74 (Salmonella), 6.01 (Listeria) °C. PMID: 15270492

- **[OBryan-2006]** O'Bryan, C. A., Crandall, P. G., Martin, E. M., Griffis, C. L., & Johnson, M. G. (2006). Heat resistance of *Salmonella* spp., *Listeria monocytogenes*, *Escherichia coli* O157:H7, and *Listeria innocua* M1, a potential surrogate for *Listeria monocytogenes*, in meat and poultry: a review. *Journal of Food Science*, 71(3), R23-R30. Source for Baldwin's D and z values for chicken pasteurization tables.

- **[Hassan-2023]** Hassan, S. et al. (2023). Thermal inactivation D- and z-values of *Salmonella* Enteritidis and *Salmonella* Typhimurium in whole-muscle beef. *Malaysian Applied Biology*. Whole-muscle beef D58 = 5.41, D60 = 2.03, D62 = 0.46, D64 = 0.18 min; z = 3.94 °C. DOI: 10.55230/mabjournal.v52i6.2776

- **[Doyle-Mazzotta-2000]** Doyle, M. E., & Mazzotta, A. S. (2000). Review of studies on the thermal resistance of Salmonellae. *Journal of Food Protection*, 63(6), 779-795. Meta-review of heat-resistance literature through 2000. DOI: 10.4315/0362-028X-63.6.779

### Regulatory basis

- **[FSIS-A]** USDA Food Safety and Inspection Service (2021). *FSIS Cooking Guideline for Meat and Poultry Products (Revised Appendix A).* https://www.fsis.usda.gov/sites/default/files/media_file/2021-12/Appendix-A.pdf. Requires 6.5-log Salmonella reduction for cooked beef, roast beef, corned beef (9 CFR 318.17); 7-log for RTE poultry (9 CFR 381.150). Provides time-temperature tables for validated processes.

- **[USDA-SafeCooking]** USDA FSIS Minimum Internal Temperature Chart. Instant-kill references: 63 °C (145 °F) with 3-min rest for whole cuts of beef, pork, lamb; 71 °C (160 °F) for ground meats; 74 °C (165 °F) for all poultry.

### Texture and protein denaturation

- **[Martens-1982]** Martens, H., Stabursvik, E., & Martens, M. (1982). Texture and colour changes in meat during cooking related to thermal denaturation of muscle proteins. *Journal of Texture Studies*, 13(3), 291-309. Foundational DSC + sensory study; established the 60 to 67 °C optimal texture window for beef m. semimembranosus. Myosin denaturation 40 to 60 °C; collagen 56 to 62 °C; actin 66 to 73 °C.

- **[Tornberg-2005]** Tornberg, E. (2005). Effects of heat on meat proteins - Implications on structure and quality of meat products. *Meat Science*, 70(3), 493-508. Comprehensive review of protein denaturation and water-holding capacity. DOI: 10.1016/j.meatsci.2004.11.021

- **[Lepetit-2008]** Lepetit, J. (2008). Collagen contribution to meat toughness: Theoretical aspects. *Meat Science*, 80(4), 960-967. Collagen thermal behaviour.

- **[Bruggemann-2010]** Brüggemann, D. A., Brewer, J., Risbo, J., & Bagatolli, L. (2010). Second harmonic generation microscopy: a tool for spatially and temporally resolved studies of heat-induced structural changes in meat. *Food Biophysics*, 5(1), 1-8. Myosin complete denaturation above 53 °C.

- **[Vaskoska-2021]** Vaskoska, R., Ha, M., Ong, L., Chen, G., White, J., Gras, S., & Warner, R. (2021). Myosin sensitivity to thermal denaturation explains differences in water loss and shrinkage during cooking in muscles of distinct fibre types. *Meat Science*, 179, 108521. Fibre-type dependence of denaturation temperatures. DOI: 10.1016/j.meatsci.2021.108521

- **[LopezAlt-2015]** López-Alt, J. K. (2015). *The Food Lab: Better Home Cooking Through Science*. W. W. Norton. Empirical moisture-loss curves vs. internal temperature in beef; inflection at ~66 °C. Not peer-reviewed but independently measured and widely replicated.

### Thermal transport properties

- **[Pan-2001]** Pan, Z., & Singh, R. P. (2001). Physical and thermal properties of ground beef during cooking. *LWT - Food Science and Technology*, 34(7), 437-444. Beef α = 1.23 to 1.33 × 10⁻⁷ m²/s. DOI: 10.1006/fstl.2001.0762

- **[Markowski-2004]** Markowski, M., Bialobrzewski, I., Cierach, M., & Paulo, A. (2004). Determination of thermal diffusivity of lyoner type sausages during water bath cooking and cooling. *Journal of Food Engineering*, 65(4), 591-598. Beef α = 1.35 to 1.52 × 10⁻⁷ m²/s.

- **[Sosa-Morales-2006]** Sosa-Morales, M. E., Tiwari, G., Wang, S., Tang, J., Garcia, H. S., & Lopez-Malo, A. (2006). Dielectric and thermal properties of pork and beef. *International Journal of Food Properties*. Pork α = 1.12 to 1.83 × 10⁻⁷ m²/s.

- **[Siripon-2007]** Siripon, K., Tansakul, A., & Mittal, G. S. (2007). Heat transfer modeling of chicken cooking in hot water. *Food Research International*, 40(7), 923-930. White chicken α ≈ 1.39 × 10⁻⁷ m²/s. DOI: 10.1016/j.foodres.2007.04.008

- **[Sanz-1987]** Sanz, P. D., Alonso, M. D., & Mascheroni, R. H. (1987). Thermophysical properties of meat products: General bibliography and experimental values. *Transactions of the ASAE*, 30(1), 283-289. Beef specific heat 3.5 kJ/kg·K; fish α = 1.09 to 1.60 × 10⁻⁷ m²/s.

- **[Sheen-2025]** Sheen, S., Huang, C. Y., & Ramaswamy, H. S. (2025). Thermophysical Properties of Cured and Uncured Beef, Pork, Poultry Meats, and Ready-to-Eat Hams Measured by the Transient Plane-Source Method. *Journal of Food Science*. Modern TPS measurements; k = 0.2 to 0.6 W/m·K, ρCp = 2.0 to 5.0 MJ/m³·K, α = 0.5 to 3.5 × 10⁻⁷ m²/s across cured and uncured meats. DOI: 10.1111/1750-3841.70727

- **[Baghe-Khandan-1981]** Baghe-Khandan, M. S., & Okos, M. R. (1981). Effect of cooking on the thermal conductivity of whole and ground lean beef. *Journal of Food Science*, 46(5), 1302-1305. Temperature dependence of k during denaturation. DOI: 10.1111/j.1365-2621.1981.tb04159.x

### Engineering synthesis references

- **[Baldwin-2008]** Baldwin, D. E. (2008). *A Practical Guide to Sous Vide Cooking*. http://douglasbaldwin.com/sous-vide.html. Engineering-grade reference that translates published D, z, and α values into consumer-useable pasteurization tables. The standard working reference in the space. Thermal diffusivity assumption α = 1.11 × 10⁻⁷ m²/s (conservative); surface heat transfer coefficient h = 95 W/m²·K.

- **[Baldwin-2012]** Baldwin, D. E. (2012). Sous vide cooking: A review. *International Journal of Gastronomy and Food Science*, 1(1), 15-30. Peer-reviewed synthesis of the above, including validation against measured temperature profiles in agar-gel phantoms. DOI: 10.1016/j.ijgfs.2011.11.002

- **[Baldwin-CRC]** Baldwin, D. E. (2022). *Sous Vide Cooking* (chapter). In *CRC Handbook of Food Engineering*. Includes heat-transfer equations and the "barbecue stall" explanation (evaporative cooling dominates the 65 to 75 °C surface regime, stalling core temperature rise). http://douglasbaldwin.com/media/Sous_Vide_Cooking_for_CRC_Handbook.pdf

- **[Myhrvold-2011]** Myhrvold, N., Young, C., & Bilet, M. (2011). *Modernist Cuisine: The Art and Science of Cooking*. The Cooking Lab. Volume 3 covers temperature-dependent meat texture in detail; independent validation of the Martens texture windows.

### Verification notes

- All D and z values in Section 2.1 are from peer-reviewed meat-matrix studies, not broth or buffer measurements. Matrix effect matters: D-values in chicken broth are consistently lower than in chicken meat [Juneja-2001a], so broth-derived values would over-predict lethality.
- The engine's default α = 1.3 × 10⁻⁷ m²/s sits near the geometric mean of the beef and chicken literature ranges and is within the Baldwin reference value ±20%.
- The 60 to 67 °C texture window [Martens-1982] is reproduced in independent sensory studies and informal empirical cooking-loss curves [LopezAlt-2015], giving it high confidence.
- FSIS Appendix A [FSIS-A] is the authoritative regulatory source for log-reduction targets in the US; EU regulations under Regulation (EC) 852/2004 and 853/2004 use broadly equivalent targets but with less prescriptive time-temperature tables.