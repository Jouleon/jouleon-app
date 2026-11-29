# Smoke test for the Windows installer: installs the MSI silently for the current user, checks
# that Jouleon.exe, the Rust library and the start-menu shortcut exist, then uninstalls silently
# and checks that the program folder is gone.
#
#   pwsh scripts/package/smoke-msi.ps1 -Msi dist\jouleon-<version>-windows-x64.msi
param([Parameter(Mandatory = $true)][string]$Msi)
$ErrorActionPreference = 'Stop'

$Msi = (Resolve-Path $Msi).Path
$dir = Join-Path $env:LOCALAPPDATA 'Programs\Jouleon'
$tmp = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$shortcut = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Jouleon.lnk'

function Invoke-Msiexec([string[]]$Arguments, [string]$Log) {
  $p = Start-Process msiexec.exe -ArgumentList ($Arguments + @('/qn', '/l*v', "`"$Log`"")) -Wait -PassThru
  if ($p.ExitCode -ne 0) {
    Get-Content $Log -Tail 60 | Write-Host
    throw "msiexec $($Arguments -join ' ') failed with exit code $($p.ExitCode)"
  }
}

Invoke-Msiexec @('/i', "`"$Msi`"") (Join-Path $tmp 'msi-install.log')
foreach ($f in @((Join-Path $dir 'Jouleon.exe'), (Join-Path $dir 'jouleon_ffi.dll'), $shortcut)) {
  if (-not (Test-Path $f)) { throw "missing after install: $f" }
}
Write-Host "smoke-msi.ps1: installed to $dir - OK"

Invoke-Msiexec @('/x', "`"$Msi`"") (Join-Path $tmp 'msi-uninstall.log')
if (Test-Path (Join-Path $dir 'Jouleon.exe')) { throw "Jouleon.exe still present after uninstall" }
if (Test-Path $shortcut) { throw "start-menu shortcut still present after uninstall" }
Write-Host "smoke-msi.ps1: uninstalled - OK"
