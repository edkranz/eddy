# Training science reference

This is the evidence base for the aio-fit training engine. Claude (through the MCP server instructions) and the engine both follow these rules. Each rule is labelled by how strong its evidence is. Constants marked **heuristic** are our own defaults, and the user can tune them.

Researched 2026-09-30.

## Recovery and frequency

- **"Wait 48h" is only a rough default.** Recovery depends on the dose.
  - With the same volume, sets taken to failure delayed neuromuscular and biochemical recovery by 24–48h compared with stopping short of failure (Morán-Navarro 2017).
  - In well-trained men, squat, bench and deadlift sessions needed 48–72h for soreness and damage markers to recover. Squat velocity took up to 96h (Belcher 2019).
- **Eccentric-heavy or unfamiliar work** causes the most damage and can take 3–7 days to recover from.
  - The repeated-bout effect shrinks this quickly.
  - In untrained lifters, early muscle protein synthesis mostly goes to repairing damage (Damas 2016).
- **Frequency:** when weekly volume is equated, frequency does not matter much for hypertrophy (Schoenfeld 2019; Pelland 2025). Frequency helps strength, with diminishing returns (Pelland 2025). Treat frequency as a way to spread weekly volume.

## Volume (strong evidence)

- **Fractional set counting:** primary muscle = 1, synergist = 0.5, otherwise 0. Across 67 studies, this predicted hypertrophy and strength best (Pelland 2025).
- **Hard set:** a set ending at **RIR ≤ 4**. Hypertrophy increases as sets end closer to failure. Strength barely depends on it (Robinson 2024).
- **Weekly default target:** **10–20 hard sets per muscle**, editable. The RP landmarks (MV/MEV/MAV/MRV) are coaching heuristics, not measured values.
- **Load:** within about 5–30 reps, hard sets give similar hypertrophy. Load is not part of the stimulus score.

## Fatigue model (model shape is evidence-informed, constants are **heuristic**)

```
set_fatigue = role (1 | 0.5) × E(RIR) × M
  E: RIR0=1.0, 1=0.9, 2=0.8, 3=0.65, 4=0.5, ≥5=0.15
  M: ×1.2 if set to failure; ×1.3 if eccentric-heavy or exercise new to the user
F_m(t) = Σ set_fatigue_i × exp(−(t − t_i)/τ_m)
  τ ≈ 24h small upper-body muscles, 30h default, 36h quads/hamstrings/glutes
  ×1.3 untrained, ×0.85 trained
recovery_m(t) = 100 × max(0, 1 − F_m(t)/C_m)
  C ≈ 8 fractional hard sets
```

- **Planning rule:** schedule a muscle only when it is ≥ 85–90% recovered **and** still under its weekly target.
- **Banister fitness–fatigue model:** conceptually sound, but it predicts poorly without fitting to each person. We use its fatigue half only.

## Progression (strong evidence)

- **Double progression:** pick a rep range. When all sets reach the top of the range at the target RIR, add 2.5–5% load.
- **RIR/RPE autoregulation:** RIR-based RPE is reliable in trained lifters (Zourdos 2016). RPE-based loading matched or beat fixed %1RM (Helms 2018).
- **e1RM:** Epley `w × (1 + r/30)` with `r = reps + RIR`. Use sets of 10 reps or fewer only (LeSuer 1997).

## Deloads (moderate evidence)

- A full week off mid-program slightly reduced strength gains and made no difference to hypertrophy (Coleman 2024).
- Consensus: cut volume by about 30–50% every 4–8 weeks (Bell 2023).
- **Prefer reactive triggers:**
  - e1RM stalled or falling for 2 or more sessions;
  - RIR drifting at the same load;
  - recovery repeatedly failing to rebound.

## Grease the groove (weak or indirect evidence)

- No peer-reviewed trial of GTG itself exists. The support is indirect: strength responds to frequency, and practising a skill makes you better at that skill.
- **Protocol (Tsatsouline):**
  - sets of about 40–60% of max reps;
  - never near failure;
  - several sets a day, most days;
  - retest max every 1–2 weeks.
