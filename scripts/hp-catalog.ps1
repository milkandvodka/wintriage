<#
.SYNOPSIS
  Compares this HP PC against HP's own reference catalog for its exact platform (the list HP Image Assistant uses).
  Read-only: downloads the public catalog (and with -Details each SoftPaq's small .cva metadata file), installs nothing.
  -Details keeps only SoftPaqs whose hardware IDs exist on this machine and shows installed vs packaged driver versions.
  SoftPaq "Version" labels often differ from the driver versions inside them - compare the inner versions.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File hp-catalog.ps1 -Details
#>
param(
  [string]$Platform = (Get-CimInstance Win32_BaseBoard).Product,
  [string]$Work = (Join-Path $env:LOCALAPPDATA 'laptop-doctor\hp-catalog'),
  [switch]$Details
)
$ErrorActionPreference = 'Stop'
if ((Get-CimInstance Win32_ComputerSystem).Manufacturer -notmatch 'HP|Hewlett') { Write-Warning 'This does not look like an HP machine; HP catalogs will not apply.' }
New-Item -ItemType Directory -Force $Work | Out-Null
$plat = $Platform.ToLower()
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$osMajor = if ([int]$cv.CurrentBuildNumber -ge 22000) { '11.0' } else { '10.0' }
$versions = @($cv.DisplayVersion.ToLower()) + @('26h2', '26h1', '25h2', '24h2', '23h2', '22h2', '21h2') | Select-Object -Unique

$xml = $null
foreach ($v in $versions) {
  $cab = Join-Path $Work "$plat`_$v.cab"
  curl.exe -s -f -L -o $cab "https://hpia.hpcloud.hp.com/ref/$plat/$plat`_64_$osMajor.$v.cab"
  if ($LASTEXITCODE -ne 0) { continue }
  $x = Join-Path $Work "x_$v"; New-Item -ItemType Directory -Force $x | Out-Null
  expand.exe $cab -F:* $x | Out-Null
  $f = Get-ChildItem $x -File | Select-Object -First 1
  [xml]$xml = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
  "HP reference catalog: platform $Platform, Windows $osMajor $v (created $($xml.ImagePal.DateCreated))"
  break
}
if (-not $xml) { throw "No HP reference catalog found for platform '$Platform'. Check the platform ID (Win32_BaseBoard.Product)." }

$sp = $xml.ImagePal.Solutions.UpdateInfo | Where-Object { $_.Category -match 'BIOS|Driver|Firmware' }
"BIOS installed: $((Get-CimInstance Win32_BIOS).SMBIOSBIOSVersion)"
if (-not $Details) {
  $sp | Sort-Object Category, Name | Format-Table Id, Category, Name, Version -AutoSize | Out-String -Width 200
  'Run with -Details to match these against the hardware in this PC and compare driver versions.'
  return
}

# Hardware IDs present on this machine -> device instance, and instance -> installed driver
$hw = @{}
Get-PnpDevice -PresentOnly | ForEach-Object { $dev = $_; foreach ($h in @($dev.HardwareID)) { if ($h) { $hw[$h.ToUpper()] = $dev } } }
$drv = @{}
Get-CimInstance Win32_PnPSignedDriver | Where-Object DeviceID | ForEach-Object { $drv[$_.DeviceID.ToUpper()] = $_ }

foreach ($s in $sp | Sort-Object Category, Name) {
  $cvaPath = Join-Path $Work "$($s.Id).cva"
  curl.exe -s -f -L -o $cvaPath ('https://' + ($s.Url -replace '^https?://', '' -replace '\.exe$', '.cva'))
  if ($LASTEXITCODE -ne 0) { "?  $($s.Id) $($s.Name) $($s.Version) - metadata not downloadable"; continue }
  $cva = Get-Content $cvaPath
  $ids = $cva | ForEach-Object { if ($_ -match '^\s*((PCI|USB|ACPI|HDAUDIO|HID|SWD|SWC|BTHENUM|INTELAUDIO|DISPLAY|ROOT|UEFI)\\[^=]+)=') { $Matches[1].Trim().ToUpper() } }
  $hits = $ids | Where-Object { $hw.ContainsKey($_) } | ForEach-Object { $hw[$_] } | Sort-Object InstanceId -Unique
  if ($s.Category -match 'BIOS') { "`n[BIOS] $($s.Id) $($s.Name) $($s.Version)"; continue }
  if (-not $hits) { continue }
  "`n[{0}] {1} {2} (label {3})" -f $s.Category, $s.Id, $s.Name, $s.Version
  $inner = $cva | Where-Object { $_ -match '(?i)\b(driver|version)\b.*\d+\.\d+\.\d+' -and $_ -notmatch '^\s*(Version|VendorVersion|CVASyntaxVersion)\s*=' } | Select-Object -First 8
  if ($inner) { '  packaged: ' + (($inner | ForEach-Object { $_.Trim(' -') }) -join ' | ') }
  if ($s.Category -match 'Firmware') { Get-PhysicalDisk | ForEach-Object { "  installed: {0} firmware {1}" -f $_.FriendlyName, $_.FirmwareVersion }; continue }
  $rows = $hits | ForEach-Object { $i = $drv[$_.InstanceId.ToUpper()]; [pscustomobject]@{ Name = $_.FriendlyName; Ver = $i.DriverVersion; Date = $i.DriverDate; Inbox = ($i.DriverProviderName -match 'Microsoft') } }
  # Generic parent devices (USB composite, NVMe controller...) use Microsoft inbox drivers and hide the real one.
  if ($rows | Where-Object { -not $_.Inbox }) { $rows = $rows | Where-Object { -not $_.Inbox } }
  else { '  (only matched generic Windows devices - the vendor driver may sit on a child device; check Device Manager)' }
  $rows | Group-Object Ver | ForEach-Object {
    $first = $_.Group[0]
    if ($_.Count -gt 2) { "  installed: {0} devices like '{1}' -> {2} ({3:yyyy-MM-dd})" -f $_.Count, $first.Name, $first.Ver, $first.Date }
    else { $_.Group | ForEach-Object { "  installed: {0} -> {1} ({2:yyyy-MM-dd})" -f $_.Name, $_.Ver, $_.Date } }
  }
}
