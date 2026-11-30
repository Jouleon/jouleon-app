# Smoke test for the Windows installer (BETA-INT-01, V1-INT-01):
#   1. the package is per-user (no elevation flag, no ALLUSERS) and has the licence and
#      install-folder dialogs;
#   2. silent install into the default folder %LOCALAPPDATA%\Programs\Jouleon: Jouleon.exe, the
#      Rust library, the Flutter data and the start-menu shortcut exist; silent uninstall removes
#      the program folder, the shortcut and the HKCU\Software\Jouleon key;
#   3. the same with a folder chosen through INSTALLFOLDER (what the setup UI sets);
#   4. with -Signed: the MSI and the installed Jouleon.exe carry a valid signature.
#
#   pwsh scripts/package/smoke-msi.ps1 -Msi dist\jouleon-<version>-windows-x64.msi [-Signed]
#
# The GitHub runner user is an administrator, so step 2 alone does not prove a non-admin install;
# step 1 checks the package flags that make Windows Installer run it without elevation.
param(
  [Parameter(Mandatory = $true)][string]$Msi,
  [switch]$Signed
)
$ErrorActionPreference = 'Stop'

$Msi = (Resolve-Path $Msi).Path
$tmp = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$defaultDir = Join-Path $env:LOCALAPPDATA 'Programs\Jouleon'
$customDir = Join-Path $tmp 'Jouleon Custom Folder'
$shortcut = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Jouleon.lnk'
$regKey = 'HKCU:\Software\Jouleon'

# --- 1. package flags (Windows Installer COM API, late bound) -------------------------------
function Invoke-Com($Object, [string]$Name, [string]$Kind, [object[]]$Arguments = @()) {
  $flags = [Reflection.BindingFlags]::$Kind
  return $Object.GetType().InvokeMember($Name, $flags, $null, $Object, $Arguments)
}

# First column of every row of a query on the MSI database (opened read-only).
function Get-MsiQuery([string]$Sql) {
  $installer = New-Object -ComObject WindowsInstaller.Installer
  $db = Invoke-Com $installer 'OpenDatabase' 'InvokeMethod' @($Msi, 0)
  $view = Invoke-Com $db 'OpenView' 'InvokeMethod' @($Sql)
  Invoke-Com $view 'Execute' 'InvokeMethod' | Out-Null
  $rows = @()
  while ($true) {
    $rec = Invoke-Com $view 'Fetch' 'InvokeMethod'
    if ($null -eq $rec) { break }
    $rows += Invoke-Com $rec 'StringData' 'GetProperty' @(1)
  }
  Invoke-Com $view 'Close' 'InvokeMethod' | Out-Null
  [Runtime.InteropServices.Marshal]::ReleaseComObject($view) | Out-Null
  [Runtime.InteropServices.Marshal]::ReleaseComObject($db) | Out-Null
  return , $rows
}

$installer = New-Object -ComObject WindowsInstaller.Installer
$summary = Invoke-Com $installer 'SummaryInformation' 'GetProperty' @($Msi, 0)
# PID_WORDCOUNT (15), bit value 8: elevated privileges are not required.
$wordCount = [int](Invoke-Com $summary 'Property' 'GetProperty' @(15))
[Runtime.InteropServices.Marshal]::ReleaseComObject($summary) | Out-Null
if (($wordCount -band 8) -eq 0) { throw "MSI requests elevation (word count $wordCount, bit 8 not set)" }
if ((Get-MsiQuery "SELECT ``Value`` FROM ``Property`` WHERE ``Property``='ALLUSERS'").Count -ne 0) {
  throw 'MSI sets ALLUSERS (per-machine install)'
}
foreach ($dlg in @('InstallDirDlg', 'LicenseAgreementDlg')) {
  if ((Get-MsiQuery "SELECT ``Dialog`` FROM ``Dialog`` WHERE ``Dialog``='$dlg'").Count -ne 1) {
    throw "MSI has no $dlg (setup UI missing)"
  }
}
Write-Host "smoke-msi.ps1: per-user package (word count $wordCount), setup UI with licence and folder dialog - OK"

# --- 2./3. install, check, uninstall ---------------------------------------------------------
function Invoke-Msiexec([string[]]$Arguments, [string]$Log) {
  $p = Start-Process msiexec.exe -ArgumentList ($Arguments + @('/qn', '/l*v', "`"$Log`"")) -Wait -PassThru
  if ($p.ExitCode -ne 0) {
    Get-Content $Log -Tail 60 | Write-Host
    throw "msiexec $($Arguments -join ' ') failed with exit code $($p.ExitCode)"
  }
}

function Test-InstallCycle([string]$Dir, [string[]]$Extra, [string]$Tag) {
  Invoke-Msiexec (@('/i', "`"$Msi`"") + $Extra) (Join-Path $tmp "msi-install-$Tag.log")
  $expected = @(
    (Join-Path $Dir 'Jouleon.exe'),
    (Join-Path $Dir 'jouleon_ffi.dll'),
    (Join-Path $Dir 'data\icudtl.dat'),
    $shortcut
  )
  foreach ($f in $expected) {
    if (-not (Test-Path $f)) { throw "[$Tag] missing after install: $f" }
  }
  $target = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut).TargetPath
  if ($target -ne (Join-Path $Dir 'Jouleon.exe')) { throw "[$Tag] shortcut points to $target" }
  $stored = (Get-ItemProperty -Path $regKey -Name InstallFolder).InstallFolder.TrimEnd('\')
  if ($stored -ne $Dir.TrimEnd('\')) { throw "[$Tag] HKCU InstallFolder is $stored, expected $Dir" }
  if ($Signed) {
    $sig = Get-AuthenticodeSignature -FilePath (Join-Path $Dir 'Jouleon.exe')
    if ($sig.Status -ne 'Valid') { throw "[$Tag] installed Jouleon.exe signature: $($sig.Status)" }
  }
  Write-Host "smoke-msi.ps1: [$Tag] installed to $Dir - OK"

  Invoke-Msiexec @('/x', "`"$Msi`"") (Join-Path $tmp "msi-uninstall-$Tag.log")
  if (Test-Path $Dir) {
    Get-ChildItem -Path $Dir -Recurse | Select-Object -First 20 |
      ForEach-Object { Write-Host "  left: $($_.FullName)" }
    throw "[$Tag] program folder still present after uninstall: $Dir"
  }
  if (Test-Path $shortcut) { throw "[$Tag] start-menu shortcut still present after uninstall" }
  if (Test-Path $regKey) { throw "[$Tag] $regKey still present after uninstall" }
  Write-Host "smoke-msi.ps1: [$Tag] uninstalled cleanly - OK"
}

Test-InstallCycle $defaultDir @() 'default'
Test-InstallCycle $customDir @("INSTALLFOLDER=`"$customDir`"") 'custom'

# --- 4. signature of the package itself ------------------------------------------------------
if ($Signed) {
  $sig = Get-AuthenticodeSignature -FilePath $Msi
  if ($sig.Status -ne 'Valid') { throw "MSI signature: $($sig.Status)" }
  Write-Host "smoke-msi.ps1: MSI signed by $($sig.SignerCertificate.Subject) - OK"
}
