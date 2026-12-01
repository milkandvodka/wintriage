# Reading bugchecks and crash buckets

## Bucket names (WER `Response.BucketId`, `FAILURE_BUCKET_ID`)
`0x9F_4_PCI_mtkwl6ex_IMAGE_pci.sys` reads as: bugcheck 0x9F, subcode 4, bus PCI, implicated driver `mtkwl6ex`, image where it surfaced `pci.sys`.
- `LKD_` prefix = **live kernel dump**: Windows captured a snapshot of a stuck component *without crashing*. Still evidence - often the early warning of the later real crash (e.g. `LKD_0x15E_Mini_Nbl_Leak_IMAGE_mtkwl6ex.sys` weeks before `0x9F_4_..._mtkwl6ex`).
- When `IMAGE_NAME` is a Windows component (pci.sys, ndis.sys, ntoskrnl.exe, Wdf01000.sys), the culprit is usually the third-party driver named elsewhere in the bucket or in the stack. Windows components are rarely the root cause.
- `WRONG_SYMBOLS` in the bucket means the analysis is garbage - fix symbols (internet access, `-y` path) and rerun.
- The same driver name across weeks of buckets beats any single dump.

## Event 41 without a bugcheck
Kernel-Power 41 with no 1001 BugCheck event = hard hang, power loss, or the user holding the power button. Look at what happened in the minutes before (service timeouts 7011, a stuck WlanSvc, sleep entry with no resume).

## Common codes
| Code | Name | What it usually means / where to look |
|---|---|---|
| 0x9F | DRIVER_POWER_STATE_FAILURE | Arg1=**0x3**: a device object held a power IRP too long - Arg4 is the IRP; the device stack's driver is the suspect. Arg1=**0x4**: the transition timed out waiting for the **PnP lock**; Arg3 is the thread holding it - read *that thread's* stack (analyze-dump.ps1 does). Not "device failed to power up". Arg2 = timeout in seconds (0x12c = 300). |
| 0x15E | BUGCODE_NDIS_DRIVER_LIVE_DUMP | Live dump of a misbehaving network driver (e.g. `Mini_Nbl_Leak` = miniport not returning packets). No crash, but a strong pointer. |
| 0x193 | VIDEO_DXGKRNL_LIVEDUMP | GPU live dump (watchdog/TDR). Expected during a graphics driver install; repeated ones otherwise point at the GPU driver. |
| 0x117 / 0x141 | VIDEO_TDR_TIMEOUT / VIDEO_ENGINE_TIMEOUT_DETECTED | GPU hung and was reset (live dumps). |
| 0x116 | VIDEO_TDR_FAILURE | GPU driver failed to recover - GPU driver, then hardware/thermals. |
| 0xA1000001 etc. | vendor-defined live report | e.g. AMD Crash Defender (`amdfendr`) snapshots. Not a crash. |
| 0xD1 | DRIVER_IRQL_NOT_LESS_OR_EQUAL | A driver touched invalid/pageable memory at high IRQL. IMAGE_NAME is usually right; network and VPN drivers are frequent. |
| 0x0A | IRQL_NOT_LESS_OR_EQUAL | Similar; driver or bad memory. |
| 0x133 | DPC_WATCHDOG_VIOLATION | A DPC/ISR ran too long (storage, network, GPU, audio drivers). |
| 0x124 | WHEA_UNCORRECTABLE_ERROR | Hardware-reported error (CPU/RAM/PCIe). `!errrec <Arg2>`. Think hardware, overclock/undervolt, BIOS - not drivers. |
| 0x3B / 0x1E / 0x7E | exception in kernel code | IMAGE_NAME and stack. |
| 0x50 | PAGE_FAULT_IN_NONPAGED_AREA | Bad memory reference - driver or RAM. |
| 0x19 / 0xC2 / 0x13A | pool corruption | The culprit is usually NOT on the stack. Driver Verifier on suspect third-party drivers - but it can cause boot loops; have Safe Mode / restore point ready and ask first. |
| 0x1A | MEMORY_MANAGEMENT | RAM (run Windows Memory Diagnostic) or a driver. |
| 0x7A / 0xF4 | KERNEL_DATA_INPAGE_ERROR / CRITICAL_OBJECT_TERMINATION | Storage read failures - disk health, SSD firmware. |
| 0xEF | CRITICAL_PROCESS_DIED | A critical process ended - storage or system file corruption (`sfc /scannow`, `DISM /RestoreHealth`). |

## Useful extra cdb commands (append to analyze-dump.ps1 -Raw runs if needed)
- `lmvm <module>` - version, timestamp and path of a driver (is it the vendor's? how old?)
- `!irp <addr>`, `!devstack <devobj>` - for 0x9F subcode 3
- `!blackboxpnp` - the PnP event in progress and the device ID it was working on
- `!thread <addr> 1f` - stack of a specific thread (e.g. the PnP lock holder)
