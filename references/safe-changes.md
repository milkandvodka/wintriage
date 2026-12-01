# Making changes safely - snippets

Use a durable folder for everything you write: `%USERPROFILE%\laptop-doctor\<yyyy-mm-dd>\` (logs, backups, undo script, copies of dumps). Scratch/temp folders can be wiped on reboot.

## One elevated script, one UAC prompt
Write the changes into a .ps1, tell the user a UAC prompt is coming and what it does, then:
```powershell
$p = Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$script`" -Log `"$log`""
```
Inside the script: `Start-Transcript -Path $Log` at the top, `Stop-Transcript` at the end. Put risky steps last, so a hang or reboot there doesn't lose the earlier ones. Run long scripts in the background and read the log for progress.

## Safety net before the first change
```powershell
Enable-ComputerRestore -Drive 'C:\'          # turns System Protection on if it was off - mention this to the user
$k = 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\SystemRestore'
New-ItemProperty $k -Name SystemRestorePointCreationFrequency -Value 0 -PropertyType DWord -Force | Out-Null   # allow more than one per 24 h
Checkpoint-Computer -Description 'Before laptop-doctor changes' -RestorePointType MODIFY_SETTINGS
Remove-ItemProperty $k -Name SystemRestorePointCreationFrequency
reg export "HKLM\SYSTEM\CurrentControlSet\Services\<ServiceName>" "$dir\backup\svc-<ServiceName>.reg" /y
```
Skip vendor-installer steps if the restore point failed.

## Driver packages
1. Prefer the PC maker's package for the exact model (hp-catalog.ps1 for HP) over generic chip-vendor packages.
2. Verify: `Get-AuthenticodeSignature <file>` -> Status Valid, signer is the vendor.
3. Unpack without running it: `& 'C:\Program Files\7-Zip\7z.exe' x <pkg.exe> -o<dir> -y` (HP SoftPaqs unpack this way; InstallShield `ISSetupStream` bundles don't).
4. Confirm the INF lists this device: `Select-String <inf> -Pattern 'DEV_0616&SUBSYS_223C14C3'` (use the device's own hardware ID from `Get-PnpDevice`).
5. Install: `pnputil /add-driver <inf> /install`. For the Wi-Fi adapter run `netsh wlan disconnect` first and download everything else beforehand.
6. Old packages stay in the driver store, so Device Manager > Roll Back Driver, or the snippet below, can return to them.

## Force a specific (older) driver that's already in the driver store
GUI: Device Manager > device > Update driver > Browse my computer > Let me pick > choose version > reboot.
Script (elevated):
```powershell
$inf = Get-ChildItem 'C:\Windows\System32\DriverStore\FileRepository\amdpmf.inf_amd64_*\amdpmf.inf' |
  Where-Object { Select-String $_.FullName -Pattern '^\s*DriverVer.*24\.5\.9\.8' -Quiet } | Select-Object -First 1
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class NewDev { [DllImport("newdev.dll", SetLastError=true, CharSet=CharSet.Unicode)]
  public static extern bool UpdateDriverForPlugAndPlayDevices(IntPtr h, string hwid, string inf, uint flags, out bool reboot); }
"@
$reboot = $false
[NewDev]::UpdateDriverForPlugAndPlayDevices([IntPtr]::Zero, 'ACPI\AMDI0102', $inf.FullName, 1, [ref]$reboot)   # 1 = INSTALLFLAG_FORCE
```
Then reboot if `$reboot` is true, and re-measure.

## Windows Update optional drivers (only the ones you reviewed)
```powershell
$s = New-Object -ComObject Microsoft.Update.Session
$r = $s.CreateUpdateSearcher().Search("IsInstalled=0 and Type='Driver'")
$c = New-Object -ComObject Microsoft.Update.UpdateColl
foreach ($u in $r.Updates) { if ($want -contains $u.DriverHardwareID.ToLower()) { $u.AcceptEula(); [void]$c.Add($u) } }
$d = $s.CreateUpdateDownloader(); $d.Updates = $c; [void]$d.Download()
$i = $s.CreateUpdateInstaller(); $i.Updates = $c; $res = $i.Install()   # ResultCode 2 = succeeded
```

## Settings
- Fast Startup off (so "Shut down" really resets hardware): `Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' HiberbootEnabled 0 -Type DWord`
- Service off at boot (reversible): `Set-Service <name> -StartupType Manual; Stop-Service <name> -Force`
- Run-key entry off, exactly like Task Manager: write `[byte[]](3,0,0,0,0,0,0,0,0,0,0,0)` to the entry's name under `...\Explorer\StartupApproved\Run` (HKCU or HKLM to match the Run key; `Run32` for WOW6432Node entries).
- Unused virtual adapters: `Disable-NetAdapter -Name '<name>' -Confirm:$false`; unbind a protocol from Wi-Fi: `Disable-NetAdapterBinding -Name 'Wi-Fi' -ComponentID <id>`.
- Don't use the Windows "Best performance" power slider as a fix without measuring - on some AMD machines it made the CPU slower.

## Undo script
Write it as you go, next to the log: the inverse of every settings change (StartupType Automatic, Enable-NetAdapter, Enable-NetAdapterBinding, HiberbootEnabled 1, remove StartupApproved values). For drivers point to the restore point name and Device Manager > Roll Back Driver.

## Ask first, every time
- Deleting driver packages (`pnputil /delete-driver`), device-install restriction policies, anything with `/force`.
- Firmware or BIOS flashes - on the charger, and the user clicks through the vendor tool themselves.
- Uninstalling apps, or stopping tools the user configured (tunnels like cloudflared, local agents, VPNs) - they may rely on them.
- Running a vendor "install everything" package silently.
- Never force-disable devices Windows marks critical, never print secrets from service command lines (tunnel tokens, keys - mask them), and never type passwords for the user.
