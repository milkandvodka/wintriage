<#
.SYNOPSIS
  Read-only health snapshot of a Windows laptop/PC. Changes nothing, needs no admin.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File collect-evidence.ps1 -Days 45 -OutFile C:\Users\me\laptop-doctor\2026-12-01\evidence.txt
#>
param([int]$Days = 30, [string]$OutFile)
$ErrorActionPreference = 'SilentlyContinue'
$since = (Get-Date).AddDays(-$Days)
function Write-Section($t) { "`n===== $t =====" }
function Short($s, $n = 170) { $s = ($s -replace '\s+', ' ').Trim(); if ($s.Length -gt $n) { $s.Substring(0, $n) + '...' } else { $s } }

$report = & {
  Write-Section 'System'
  $cs = Get-CimInstance Win32_ComputerSystem; $os = Get-CimInstance Win32_OperatingSystem; $bios = Get-CimInstance Win32_BIOS
  $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
  $ver = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
  "{0} {1} | board/platform {2} | SKU {3}" -f $cs.Manufacturer, $cs.Model, (Get-CimInstance Win32_BaseBoard).Product, $cs.SystemSKUNumber
  "BIOS {0} ({1:yyyy-MM-dd})" -f $bios.SMBIOSBIOSVersion, $bios.ReleaseDate
  "CPU {0} | nominal {1} MHz | {2} logical" -f $cpu.Name.Trim(), $cpu.MaxClockSpeed, $cs.NumberOfLogicalProcessors
  "OS {0} build {1}.{2} ({3}) | last boot {4} | uptime {5:N0} min" -f $os.Caption, $os.BuildNumber, $ver.UBR, $ver.DisplayVersion, $os.LastBootUpTime, ((Get-Date) - $os.LastBootUpTime).TotalMinutes
  "RAM free {0:N1} of {1:N1} GB" -f ($os.FreePhysicalMemory / 1MB), ($os.TotalVisibleMemorySize / 1MB)
  Get-PSDrive -PSProvider FileSystem | Where-Object Used | ForEach-Object { "Drive {0}: free {1:N1} GB of {2:N1} GB" -f $_.Name, ($_.Free / 1GB), (($_.Used + $_.Free) / 1GB) }
  Get-PhysicalDisk | ForEach-Object { "Disk {0} fw {1} health {2}" -f $_.FriendlyName, $_.FirmwareVersion, $_.HealthStatus }
  $b = Get-CimInstance Win32_Battery
  if ($b) { "Battery {0}% | on charger: {1}" -f $b.EstimatedChargeRemaining, ($b.BatteryStatus -eq 2) }
  "Recent updates: " + ((Get-HotFix | Sort-Object InstalledOn -Descending | Select-Object -First 5 | ForEach-Object { "$($_.HotFixID) ($('{0:yyyy-MM-dd}' -f $_.InstalledOn))" }) -join ', ')

  Write-Section "Crashes and unexpected shutdowns (last $Days days)"
  $crash = Get-WinEvent -FilterHashtable @{LogName = 'System'; Id = 1001, 41, 6008; StartTime = $since } |
    Where-Object { $_.Id -ne 1001 -or $_.ProviderName -match 'WER' }
  if (-not $crash) { 'none' } else { $crash | ForEach-Object { "{0:yyyy-MM-dd HH:mm} id {1,-5} {2}" -f $_.TimeCreated, $_.Id, (Short $_.Message) } }

  Write-Section 'Archived kernel crash reports (folder name = bugcheck code; bucket text needs admin -> copy-crash-evidence.ps1)'
  $wer = Get-ChildItem C:\ProgramData\Microsoft\Windows\WER\ReportArchive -Directory | Where-Object Name -match '^Kernel_' | Sort-Object LastWriteTime
  if (-not $wer) { 'none' } else { $wer | ForEach-Object { "{0:yyyy-MM-dd HH:mm}  {1}" -f $_.LastWriteTime, ((($_.Name -split '_')[0..1]) -join '_') } }
  $md = Get-ChildItem C:\Windows\Minidump -ErrorAction SilentlyContinue
  "Minidump folder: " + $(if ($?) { "$(@($md).Count) file(s)" } else { 'not readable without admin' })

  Write-Section "Noisiest error/warning sources, System log (last $([math]::Min($Days,7)) days)"
  $sys = Get-WinEvent -FilterHashtable @{LogName = 'System'; Level = 1, 2, 3; StartTime = (Get-Date).AddDays(-[math]::Min($Days, 7)) }
  $sys | Group-Object ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 15 | ForEach-Object {
    "{0,6}x  {1}  | {2}" -f $_.Count, $_.Name, (Short $_.Group[0].Message 110) }
  $oldest = Get-WinEvent -LogName System -MaxEvents 1 -Oldest
  "System log reaches back to: {0:yyyy-MM-dd HH:mm} (if that's recent, something is flooding the log)" -f $oldest.TimeCreated

  Write-Section 'Power-policy reset spam (UserModePowerService event 12) per process, per day'
  $pp = Get-WinEvent -FilterHashtable @{LogName = 'System'; ProviderName = 'Microsoft-Windows-UserModePowerService'; Id = 12; StartTime = $since }
  if (-not $pp) { 'none' } else {
    $pp | Group-Object { if ($_.Message -match 'Process (\S+)') { Split-Path $Matches[1] -Leaf } else { '?' } } | ForEach-Object {
      $proc = $_.Name; $_.Group | Group-Object { $_.TimeCreated.ToString('yyyy-MM-dd') } | Sort-Object Name | ForEach-Object { "{0}  {1}  {2,6}" -f $_.Name, $proc, $_.Count } } }

  Write-Section 'CPU right now (5 s sample, idle-ish)'
  $c = Get-Counter '\Processor Information(_Total)\% Processor Utility', '\Processor Information(_Total)\% Processor Performance', '\Processor Information(_Total)\% Performance Limit', '\Processor Information(_Total)\Performance Limit Flags' -SampleInterval 1 -MaxSamples 5
  $c.CounterSamples | Group-Object Path | ForEach-Object { "{0,-28} avg {1,7:N1}" -f (($_.Name -split '\\')[-1]), ($_.Group | Measure-Object CookedValue -Average).Average }
  "Win32_Processor CurrentClockSpeed {0} MHz (unreliable alone - confirm with cpu-ghz.ps1)" -f $cpu.CurrentClockSpeed
  $e55 = Get-WinEvent -FilterHashtable @{LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Processor-Power'; Id = 55 } -MaxEvents 1
  if ($e55) { "Boot-time CPU capabilities: " + (Short (($e55.Message -replace '\s+', ' ') -replace '.*?(Nominal)', '$1') 160) }
  $e37 = @(Get-WinEvent -FilterHashtable @{LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Processor-Power'; Id = 37; StartTime = $since }).Count
  "Firmware speed-limit events (id 37): $e37"

  Write-Section 'Thermal zones'
  $tz = (Get-Counter '\Thermal Zone Information(*)\Temperature', '\Thermal Zone Information(*)\% Passive Limit', '\Thermal Zone Information(*)\Throttle Reasons').CounterSamples
  $tz | Group-Object InstanceName | ForEach-Object {
    $t = ($_.Group | Where-Object Path -match 'temperature$').CookedValue; $pl = ($_.Group | Where-Object Path -match 'passive').CookedValue; $tr = ($_.Group | Where-Object Path -match 'throttle').CookedValue
    "{0,-12} {1,5:N1} C  passive limit {2}%  throttle reasons {3}" -f $_.Name, ($t - 273.15), $pl, $tr }

  Write-Section 'Power plan'
  powercfg /getactivescheme
  $ov = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
  "Power-mode overlay AC {0} DC {1}  (00000000.. = Balanced, ded574b5.. = Best performance, 961cc777.. = Best power efficiency)" -f $ov.ActiveOverlayAcPowerScheme, $ov.ActiveOverlayDcPowerScheme
  "Fast Startup (HiberbootEnabled): " + (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power').HiberbootEnabled

  Write-Section 'Top processes (CPU % over 4 s, and memory)'
  $n = $cs.NumberOfLogicalProcessors
  (Get-Counter '\Process(*)\% Processor Time' -SampleInterval 2 -MaxSamples 2).CounterSamples | Where-Object { $_.InstanceName -notin '_total', 'idle' } |
    Group-Object InstanceName | ForEach-Object { [pscustomobject]@{ Proc = $_.Name; CPU = [math]::Round((($_.Group | Measure-Object CookedValue -Average).Average) / $n, 1) } } |
    Sort-Object CPU -Descending | Select-Object -First 8 | ForEach-Object { "CPU {0,5}%  {1}" -f $_.CPU, $_.Proc }
  Get-Process | Group-Object Name | ForEach-Object { [pscustomobject]@{ Name = $_.Name; MB = [math]::Round(($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB) } } |
    Sort-Object MB -Descending | Select-Object -First 8 | ForEach-Object { "RAM {0,6} MB  {1}" -f $_.MB, $_.Name }

  Write-Section 'Processes pinning a whole CPU thread (lifetime CPU seconds / seconds alive >= 80%)'
  # A process spinning one thread shows as only ~100/N % in "CPU %" on an N-thread machine (6% on 16 threads) - easy to dismiss.
  $spin = Get-Process | ForEach-Object {
    try { $age = ((Get-Date) - $_.StartTime).TotalSeconds } catch { return }
    if ($age -gt 300 -and $_.CPU -and ($_.CPU / $age) -ge 0.8) { "{0,-30} {1,4:N0}% of one thread for {2:N0} min (pid {3}, {4:N0} MB)" -f $_.Name, (100 * $_.CPU / $age), ($age / 60), $_.Id, ($_.WorkingSet64 / 1MB) }
  }
  if ($spin) { $spin } else { 'none' }

  Write-Section 'Devices with problems'
  $bad = Get-PnpDevice -PresentOnly | Where-Object { $_.Status -notin 'OK', 'Unknown' }
  if (-not $bad) { 'none' } else { $bad | ForEach-Object { "{0} [{1}] {2} {3}" -f $_.FriendlyName, $_.Class, $_.Status, $_.Problem } }

  Write-Section 'Third-party drivers (newest first)'
  Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.InfName -like 'oem*' -and $_.DeviceName } |
    Sort-Object DeviceName -Unique | Sort-Object DriverDate -Descending | ForEach-Object {
      "{0:yyyy-MM-dd}  {1,-18} {2,-14} {3}" -f $_.DriverDate, $_.DriverVersion, $_.InfName, $_.DeviceName }

  Write-Section 'Network'
  Get-NetAdapter | Where-Object Status -eq 'Up' | ForEach-Object { "{0} | {1} | driver {2} | {3}" -f $_.Name, $_.InterfaceDescription, $_.DriverVersion, $_.LinkSpeed }
  (netsh wlan show interfaces) -match '^\s+(SSID|Radio type|Band|Channel|Signal|Rssi|Receive rate)\s' | ForEach-Object { $_.Trim() }
  $wifi = Get-NetAdapter | Where-Object { $_.PhysicalMediaType -match '802.11' -or $_.Name -match 'Wi-?Fi' } | Select-Object -First 1
  if ($wifi) { "Bound to $($wifi.Name): " + ((Get-NetAdapterBinding -Name $wifi.Name | Where-Object Enabled | ForEach-Object { $_.ComponentID }) -join ', ') }
  $wl = Get-WinEvent -FilterHashtable @{LogName = 'Microsoft-Windows-WLAN-AutoConfig/Operational'; StartTime = (Get-Date).AddDays(-[math]::Min($Days, 7)) }
  "WLAN events (last 7 days): " + (($wl | Group-Object Id | Sort-Object Count -Descending | ForEach-Object { "$($_.Name)x$($_.Count)" }) -join ' ') + "  (8003 disconnect, 4003 auto-recovery, 11004 security stopped, 8002 failed)"
  $wl | Where-Object { $_.Id -in 4003, 8003, 8002 } | Select-Object -First 8 | ForEach-Object { "{0:MM-dd HH:mm} {1} {2}" -f $_.TimeCreated, $_.Id, (Short $_.Message 140) }

  Write-Section 'Optional driver updates offered by Windows Update'
  try {
    $r = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher().Search("IsInstalled=0 and Type='Driver'")
    if ($r.Updates.Count -eq 0) { 'none' } else { foreach ($u in $r.Updates) { "{0} | {1}" -f $u.Title, $u.DriverHardwareID } }
  } catch { "Windows Update query failed: $($_.Exception.Message)" }

  Write-Section 'Startup items (Run keys; DISABLED = turned off in Task Manager)'
  foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run') {
    $sa = Get-ItemProperty ($k -replace 'CurrentVersion\\Run', 'CurrentVersion\Explorer\StartupApproved\Run')
    $sa32 = Get-ItemProperty ($k -replace 'WOW6432Node\\', '' -replace 'CurrentVersion\\Run', 'CurrentVersion\Explorer\StartupApproved\Run32')
    (Get-ItemProperty $k).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object {
      $flag = $sa.($_.Name); if (-not $flag) { $flag = $sa32.($_.Name) }
      $state = if ($flag -and ($flag[0] -band 1)) { 'DISABLED' } else { 'enabled ' }
      "{0} {1,-40} {2}" -f $state, $_.Name, (Short $_.Value 90) } }
  Get-ChildItem "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp" | ForEach-Object { "folder   $($_.Name)" }
  Write-Section 'Auto-start third-party services'
  Get-CimInstance Win32_Service | Where-Object { $_.StartMode -eq 'Auto' -and $_.PathName -notmatch '\\Windows\\(System32|SysWOW64)\\(svchost|lsass|services)' -and $_.PathName -notmatch 'Microsoft|Windows Defender' } |
    ForEach-Object { "{0,-8} {1,-30} {2}" -f $_.State, $_.Name, $_.DisplayName }
}

$report = $report | Out-String -Width 220
if ($OutFile) { New-Item -ItemType Directory -Force (Split-Path $OutFile) | Out-Null; $report | Out-File $OutFile -Encoding utf8; "Saved to $OutFile" }
$report