- **How we count it (heuristic):**
  - each set's RIR is estimated as `estimated max − reps`. The estimated max is the higher of the latest max test and the most reps in one set in the last 14 days (workout sets at body weight and GTG sets). Early in a GTG block the real max climbs faster than the last test, so the test alone overstates effort;
  - a set at or below 60% of the estimated max is in the protocol band: E = 0.15 and never a hard set, whatever its RIR. With a low max the absolute RIR overstates these sets (4 of 8 is RIR 4), yet they are spread hours apart and stop far from failure;
  - above 60%, fatigue uses the same E(RIR) table as any other set, and a set at RIR ≤ 4 counts as a hard set in weekly volume (primary 1, synergist 0.5). Sets at RIR 5 or more do not;
  - with no max test and no comparable set, every GTG set counts as fatigue at E = 0.15 and never as volume.

## Protein (strong evidence)

- **1.6 g/kg/day.** The upper 95% confidence limit is about 2.2 g/kg (Morton 2018).
- About 0.4 g/kg per meal across 4 or more meals (Schoenfeld & Aragon 2018).
- The daily total matters much more than how it is split. A 100 g single dose raised muscle protein synthesis for over 12h (Trommelen 2023).

## Sources

- Morán-Navarro 2017: https://link.springer.com/article/10.1007/s00421-017-3725-7
- Belcher 2019: https://cdnsciencepub.com/doi/10.1139/apnm-2019-0004
- Pelland 2025: https://link.springer.com/article/10.1007/s40279-025-02344-w
- Robinson 2024: https://link.springer.com/article/10.1007/s40279-024-02069-2
- Saric 2019: https://journals.lww.com/nsca-jscr/abstract/2019/07001/high_resistance_training_frequency_enhances_muscle.16.aspx
- Coleman 2024: https://peerj.com/articles/16777/
- Pancar 2026: https://pmc.ncbi.nlm.nih.gov/articles/PMC13031491/
- Trommelen 2023: https://www.cell.com/cell-reports-medicine/fulltext/S2666-3791(23)00540-2
- Cited but not re-verified:
  - Schoenfeld 2016 and 2019 (frequency)
  - Damas 2016
  - Zourdos 2016
  - Helms 2018
  - LeSuer 1997
  - Bell 2023
  - Morton 2018
  - Schoenfeld & Aragon 2018

## Cardio: runs and rides imported from Apple Health (constants are **heuristic**)

No peer-reviewed formula converts cardio into strength "set-equivalents" (SE).

- **Gravl:** uses a light, moderate or hard rating. Light has no leg impact, moderate blocks legs for 24–48h, and hard blocks them for 48–72h.
- **Fitbod:** uses unpublished models.

**We use Banister TRIMP for intensity:**

```
HRr   = (HRavg − HRrest)/(HRmax − HRrest)
TRIMP = minutes × HRr × 0.64·e^(1.92·HRr)      (female constants 0.86, 1.67)
SE_total = TRIMP / 30
  no HR: (minutes/10) × IF, IF = easy .3 / steady .5 / tempo .75 / intervals 1.0
  ×1.25 if > 90 min
fatigue_m = SE_total × w_m
  running: calves 1.0, quads 0.8, glutes 0.6, hamstrings 0.5, hip_flexors 0.5
  cycling: (quads 1.0, glutes 0.6, hamstrings 0.3, calves 0.3, hip_flexors 0.3) × 0.7
```

- **Sanity check:** a 45 min easy run comes to about 1.8 SE. A 50 min tempo run comes to about 4.6 SE, which leaves calves around 40% recovered. That roughly matches Gravl's 48–72h rule for hard efforts.
- **Override:** after an import, the user can set light, moderate or hard to replace the computed intensity.

### Eccentric-damage pool

