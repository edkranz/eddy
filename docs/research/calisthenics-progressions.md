# Calisthenics progressions: seed reference

This file is the structure for the skill-tree seed data (`data/skills/*.json`). The step order follows the Overcoming Gravity 2 (OG2) charts and the r/bodyweightfitness Recommended Routine (RR). All descriptions and form cues in the app are written by us. We do not copy any source text.

Researched 2026-09-30.

## Conventions

- **Tracking types:** R = reps, H = hold (seconds), N = negatives. A negative is a controlled eccentric rep lasting 3–5 s, logged as a rep.
- **Default unlock rules** (step-level criteria override these):

  | Step type | Unlock rule |
  |---|---|
  | Dynamic (R) | **3×8** at RIR ≤ 2. Work in 3×5–8, and after you unlock a step, restart the next one at 3×5 (RR). |
  | Static (H) | **3×10–15 s** clean holds. Early and easy steps use 3×20–30 s. |
  | Negatives (N) | **3×3–5 at 5 s** each. |

- Thresholds not found in OG2 or the RR (for example, human flag steps and one-arm pull-up gates) are common coaching defaults, **not canon**. They are tunable.

## Skills

```yaml
planche:
  muscles: {primary: [front_delts, serratus], secondary: [chest, biceps, forearms, abs]}
  straight_arm: true
  prereq: [dips 3x8]
  steps: [Planche lean H, Frog stand H(3x30s), Straight-arm frog stand H, Tuck H, Adv tuck H, Straddle H, Half-lay/1-leg H, Full H]
front_lever:
  muscles: {primary: [lats, traps], secondary: [rear_delts, abs, biceps]}
  straight_arm: true
  prereq: [pull-up 3x8]
  steps: [Tuck H, Adv tuck H, 1-leg H, Straddle H, Half-lay H, Full H]
  accessories: [FL raises R, FL rows R, FL negatives N]
back_lever:
  muscles: {primary: [lats, rear_delts, front_delts, biceps], secondary: [chest, abs]}
  straight_arm: true
  steps: [German hang H, Skin the cat R, Tuck H, Adv tuck H, Straddle H, Half-lay/1-leg H, Full H]
  note: German hang conservatively (biceps tendon / shoulder)
l_sit_v_sit_manna:
  muscles: {primary: [hip_flexors, abs], secondary: [triceps, traps, quads]}
  steps: [Foot-supported L H, Tuck L H, 1-leg bent L H, L-sit H, Straddle L H, V-sit 45/75/100/120/140/155/170° H, Manna H]
  unlock: 3x10-30s per step; L-sit 1x60s before V-sit work
handstand:
  muscles: {primary: [front_delts, side_delts, traps], secondary: [triceps, forearms, abs]}
  steps: [Wall plank H, Back-to-wall HS H, Chest-to-wall HS H(60s), Toe/heel pulls R, Freestanding HS H(10→30→60s)]
  branch: [One-arm HS]
hspu:
  muscles: {primary: [front_delts, triceps], secondary: [traps, chest]}
  prereq: [chest-to-wall HS 30-60s]
  steps: [Pike push-up R, Elevated pike R, Headstand PU R, Wall HSPU negative N, Wall HSPU R, Deficit wall HSPU R, Freestanding HSPU R, Rings HSPU R]
muscle_up_bar:
  muscles: {primary: [lats, chest, triceps], secondary: [biceps, abs, forearms]}
  prereq: [pull-up 8-10, dips 8-10, chest-to-bar pull-up 3x5]
  steps: [Explosive pull-up R, MU negative N, Kipping MU R, Strict MU R, Wide/no-false-grip MU R]
muscle_up_rings:
  prereq: [false-grip hang H, ring dips 3x8, RTO support H]
  steps: [False-grip pull-up R, Low-ring transition R, MU negative N, Kipping ring MU R, Strict ring MU R]
pull_up_to_oap:
  muscles: {primary: [lats, biceps], secondary: [rear_delts, traps, forearms]}
  steps: [Scapular pull R, Arch hang R, Negative N, Pull-up R, L-pull-up R, Archer/typewriter R, Weighted pull-up R (gate +40-50% BW), Assisted OAP R, OAP negative N, OAP R]
  alt: [Assisted pull-up (band/machine) R]
push_up_to_oapu:
  muscles: {primary: [chest, triceps, front_delts], secondary: [serratus, abs]}
  steps: [Wall R, Incline R, Knee R, Push-up R, Diamond R, Archer R, Uneven R, Elevated OAPU R, Straddle OAPU R, Straight-body OAPU R]
  branch: [Pseudo-planche push-up R → planche tree]
  unlock: 3x8; archer/uneven 3x10-15/side before OAPU
pistol_shrimp:
  muscles: {primary: [quads, glutes], secondary: [adductors, calves]}
  steps: [Assisted squat R, Squat R, Split squat R, Bulgarian split squat R]
  branches:
    pistol: [Box pistol R, Counterbalanced pistol R, Pistol R, Weighted pistol R]
    shrimp: [Beginner shrimp R, Intermediate shrimp R, Advanced shrimp R]
dragon_flag:
  muscles: {primary: [abs, obliques], secondary: [lats, hip_flexors, glutes]}
  steps: [Lying leg raise R, Tuck DF H, Adv tuck DF H, DF negative N, 1-leg DF H, Straddle DF H, Full DF N→R]
  unlock: holds 3x10s; negatives 3x3-5 @5s; full reps 3x5-8
nordic_curl:
  muscles: {primary: [hamstrings], secondary: [glutes, calves]}
  steps: [Romanian deadlift R, Single-leg RDL R, Isometric nordic H(3x10-20s), Banded nordic R, Eccentric nordic N, Full nordic R, Weighted nordic R]
human_flag:
  muscles: {primary: [lats, obliques, side_delts], secondary: [lower_back, forearms, triceps]}
  straight_arm: true
  prereq: [pull-up 3x8, dips 3x8, side plank 60s]
  steps: [Vertical flag H, Tuck flag H, Adv tuck flag H, 1-leg flag H, Straddle flag H, Full flag H]
  unlock: 10-15s per step
dips:
  muscles: {primary: [chest, triceps, front_delts], secondary: [lats, abs]}
  bar: [Support hold H(3x30-60s), Negative N, Bar dip R, L-dip R, Weighted dip R]
  rings: [Ring support H, RTO support H, Ring dip negative N, Ring dip R, RTO dip R, Weighted ring dip R]
```

