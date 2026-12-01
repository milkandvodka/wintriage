# laptop-doctor

A [Claude Code](https://claude.com/claude-code) skill that diagnoses a misbehaving Windows laptop **from the machine's own evidence** - crash dumps, event logs, real measurements - fixes the actual cause one change at a time, and proves the fix. The scripts also work on their own, without Claude.

> Another AI looked at my laptop and confidently blamed an AMD network filter driver. The crash dump said otherwise.

## The case it was built from

An HP EliteBook 845 G11 (Ryzen 7 8840HS) had been getting worse for months:

- Wi-Fi dropping on good networks, the Wi-Fi tile vanishing from the taskbar, Settings' Wi-Fi page not opening
- the camera refusing to start after opening the lid
- restarts hanging, blue screens
- and "suddenly slow" - everything laggy

| Step | What the evidence said |
|---|---|
| Another AI's diagnosis | "AMD ZenProM S0i3 filter - AMD's changelog says 1.1.0.12 fixed a detach BSOD". The changelog line is genuine, but it describes a different failure, the filter appeared in **no** crash, and AMD's notes list it for other chipsets (Cezanne/Rembrandt) - AMD's own installer skips it on this laptop |
| Crash dump (WinDbg) | `0x9F_4_PCI_mtkwl6ex`: the **MediaTek Wi-Fi driver** never returned its network packets while Windows was resetting it, holding the PnP lock for 5 minutes. That one stuck lock explains the missing Wi-Fi tile, the camera, the hangs and the blue screen |
| Windows' crash archive | the same driver in buckets back to August (including a `Mini_Nbl_Leak` live dump) |
| Fix | MediaTek WLAN 3.6.0.1425 -> 3.7.0.1476 from HP's catalog for the exact model |
| "Still laggy" | real clock measured at **0.52 GHz** (rated 3.3-5.1). Task Manager-style counters can hide this |
| Cause | AMD PMF power driver 26.10.11.0 pushed by HP Support Assistant; `amdpmfservice` reset the power policy 5,000-9,500 times a day |
| Per-version test | 26.10.11.0 = 0.52 GHz, AMD's newest 26.10.15.0 = ~2.45 GHz, older 24.5.9.8 = 2.3-3.4 GHz -> kept 24.5.9.8 |

The findings were posted back to the [HP Community thread](https://h30434.www3.hp.com/t5/Business-PCs-Workstations-and-Point-of-Sale-Systems/SOLVED-ZBook-Firefly-14-G11-A-Ryzen-9-PRO-8945HS-locked-to/m-p/9747832) where others had the same problem.

## What it does

- **Read-only first.** `collect-evidence.ps1` snapshots crashes, archived crash buckets, noisy event sources, power-policy spam, live CPU state, thermals, processes stuck pinning a whole CPU thread, drivers, Wi-Fi events, broken devices and startup items - no admin, no changes.

## Does it actually help? (benchmark)
Three realistic requests, each run by an AI agent with and without the skill on the same laptop, read-only, graded against fixed criteria:

| Request | With skill | Without |
|---|---|---|
| "Blue screen last night, what crashed it?" | 5/5 | 5/5 |
| "Another AI says driver X caused it - is it right?" | 5/5 | 4/5 - called a genuine vendor changelog "possibly made up" |
| "Laptop feels laggy, figure out why" | 5/5 | 4/5 - found the CPU cap but not the cause; its advice would have reinstalled the bad driver |

Honest caveats: one run per configuration, on the machine the skill was built from (answer files hidden from the skill runs), so treat it as a sanity check, not proof. The baseline also caught something the first version missed (a sync process pinning one CPU thread) - the snapshot now checks for that.
- **Reads crash dumps for you.** `analyze-dump.ps1` runs WinDbg's analysis and prints the bucket, faulting driver, hardware ID and stack - including the PnP-lock holder for 0x9F, where the real culprit hides.
- **Measures real CPU speed.** `cpu-ghz.ps1` times compiled 1-cycle instructions, so it reports true GHz.
- **Checks drivers against the manufacturer's list for your exact model** (`hp-catalog.ps1` for HP), matched by the hardware actually present, comparing the real driver versions inside each package.
- **Changes things safely:** restore point, registry backups and an undo script first; one change at a time, measured before and after; asks before anything destructive.
- **Treats other diagnoses as hypotheses** - including ones from other AIs.

## Install

Requires Windows 10/11 and PowerShell 5.1 (built in). Optional: WinDbg (`winget install --id Microsoft.WinDbg -e`) for dumps, 7-Zip for unpacking driver packages.

```powershell
git clone https://github.com/milkandvodka/laptop-doctor "$env:USERPROFILE\.claude\skills\laptop-doctor"
```

Then just describe the problem to Claude Code: *"my laptop got laggy this week"*, *"wifi keeps disconnecting and the wifi icon disappeared"*, *"blue screen last night, what caused it?"*, *"another AI says driver X is the problem, is it right?"*

### Using the scripts without Claude
```powershell
cd "$env:USERPROFILE\.claude\skills\laptop-doctor\scripts"
powershell -NoProfile -ExecutionPolicy Bypass -File .\collect-evidence.ps1 -Days 30 -OutFile "$env:USERPROFILE\laptop-doctor\evidence.txt"
powershell -NoProfile -ExecutionPolicy Bypass -File .\cpu-ghz.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\copy-crash-evidence.ps1          # one UAC prompt, copies only
powershell -NoProfile -ExecutionPolicy Bypass -File .\analyze-dump.ps1 -Path "$env:USERPROFILE\laptop-doctor\<date>\crash"
powershell -NoProfile -ExecutionPolicy Bypass -File .\hp-catalog.ps1 -Details          # HP machines
```

## Layout
```
SKILL.md                      workflow Claude follows
scripts/                      the tools above
references/bugchecks.md       reading blue-screen codes and crash buckets
references/known-issues.md    dated, evidence-backed issues (AMD PMF 0.5 GHz, MediaTek MT7922 0x9F, ...)
references/safe-changes.md    restore points, driver installs, undo scripts, what to ask first
```

## Limitations
- Windows only. The manufacturer-catalog check covers HP today; other brands fall back to the vendor's own tools and Windows Update.
- `known-issues.md` is dated and can go stale - the skill re-verifies on the machine instead of trusting it.
- It can't fix hardware. When the evidence points at hardware (WHEA errors, failing disk), it tells you.

Contributions welcome - especially Dell/Lenovo catalog support and new known issues **with evidence** (bucket names, versions, measurements).