- **Why a separate pool:** downhill and long runs cause eccentric damage that recovers more slowly. After 60 min of downhill running, quad strength was down 10% at 48h and took about 4 days to recover (EJAP 2023).
- **Heuristic:** `0.5 SE × descent_m/100`, split 0.7 to quads and 0.3 to calves.
- **Decay:** this goes into a **second fatigue pool with τ ≈ 60h**.
- **Repeated-bout effect:** scale the pool down by up to 50% after 3 or more hilly runs in 14 days.
- **Missing descent:** Health often gives only elevation ascended. In that case, assume descent equals ascent.

### Interference effect

- **Wilson 2012:** running hurt strength and hypertrophy gains; cycling did not.
- **Schumann 2022:** no loss of hypertrophy or maximal strength overall. Explosive strength gains were blunted, mainly when both were done in the same session.
- **Robineau 2016:** a 0h gap hurt strength gains compared with 6h or 24h gaps.

**Rules:**
- Easy (Zone 2) runs: unrestricted.
- Hard or long runs:
  - within 6h of heavy leg training: warn;
  - within 24h: soft warning.
- Same session: lift first, then run.
- Leg-day conditioning: prefer cycling.

## Stretching and mobility

- **Recovery:** stretching does not reduce DOMS (Herbert 2011, Cochrane). The Delphi 2025 consensus does not recommend it for recovery. In the model, **stretching is fatigue-neutral** and gives no recovery credit.
- **Loaded or long-duration stretching** can build some muscle and strength. The Warneke 2024 meta-analysis found strength d = 0.30 and hypertrophy d = 0.20. Only long, frequent doses worked: 15 min or more per muscle, 5 or more times a week, for 6 weeks or more (Wohlann 2023, Warneke 2023). This is an optional supplementary mode. If it is 15 min or more per muscle, add about 0.25 SE.
- **Flexibility dose:**
  - gains plateau at about **10 min per week per muscle** and about 4 min per session (Sports Med 2024);
  - static and PNF stretching are equivalent and both beat dynamic or ballistic stretching;
  - full-ROM lifting improves ROM as much as stretching does (Afonso 2021);
  - Delphi 2025: 2–3 sets of 30–120s per muscle, daily.
- **Flexibility metrics:**

  | Skill | Metric |
  |---|---|
  | Toe touch / pike | fingertip-to-floor, cm |
  | Front splits | hip-to-floor, cm |
  | Middle splits | angle ° or pubis-to-floor, cm |
  | Pancake | straddle angle ° plus chest-to-floor, cm |
  | Bridge | hand-to-heel, cm |
  | Deep squat | flat-heel hold, s |
  | Ankle | knee-to-wall, cm (≥10 cm is normal) |
  | Overhead | dowel dislocate grip width, cm |
  | Hamstrings | straight-leg raise ° (>110° is excellent) |

### Sources

- Gravl cardio: https://help.gravl.ai/en/articles/11736044-the-impact-of-cardio-on-your-workouts
- TRIMP: https://fellrnr.com/wiki/TRIMP
- Wilson 2012: https://pubmed.ncbi.nlm.nih.gov/22002517/
- Schumann 2022: https://link.springer.com/article/10.1007/s40279-021-01587-7
- Downhill running (EJAP 2023): https://link.springer.com/article/10.1007/s00421-023-05412-z
- Herbert 2011: https://pubmed.ncbi.nlm.nih.gov/21735398/
- Delphi 2025: https://pmc.ncbi.nlm.nih.gov/articles/PMC12305623/
- Warneke 2024: https://link.springer.com/article/10.1186/s40798-024-00706-8
- Wohlann 2023: https://link.springer.com/article/10.1007/s00421-023-05413-y
- Stretching dose (2024): https://pubmed.ncbi.nlm.nih.gov/39614059/
- Konrad 2023: https://www.sciencedirect.com/science/article/pii/S2095254623000571
- Afonso 2021: https://pubmed.ncbi.nlm.nih.gov/33917036/
