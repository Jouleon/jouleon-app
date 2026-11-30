# Authenticode helpers for the Windows release job (V1-INT-01). Signing itself runs either through
# the Azure Artifact Signing action (release.yml) or, as a fallback, with a PFX file and signtool
# (`-Action pfx`). Windows only; needs signtool.exe from the Windows SDK (preinstalled on the
# GitHub Windows runners).
#
#   pwsh scripts/package/sign-windows.ps1 -Action list   -Path <dir>...
#       Prints every .exe/.dll below the folders that carries no signature yet, one absolute path
#       per line. Files that already have a vendor signature are left alone.
#   pwsh scripts/package/sign-windows.ps1 -Action pfx    -Path <file>... -Pfx <file.pfx>
#       Signs the files with the PFX (password from $env:WINDOWS_PFX_PASSWORD, not a script
#       argument, so it never appears in the job log), SHA-256 file digest, RFC 3161 timestamp
#       from -TimestampUrl.
#   pwsh scripts/package/sign-windows.ps1 -Action verify -Path <dir or file>...
#       `signtool verify /pa` on every .exe/.dll below the folders and on every file given;
#       fails unless each one has a valid signature that chains to a trusted root and a timestamp.
param(
  [Parameter(Mandatory = $true)][ValidateSet('list', 'pfx', 'verify')][string]$Action,
  [Parameter(Mandatory = $true)][string[]]$Path,
  [string]$Pfx,
  [string]$TimestampUrl = 'http://timestamp.digicert.com'
)
$ErrorActionPreference = 'Stop'

# Newest x64 signtool.exe of the installed Windows SDKs.
function Find-SignTool {
  $cmd = Get-Command signtool.exe -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
  $tool = Get-ChildItem -Path $kits -Filter signtool.exe -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.Directory.Name -eq 'x64' } |
    Sort-Object { [version]($_.Directory.Parent.Name -replace '[^0-9.]', '') } -Descending |
    Select-Object -First 1
  if (-not $tool) { throw "signtool.exe not found under $kits" }
  return $tool.FullName
}

# Every .exe/.dll below a folder, or the file itself.
function Expand-Targets([string[]]$Items) {
  foreach ($item in $Items) {
    $full = (Resolve-Path $item).Path
    if (Test-Path $full -PathType Container) {
      Get-ChildItem -Path $full -Recurse -File -Include *.exe, *.dll | ForEach-Object { $_.FullName }
    } else {
      $full
    }
  }
}

switch ($Action) {
  'list' {
    foreach ($f in Expand-Targets $Path) {
      if ((Get-AuthenticodeSignature -FilePath $f).Status -eq 'NotSigned') { $f }
    }
  }
  'pfx' {
    if (-not $Pfx) { throw '-Pfx is required for -Action pfx' }
    if (-not $env:WINDOWS_PFX_PASSWORD) { throw 'WINDOWS_PFX_PASSWORD is not set' }
    $signtool = Find-SignTool
    $files = @(Expand-Targets $Path)
    if ($files.Count -eq 0) { throw 'nothing to sign' }
    foreach ($f in $files) {
      # A timestamp server can be briefly unavailable; retry before failing the release.
      $ok = $false
      foreach ($attempt in 1..3) {
        & $signtool sign /f $Pfx /p $env:WINDOWS_PFX_PASSWORD /fd SHA256 /tr $TimestampUrl /td SHA256 /d Jouleon $f
        if ($LASTEXITCODE -eq 0) { $ok = $true; break }
        Start-Sleep -Seconds (5 * $attempt)
      }
      if (-not $ok) { throw "signtool sign failed for $f" }
    }
    Write-Host "sign-windows.ps1: signed $($files.Count) file(s) with the PFX certificate"
  }
  'verify' {
    $signtool = Find-SignTool
    $files = @(Expand-Targets $Path)
    if ($files.Count -eq 0) { throw 'nothing to verify' }
    $bad = @()
    foreach ($f in $files) {
      # /pa: default Authenticode policy (code signing), /tw: warn if not timestamped.
      $out = & $signtool verify /pa /tw $f 2>&1
      if ($LASTEXITCODE -ne 0 -or ($out -match 'not timestamped')) {
        $out | Write-Host
        $bad += $f
        continue
      }
      $sig = Get-AuthenticodeSignature -FilePath $f
      Write-Host ("OK  {0}  ({1})" -f $f, $sig.SignerCertificate.Subject)
    }
    if ($bad.Count -gt 0) { throw "missing, invalid or untimestamped signature: $($bad -join ', ')" }
    Write-Host "sign-windows.ps1: $($files.Count) signature(s) verified"
  }
}
