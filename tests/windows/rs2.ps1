# RS2. remote-setup check.ps1 reads the Herdr start at sign-in from the HKCU Run entry, and
# flags an old Startup-folder shortcut. Runs on a throwaway CI runner. Generic data only.
$ErrorActionPreference = 'Continue'
$script:failed = $false
$repo = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$check = Join-Path $repo 'template\skills\remote-setup\check.ps1'
$exe = (Get-Process -Id $PID).Path
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$name = 'Company OS Herdr'
$lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Company OS Herdr.lnk'
$conhost = Join-Path $env:WINDIR 'System32\conhost.exe'
$good = "`"$conhost`" --headless powershell -NoProfile -Command `"herdr server`""

function Say([string]$Name, [bool]$Ok, [string]$Detail) {
  if ($Ok) { Write-Output "RS2 $Name PASS" } else { Write-Output "RS2 $Name FAIL $Detail"; $script:failed = $true }
}
function Run-Check { & $exe -NoProfile -ExecutionPolicy Bypass -File $check 2>&1 | Out-String }

$before = (Get-ItemProperty -Path $runKey -Name $name -ErrorAction SilentlyContinue).$name
# Keep a real shortcut, if there is one, and put it back after.
$saved = Join-Path ([IO.Path]::GetTempPath()) ('rs2-' + [guid]::NewGuid() + '.lnk')
if (Test-Path -LiteralPath $lnk) { Copy-Item -LiteralPath $lnk -Destination $saved }
try {
  Remove-ItemProperty -Path $runKey -Name $name -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $lnk -ErrorAction SilentlyContinue
  $o = Run-Check
  Say 'no-entry' ($o -match 'FAIL  Herdr does not start by itself after a restart') $o

  Set-ItemProperty -Path $runKey -Name $name -Value $good
  $o = Run-Check
  Say 'good-entry' (($o -match 'PASS  Herdr starts by itself at sign-in') -and ($o -notmatch 'old Herdr shortcut')) $o

  Set-ItemProperty -Path $runKey -Name $name -Value 'herdr.exe server'
  $o = Run-Check
  Say 'window-entry' ($o -match 'FAIL  The Herdr Run entry does not start Herdr with no window') $o

  Set-ItemProperty -Path $runKey -Name $name -Value $good
  $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
  $s.TargetPath = $conhost; $s.Arguments = '--headless herdr server'; $s.Save()
  $o = Run-Check
  Say 'old-shortcut' ($o -match 'FAIL  An old Herdr shortcut is in the Startup folder') $o
} finally {
  Remove-Item -LiteralPath $lnk -ErrorAction SilentlyContinue
  if (Test-Path -LiteralPath $saved) { Move-Item -LiteralPath $saved -Destination $lnk }
  if ($before) { Set-ItemProperty -Path $runKey -Name $name -Value $before }
  else { Remove-ItemProperty -Path $runKey -Name $name -ErrorAction SilentlyContinue }
}
if ($script:failed) { exit 1 }
exit 0
