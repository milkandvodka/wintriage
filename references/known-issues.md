# Known issues (dated - re-verify on the machine in front of you)

Each entry: symptoms, evidence that identifies it, what helped, what did not. Versions move; treat these as leads, not answers.

## AMD PMF 26.10.11.0 pins Hawk Point CPUs at ~0.5 GHz (seen 2026-08 to 2026-12)
- **Machines:** HP W82 platform - EliteBook 845 G11 (board 8C6E), EliteBook 865 G11, ZBook Firefly 14 G11 A (8C6F). Ryzen 7 8840HS / Ryzen 9 PRO 8945HS. Delivered by HP chipset SoftPaq sp174073 via HP Support Assistant.
- **Symptoms:** "suddenly slow", everything laggy; real clock ~0.5 GHz on AC and battery with normal temperatures; Task Manager may still show ~2.47 GHz.
- **Evidence:** `cpu-ghz.ps1` ~0.5 GHz; `% Processor Performance` ~16%; `UserModePowerService` event 12 "amdpmfservice.exe reset policy scheme" thousands of times a day (the snapshot counts them); `Get-PnpDeviceProperty -InstanceId 'ACPI\AMDI0102\0' -KeyName DEVPKEY_Device_DriverVersion` = 26.10.11.0.
- **Helped:** switching AMD PMF to the older package 24.5.9.8 (usually still in the driver store; see safe-changes.md "force a specific driver"). Measured on an 845 G11: 3.4 GHz after reboot, settling at ~2.3-2.4 GHz once PMF policy applies; event-12 rate dropped ~10x (now from amdpmfserviceuser.exe). Still no turbo boost.
- **Did not help:** AMD's own newer PMF 26.10.15.0 (chipset 8.09.28.1124) - capped ~2.45 GHz; Windows power-mode slider (Best performance was *slower*); stopping amdpmfservice; BIOS updates/rollbacks, EC reset, other chargers (per the HP forum report). Windows refuses to disable the PMF device ("critical system device").
- **Prevent recurrence:** decline the HP "AMD Chipset" SoftPaq sp174073 if offered again.
- **Source:** HP Community thread 9701240 (ZBook Firefly 14 G11 A) plus measurements on an EliteBook 845 G11.

## MediaTek MT7922 (AMD RZ616) Wi-Fi driver 3.6.0.1425 - packet leak, PnP hang, 0x9F (2026-08 to 2026-12)
- **Symptoms:** Wi-Fi drops even with strong signal; the Wi-Fi tile disappears from Quick Settings and Settings' Wi-Fi page won't open; camera won't start; restarts hang; blue screens.
- **Evidence:** buckets `0x9F_4_PCI_mtkwl6ex`, `0x9F_4_PCI_vwifimp` and `LKD_0x15E_Mini_Nbl_Leak_IMAGE_mtkwl6ex.sys`; lock-holder stack in `tcpip!FlpWaitForMiniportToReturnTransmittedPackets` during PnP removal of `PCI\VEN_14C3&DEV_0616`; WLAN "limited connectivity, attempting automatic recovery" just before; SCM 7011 timeouts on WlanSvc.
- **Helped:** MediaTek WLAN 3.7.0.1476 (HP SoftPaq sp175168, labelled "3.5.0.125") plus the matching Bluetooth 1.1147.0.616 (sp174480); Fast Startup off so "Shut down" really resets the card.
- **Red herring:** an AI report blamed the AMD "ZenProM S0i3 Network Filter" (ZenProMnf.sys 1.0.0.19), citing AMD's genuine 1.1.0.12 note ("stale values during filter driver detach ... BSOD in rare corner cases", in `ReleaseNotes.txt` inside the AMD chipset package). Real quote, wrong conclusion: ZenProMnf appeared in no crash, the hang happens before filters detach, and the same notes list Cezanne/Rembrandt support only and (since 1.1.0.7) "only work when AiM-T and S0i3 is enabled". AMD's chipset installer deliberately skips the S0i3 filter on this platform, so it stays at 1.0.0.19 - not a failure.

## Other observations
- `IntcAzAudAddService` event 258 "HAP AcpGetSapoParameterValue fail" by the thousand on AMD laptops: Realtek audio service talking to the AMD audio co-processor. Noisy, not a crash cause; the AMD ACP driver from Windows Update optional drivers is the thing to try.
- `WUDFRd failed to load ... ACPI\AMDI0080` / Windows Hello face device, status 0xC0000365, at every boot: startup race; devices report OK afterwards.
- AMD chipset installer exit code 2 with "RemResidualFol ... Permission denied" in its log: a cleanup script error, drivers still installed (check each MSI's "returning 0").
- HP SSD firmware SoftPaqs (e.g. sp149650) only unpack to `C:\SWSetup\SPxxxxx`; the flasher inside must be run interactively. The new firmware shows after a full power cycle.
