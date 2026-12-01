<#
.SYNOPSIS
  Copies kernel minidumps and Windows' archived crash reports (WER) into a folder you can read without admin.
  Copy only - nothing on the system is changed. Run it normally: it re-launches itself elevated (one UAC prompt).
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File copy-crash-evidence.ps1 -Dest C:\Users\me\laptop-doctor\2026-12-01\crash
#>
param([string]$Dest = "$env:USERPROFILE\laptop-doctor\$(Get-Date -Format yyyy-MM-dd)\crash", [string]$Sid)

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  Write-Output 'Asking for admin (UAC) to copy the crash files...'
  $p = Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Dest `"$Dest`" -Sid $me"
  if ($p.ExitCode -ne 0) { Write-Output "Elevated copy exited with $($p.ExitCode)" }
  Get-ChildItem $Dest -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { "{0,10:N0}  {1:yyyy-MM-dd HH:mm}  {2}" -f $_.Length, $_.LastWriteTime, $_.FullName.Substring($Dest.Length + 1) }
  exit $p.ExitCode
}

New-Item -ItemType Directory -Force $Dest | Out-Null
Copy-Item C:\Windows\Minidump\*.dmp $Dest -Force -ErrorAction SilentlyContinue
if (Test-Path C:\Windows\MEMORY.DMP) { "Full MEMORY.DMP exists ($('{0:N0}' -f (Get-Item C:\Windows\MEMORY.DMP).Length) bytes) - not copied (large)." | Out-File "$Dest\note.txt" }
foreach ($root in 'C:\ProgramData\Microsoft\Windows\WER\ReportArchive', 'C:\ProgramData\Microsoft\Windows\WER\ReportQueue') {
  Get-ChildItem $root -Directory -ErrorAction SilentlyContinue | Where-Object Name -match '^(Kernel|LiveKernel)' | ForEach-Object {
    $d = Join-Path $Dest ('wer_' + $_.Name.Substring(0, [math]::Min(40, $_.Name.Length)))
    New-Item -ItemType Directory -Force $d | Out-Null
    Copy-Item "$($_.FullName)\*" $d -Force -Recurse -ErrorAction SilentlyContinue
  }
}
if ($Sid) { icacls $Dest /grant "*${Sid}:(OI)(CI)F" /T /Q | Out-Null }
