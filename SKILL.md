---
name: laptop-doctor
description: Evidence-first diagnosis and safe repair of Windows laptops and PCs - blue screens (BSOD) and crash dumps, Wi-Fi dropping or vanishing from the taskbar, devices like the camera not starting, sudden slowness/lag or a CPU stuck at low GHz, outdated or bad drivers, and auto-start bloat. Use this whenever someone says their Windows machine is slow, laggy, freezing, crashing, rebooting, disconnecting or "acting weird", asks to update or check drivers, or pastes another tool's or AI's diagnosis and wants it double-checked or applied - even if they never mention dumps, drivers or event logs.
---

# Laptop Doctor

Diagnose a misbehaving Windows machine from its own evidence, fix the actual cause, and prove the fix with a measurement. This skill came from a real case where a confident AI diagnosis named the wrong driver, the crash dump named the right one, and a later "it's laggy" complaint turned out to be a power driver pinning the CPU far below its rated speed - invisible in Task Manager.

All scripts live in `scripts/` next to this file; reference docs in `references/`. Run scripts with
`powershell -NoProfile -ExecutionPolicy Bypass -File <skill-dir>\scripts\<name>.ps1`.

## Principles (and why)

- **Evidence beats theories.** A pasted diagnosis - from another AI, a forum, a friend - is a hypothesis. Check it against the machine's own records (crash dumps, event logs, measurements) before acting on it. In the source case the blamed driver never appeared in a single crash - even though the vendor changelog it quoted was genuine. A true fact can still support a wrong conclusion: check whether the quoted fix matches *this* failure, and look for vendor notes in the package itself (component `ReleaseNotes.txt` files), not only on the website, before calling a quote made up.
- **Read before you write.** Gather everything read-only first. Change things only once the evidence points somewhere, because every change also changes the evidence.
- **One change, then measure.** Each fix is a hypothesis test: change one thing, re-measure the same way, keep or revert. Bundled "update everything" runs make it impossible to tell what helped - in the source case a vendor chipset installer quietly made the CPU problem worse, and only per-version measurement showed it.
- **Always leave a way back.** Restore point, registry exports and an undo script before the first change, saved in a durable folder such as `%USERPROFILE%\laptop-doctor\<yyyy-mm-dd>\`. Temp/scratch folders can be wiped on reboot, and you will reboot.
- **Say what you don't know.** If a number comes from one counter only, or a forum claim couldn't be verified, say so. Users act on your confidence.

## Workflow

### 1. Listen, then snapshot

Get the symptoms and when they started. "Suddenly" means something changed - a driver, a Windows update, an OEM tool's batch install - so ask about recent updates if the user knows.

Then take the read-only snapshot (no admin, changes nothing):

```
scripts\collect-evidence.ps1 -Days 45 -OutFile %USERPROFILE%\laptop-doctor\<date>\evidence.txt
```

Read all of it. It covers crashes and unexpected shutdowns, archived crash buckets, the noisiest event sources, power-policy spam, live CPU state, thermals, battery/charger, third-party drivers, Wi-Fi events, broken devices, and startup items. Then follow whichever branches below match - often more than one.

### 2a. Blue screens, freezes, sudden reboots

Event 41 (Kernel-Power) with no matching 1001 bugcheck = a hard hang or forced power-off. A 1001 "rebooted from a bugcheck" = a real blue screen with a dump.

1. Copy dumps and Windows' archived crash reports out of the protected folders: `scripts\copy-crash-evidence.ps1 -Dest <durable folder>\crash` (one UAC prompt; copies only).
2. Install WinDbg if missing - `winget install --id Microsoft.WinDbg -e` (Microsoft-signed, per-user) - then run `scripts\analyze-dump.ps1 -Path <durable folder>\crash`. It prints each dump's bucket, faulting image and stack, and for bugcheck 0x9F subcode 4 it also dumps the thread holding the PnP lock, which is where the real culprit shows up. It also lists the bucket of every archived crash report by date.
3. Line the buckets up by date. The same driver across weeks or months is your answer; a single odd bucket may be noise.
4. Interpret with `references/bugchecks.md`. Common misread: 0x9F with Arg1=0x4 means "timed out waiting for the PnP lock", not "a device failed to power up" - you must look at the lock holder's stack.
5. Tie the dump to the event timeline, e.g. "Wi-Fi: limited connectivity -> automatic recovery (adapter reset) -> service timeouts -> bugcheck 5 minutes later".

### 2b. Slow, laggy, "suddenly slow"

1. Rule out the ordinary first, from the snapshot: the first ~15 minutes after boot (indexing, OneDrive, post-driver-install work), a disk under ~10% free, one process hogging CPU or RAM. Check the "pinning a whole CPU thread" section: a process spinning one thread shows as only ~6% CPU on a 16-thread laptop but steals a full core for hours (a stuck sync client writing logs nonstop is the classic case). Background apps using a few hundred MB on a 16-32 GB machine are not the cause - say so honestly even if the user hates those apps.
2. Measure the real clock: `scripts\cpu-ghz.ps1`. It times compiled 1-cycle instructions, so the result is the true GHz, single-core and all-core. Do not trust Task Manager's "Speed" - it can show a plausible 2.47 GHz while the chip really runs at 0.5.
3. If the CPU sits far below its base clock or never boosts: check thermal zones (snapshot), retest on battery vs charger (an underpowered USB-C charger triggers throttling), then suspect the vendor power framework - AMD PMF on Ryzen laptops, Intel DTT/IPF on Intel. Thousands of `UserModePowerService` Event 12 "reset policy scheme" entries per day from one process (the snapshot counts them) is a strong tell.
4. Test power-framework driver versions one at a time (older packages usually remain in the driver store - see `references/safe-changes.md` for forcing a specific one), reboot, re-run cpu-ghz.ps1. Windows refuses to disable some of these devices ("critical system device") - respect that and switch versions instead. Stopping the user-mode service does not lift limits the kernel driver already applied.
5. Check `references/known-issues.md` for a match, but re-verify on this machine; versions and fixes move.

### 2c. Wi-Fi drops, Wi-Fi option missing, camera or other devices not starting

When the Wi-Fi tile disappears, Settings' network page won't open, the camera won't start and everything feels sluggish at the same time, the usual cause is one driver holding the PnP lock (often the Wi-Fi miniport stuck during a reset or sleep/resume). Treat it as branch 2a even before any blue screen. In the WLAN events, look for "limited connectivity, attempting automatic recovery" and "disconnected by the driver"; `netsh wlan show interfaces` signal/RSSI tells you whether the router is to blame (good signal + drops = local driver/adapter).

### 3. Are the drivers current - and right for this model?

Compare against the manufacturer's list for this exact model, not generic "latest":
- HP: `scripts\hp-catalog.ps1 -Details` reads HP's reference catalog for the board, keeps only packages whose hardware IDs exist on this machine, and shows installed vs packaged driver versions. SoftPaq labels often differ from the driver versions inside them, so compare the inner versions.
- Other brands: the vendor's support page or update tool for the exact model, plus Windows Update optional drivers (listed by the snapshot).

Newer is not automatically better: in the source case the OEM's newest power driver was the one that crippled the CPU. When a driver is suspect, measure before and after.

### 4. Fix safely

Read `references/safe-changes.md` before the first change - it has the exact snippets. In short:
1. Restore point, registry exports and an undo script go in the durable folder first.
2. Batch changes into one elevated script so the user clicks UAC once, and log it with Start-Transcript. Tell the user before each UAC prompt what it does.
3. Driver packages: verify the Authenticode signature, unpack with 7-Zip instead of running the vendor's installer, confirm the INF lists this device's hardware ID, then `pnputil /add-driver <inf> /install`. Disconnect Wi-Fi first when swapping the Wi-Fi driver.
4. Startup clean-up: services to Manual, Run entries disabled through StartupApproved (exactly what Task Manager does, fully reversible). Don't uninstall apps without asking. Mask secrets (tunnel tokens, keys) if you print service command lines, and leave user-configured tools (tunnels, local agents) alone unless the user says otherwise.
5. Ask before anything destructive or that blocks future updates: deleting driver packages, device-install block policies, firmware flashes. For firmware, the laptop must be on the charger and the user clicks through the vendor tool themselves.
6. Re-measure after every change, the same way as the baseline.

### 5. Report

Use this shape, in plain language (the user is often not technical):
- **What was wrong** - the root cause in one sentence, then the evidence (dump bucket, event counts, measured numbers) and how it explains each symptom the user reported.
- **What changed** - before/after table: component, old, new, measured effect.
- **What I didn't change, and why** - including other tools' claims the evidence didn't support.
- **What to watch for** - concrete: "if it gets slow again, run cpu-ghz.ps1; ~0.5 GHz means the bad driver came back".
- **How to undo** - undo script path and restore point name.

## Gotchas learned the hard way

- `Add-Type` fails with "Source file ... could not be found" when `%TEMP%` points at `C:\Windows\Temp`; the scripts point TEMP at the user's temp first.
- In cdb, `.symfix` inside `-c` swallows the rest of the command line; pass symbols with `-y` instead (analyze-dump.ps1 does).
- Event-log queries crawl when the CPU is throttled; keep them filtered and run long ones in the background.
- A log flooded by spam only reaches back days. Say "the log only goes back to X" rather than "it started on X".
- Permission systems may block running a downloaded installer; unpacking it with 7-Zip keeps you moving and is safer anyway. Some vendor bundles (InstallShield `ISSetupStream`) can't be unpacked - then use the vendor's installer, after a restore point.
- Vendor chipset installers replace many drivers at once and may deliberately skip components that don't apply to the platform; read their log (e.g. `C:\AMD\Chipset_Software\Logs`) before calling it a failure. Exit codes can be cosmetic.
- WUDFRd "failed to load" (0xC0000365) for sensor/Hello devices at boot is usually a startup race; check the device's current status before chasing it.
