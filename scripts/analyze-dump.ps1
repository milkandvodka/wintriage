<#
.SYNOPSIS
  Runs WinDbg's !analyze -v on kernel dumps and prints only what matters: bugcheck, bucket, faulting image, stack,
  hardware ID - and for 0x9F subcode 4 (PnP lock timeout) the stack of the thread HOLDING the lock, where the real
  culprit is. Also lists the bucket of every archived WER crash report (Report.wer) found under -Path.
  Read-only. Needs WinDbg:  winget install --id Microsoft.WinDbg -e   (symbols download from Microsoft's public server)
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File analyze-dump.ps1 -Path C:\Users\me\laptop-doctor\2026-12-01\crash
#>
param([Parameter(Mandatory)][string]$Path, [string]$SymCache = "$env:LOCALAPPDATA\laptop-doctor\symbols", [switch]$Raw)

$pkg = Get-AppxPackage Microsoft.WinDbg
if (-not $pkg) { throw 'WinDbg is not installed. Run: winget install --id Microsoft.WinDbg -e' }
$cdb = Join-Path $pkg.InstallLocation 'amd64\cdb.exe'
New-Item -ItemType Directory -Force $SymCache | Out-Null
# Pass symbols with -y: .symfix inside -c would swallow the rest of the command line.
$sym = "srv*$SymCache*https://msdl.microsoft.com/download/symbols"

function Invoke-Cdb($dump, $cmds) { (& $cdb -y $sym -z $dump -c "$cmds; q" 2>&1) | ForEach-Object { "$_" } }
function Field($lines, $name) { ($lines | Where-Object { $_ -match "^$name\s*:\s*(.+)$" } | Select-Object -First 1) -replace "^$name\s*:\s*", '' }
function Stack($lines, $start) {
  $i = 0; while ($i -lt $lines.Count -and $lines[$i] -notmatch $start) { $i++ }
  for ($j = $i + 1; $j -lt [math]::Min($lines.Count, $i + 60); $j++) {
    $l = $lines[$j]; if ($l -match '^\s*$') { break }
    if ($l -match '\(Inline Function\).*?\s([\w\.]+![^\s(]+)') { "    $($Matches[1]) (inline)" }
    elseif ($l -match '\s([\w\.]+![^\s]+)\s*$') { "    $($Matches[1])" }
  }
}

$item = Get-Item $Path
$dumps = if ($item.PSIsContainer) { Get-ChildItem $Path -Recurse -Filter *.dmp } else { $item }
foreach ($d in $dumps) {
  "`n=================== $($d.Name)  ($('{0:yyyy-MM-dd HH:mm}' -f $d.LastWriteTime)) ==================="
  $out = Invoke-Cdb $d.FullName '!analyze -v'
  if ($Raw) { $out; continue }
  $code = Field $out 'BUGCHECK_CODE'; $p = 1..4 | ForEach-Object { Field $out "BUGCHECK_P$_" }
  $desc = ($out | Where-Object { $_ -match '^[A-Z0-9_]+ \([0-9a-f]+\)$' } | Select-Object -First 1)
  "Bugcheck : $desc  code $code  args $($p -join ', ')"
  $out | Where-Object { $_ -match '^Arg\d: ' } | ForEach-Object { "  $_" }
  foreach ($f in 'FAILURE_BUCKET_ID', 'IMAGE_NAME', 'MODULE_NAME', 'PROCESS_NAME', 'SYMBOL_NAME') { "{0,-18}: {1}" -f $f, (Field $out $f) }
  $hw = $out | Where-Object { $_ -match 'Hardware\.HardwareID' } | Select-Object -First 1
  if ($hw) { $i = [array]::IndexOf($out, $hw); "HardwareID        : $(($out[$i + 1] -replace '.*Value:\s*','').Trim())" }
  if ($out -match 'WRONG_SYMBOLS|Symbol Loading Error') { 'WARNING: symbol problems - check internet access / symbol path; results may be wrong.' }
  $main = @(Stack $out '^STACK_TEXT:')
  'Stack (faulting/current thread):'; $main

  if ($code -match '9f$' -and $p[0] -match '^0*4$') {
    "0x9F/4 = power transition timed out waiting for the PnP lock. Lock holder thread $($p[2]):"
    $t = Invoke-Cdb $d.FullName "!thread $($p[2]) 1f; .echo ===PNP===; !blackboxpnp"
    $holder = @(Stack $t '^\s*Child-SP\s+RetAddr')
    if ($holder.Count -and $main.Count -and (($holder | Select-Object -First 10) -join '|') -eq (($main | Select-Object -First 10) -join '|')) {
      '    (same stack as above - !analyze already switched to the lock holder)'
    } else { $holder }
    $t | Where-Object { $_ -match '^\s*(PnpProblemCode|DeviceId|PnpEventInProgress)\s*:' } | ForEach-Object { "  $($_.Trim())" }
  }
}

$wers = if ($item.PSIsContainer) { Get-ChildItem $Path -Recurse -Filter Report.wer } else { @() }
if ($wers) {
  "`n=================== Archived crash reports (Report.wer) ==================="
  $wers | ForEach-Object {
    $w = Get-Content $_.FullName -Encoding Unicode
    $t = ($w | Where-Object { $_ -match '^EventTime=' }) -replace 'EventTime=', ''
    $when = if ($t) { [datetime]::FromFileTime([int64]$t).ToString('yyyy-MM-dd HH:mm') } else { '?' }
    $bucket = ($w | Where-Object { $_ -match '^Response\.BucketId=' }) -replace 'Response\.BucketId=', ''
    [pscustomobject]@{ When = $when; Bucket = $bucket }
  } | Sort-Object When | ForEach-Object { "{0}  {1}" -f $_.When, $_.Bucket }
}
