# RK3399 (RockPro64) boot-power state machine

How the board behaves on power application, and why the UART adapter
changes it.  Observed on a Pine64 RockPro64 v2.1, August 2026.

## States

- **COLD** — all power rails discharged.  The PMIC has no state.
- **RUNNING** — board powered on and booting/running.
- **LATCHED-OFF** — the RK808 PMIC latched into its off state by a clean
  power-off (power-button long-press, or software `poweroff`).  Survives
  as long as the rails retain charge — which a back-feeding adapter can
  maintain *indefinitely*.

## State diagram

```mermaid
stateDiagram-v2
    [*] --> COLD

    COLD --> RUNNING: VCC applied — auto-boot ✔

    RUNNING --> LATCHED_OFF: power-button long-press<br/>or software poweroff ✔
    RUNNING --> RUNNING: cable pulled and replugged quickly<br/>(rails bridge, PMIC state survives) ✔
    RUNNING --> COLD: cable pulled, rails discharge<br/>(≥ ~30-60 s; adapter TX high-Z or unplugged) ✔

    LATCHED_OFF --> RUNNING: power-button press ✔
    LATCHED_OFF --> LATCHED_OFF: VCC replugged while rails still held up<br/>(quick replug, or back-feeding adapter) ✔
    LATCHED_OFF --> COLD: everything unplugged (board + adapter),<br/>≥ ~60 s, rails fully discharge ✔
```

## The adapter variable

| Condition | Effect |
|---|---|
| No adapter attached | Rails collapse naturally after a cable pull; replug from COLD auto-boots. |
| Adapter attached, **TX actively driving** (normal UART firmware) | TX idles high into the unpowered SoC pin; current leaks through the protection diodes and holds the 3.3 V rail partially up.  The PMIC never discharges, so: replug after power-off does **not** auto-boot, and cold power-up with the adapter attached is unreliable ("fails to start", garbled 1 Hz symbols). |
| Adapter attached, **TX high-impedance until the board is powered** | Behaves exactly like "no adapter".  This is the fix for an always-connected adapter. |

### Recommended always-connected adapter firmware

1. At startup, configure the adapter's TX pin as a floating input
   (or input with weak pull-down).
2. Watch the adapter's RX pin: it floats low while the board is off,
   and idles **high** (driven 3.3 V) the moment the board powers up.
3. When RX reads stable high, switch TX to UART output mode.

With that, the board may be left connected permanently and still follows
the "no adapter" column of the table above.

## Practical rules

- Cable-pull power cycling needs the rails to collapse: unplug power
  **and** the adapter, wait ≥ 30-60 s, replug.
- If the board was powered off via button or software, a replug won't
  start it: press the power button (or do a full cold discharge first).
- For serial captures: start the logger, then power on by whatever
  dance the current state demands — the capture doesn't care.

## Verified checks

- ✔ COLD + VCC (no adapter) → auto-boot.
- ✔ LATCHED-OFF + replug with adapter attached → no boot, button needed.
- ✔ LATCHED-OFF + full unplug (board + adapter, 60 s) → auto-boot on replug.
- ✔ RUNNING + quick cable in-and-out → no cold reset of the PMIC state.
- ? COLD + VCC with adapter attached and TX driving — not cleanly tested;
  assumed unreliable per the back-feed mechanism.
