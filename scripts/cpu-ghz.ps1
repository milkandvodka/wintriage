<#
.SYNOPSIS
  Measures the CPU's REAL clock speed. Times a chain of dependent 1-cycle integer instructions in compiled code,
  so instructions/second = GHz. Task Manager's "Speed" can show a plausible number while the chip is actually
  pinned far lower; this can't be fooled that way. Read-only, no admin, ~15 seconds.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File cpu-ghz.ps1
#>
# Add-Type compiles via %TEMP%; some sessions point TEMP at C:\Windows\Temp, where that fails.
$env:TEMP = $env:TMP = Join-Path $env:USERPROFILE 'AppData\Local\Temp'
Add-Type -TypeDefinition @"
using System; using System.Diagnostics; using System.Threading.Tasks;
public static class RealGhz {
  static double Run(long n) {
    long x = 1, y = Environment.TickCount | 1, z = y * 7 + 3;
    var sw = Stopwatch.StartNew();
    for (long i = 0; i < n; i++) {   // 20 dependent add/xor ops per iteration: 1 cycle each on modern x86
      x += y; x ^= z; x += y; x ^= z; x += y; x ^= z; x += y; x ^= z; x += y; x ^= z;
      x += y; x ^= z; x += y; x ^= z; x += y; x ^= z; x += y; x ^= z; x += y; x ^= z;
    }
    sw.Stop(); if (x == 42) Console.Write("");
    return 20.0 * n / sw.Elapsed.TotalSeconds / 1e9;
  }
  public static double Single() { Run(20000000); double best = 0; for (int k = 0; k < 4; k++) best = Math.Max(best, Run(100000000)); return best; }
  public static double All(int t) {
    var r = new double[t]; Run(20000000);
    Parallel.For(0, t, new ParallelOptions { MaxDegreeOfParallelism = t }, i => { r[i] = Run(300000000); });
    double s = 0; foreach (var v in r) s += v; return s / t;
  }
}
"@
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$nominal = $cpu.MaxClockSpeed / 1000.0
$cores = [int]$cpu.NumberOfCores
$single = [RealGhz]::Single()
$all = [RealGhz]::All($cores)
"CPU: $($cpu.Name.Trim())  (nominal/base {0:N2} GHz, {1} cores)" -f $nominal, $cores
"Single-core real speed: {0:N2} GHz  ({1:N0}% of base)" -f $single, (100 * $single / $nominal)
"All-core real speed:    {0:N2} GHz  ({1:N0}% of base)" -f $all, (100 * $all / $nominal)
$c = Get-Counter '\Processor Information(_Total)\% Processor Performance', '\Processor Information(_Total)\Performance Limit Flags' -SampleInterval 1 -MaxSamples 2 -ErrorAction SilentlyContinue
$c.CounterSamples | Group-Object Path | ForEach-Object { "Counter {0}: {1:N1}" -f (($_.Name -split '\\')[-1]), ($_.Group | Measure-Object CookedValue -Average).Average }
if ($single -lt 0.5 * $nominal) { "VERDICT: CPU is pinned far below base clock - look at thermals, charger, and the vendor power driver (AMD PMF / Intel DTT)." }
elseif ($single -lt 0.95 * $nominal) { "VERDICT: capped below base clock even for one thread. Usable, but a power policy/driver is limiting it - check the vendor power driver version and limit flags." }
elseif ($single -lt 1.05 * $nominal) { "VERDICT: runs at base clock but never boosts. Usable; boost is being blocked somewhere." }
else { "VERDICT: boosting normally." }
