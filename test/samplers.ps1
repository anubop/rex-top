# Runs every sampler for a few seconds on this Windows machine, in the
# PowerShell that Vitals uses. LUA names the Lua to use.
$ErrorActionPreference = 'Stop'
Set-Location "$PSScriptRoot\.."
$lua = if ($env:LUA) { $env:LUA } else { 'lua' }
$dir = New-Item -ItemType Directory "$env:TEMP\rex-vitals-$PID"
$failed = $false
$runs = foreach ($name in 'reading', 'disk', 'network', 'gpu') {
  $part = if ($name -eq 'reading') { 'reading' } else { 'details' }
  & $lua test/sampler.lua script windows $part $name |
    Set-Content -Encoding ascii "$dir\$name.ps1"
  $process = Start-Process powershell.exe -PassThru -NoNewWindow -ArgumentList `
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$dir\$name.ps1" `
    -RedirectStandardOutput "$dir\$name.out" `
    -RedirectStandardError "$dir\$name.err"
  @{ name = $name; process = $process }
}
Start-Sleep 20
foreach ($run in $runs) {
  $name = $run.name
  if (-not $run.process.HasExited) { $run.process.Kill() }
  $run.process.WaitForExit()
  Get-Content "$dir\$name.err"
  cmd /c "$lua test/sampler.lua check $name < `"$dir\$name.out`""
  if ($LASTEXITCODE -ne 0) { $failed = $true }
}
Remove-Item -Recurse $dir
if ($failed) { exit 1 }