## Straight-arm skills and connective tissue

- **Evidence:** tendons adapt to loading more slowly than muscle (Magnusson & Kjaer 2008). Tendon collagen synthesis stays raised for about 3 days after a bout, versus about 24–48 h for muscle protein synthesis. Structural remodelling of tendon is slow.
- **Coaching practice (Steven Low):**
  - train straight-arm skills 2–3×/week;
  - prepare wrists and elbows first;
  - progress conservatively.
- **App behaviour:**
  - tag `straight_arm` skills;
  - warn Claude against more than one step jump per ~2 weeks;
  - flag straight-arm sessions closer than 48 h apart.

## Effort for holds

- **No validated "seconds in reserve" scale exists.** The app asks for an RIR-style "could have held ~N more seconds" on the same 0–5 scale and maps it into the engine's E(RIR).
- **Hold-to-rep equivalence (Steven Low):** 1 concentric rep ≈ 2 s isometric ≈ 3 s eccentric. The engine converts holds into rep-equivalents where it needs volume.

## Bodyweight load

- **Share of bodyweight moved (Ebben 2011; `bw_factor` per exercise):**

  | Exercise | `bw_factor` |
  |---|---|
  | Push-up | 0.64 |
  | Knee push-up | 0.49 |
  | Feet elevated 30 cm | 0.70 |
  | Feet elevated 61 cm | 0.74 |
  | Hands elevated 30 cm | 0.55 |
  | Hands elevated 61 cm | 0.41 |
  | Pull-up / dip | 1.0 (convention) |

- **Effective load** = `BW × bw_factor + added_kg − assist_kg`.
- **Bands:** the user sets kg per band. Rogue ratings as defaults:

  | Colour | Default kg |
  |---|---|
  | Orange | 4 |
  | Red | 8 |
  | Blue | 14 |
  | Green | 18 |
  | Black | 29 |
  | Purple | 43 |

  Band assistance is largest at the bottom of the rep, so e1RM for band-assisted sets is flagged as approximate.

## Sources

- OG2 charts: https://www.calisthenics-101.co.uk/wp-content/uploads/2020/05/Overcoming-Gravity-2nd-Edition-Exercise-Charts.pdf and https://stevenlow.org/overcoming-gravity/
- BWF RR: https://antranik.org/rr/ · https://gist.github.com/sgup/f10f1d57e54b7876495f4bafb6d697eb
- Steven Low: https://stevenlow.org/the-fundamentals-of-bodyweight-strength-training/ · https://stevenlow.org/prilepin-tables-for-bodyweight-strength-isometric-and-eccentric-exercises/
- Tendons: https://physoc.onlinelibrary.wiley.com/doi/10.1113/jphysiol.2007.139105 · https://onlinelibrary.wiley.com/doi/10.1111/j.1469-7580.2006.00549.x · https://gmb.io/tendon-strength/
- Push-up kinetics: https://ojs.ub.uni-konstanz.de/cpa/article/view/4457/4146
- Bands: https://www.roguefitness.com/rogue-monster-bands
- Human flag: https://gymless.org/human-flag/ · Dragon flag: https://ericflag.com/en/blogs/info/dragon-flag · Nordic: https://simplifaster.com/articles/nordic-curls-hamstring/
