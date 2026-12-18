#Requires -Version 7.0

<#
.SYNOPSIS
Creates a verified pinned checkout and isolated Python environment.
.DESCRIPTION
Validates the reference bundle against its provenance and the canonical pin and tree,
checks Git objects and installs reference dependencies into a new virtual environment. Requires Git,
Python and a fresh destination. Exports reference paths in GitHub Actions.
.PARAMETER Bundle
reference.bundle containing the canonical pinned commit, provisioned from the GitHub
mirror by Save-ReferenceSource.ps1 or manually fetched by Receive-Reference.ps1.
.PARAMETER Directory
Fresh destination for the upstream checkout and isolated Python virtual environment.
.PARAMETER Python
Python command or interpreter path used to create the virtual environment.
Defaults to python.
.PARAMETER Provenance
Reference provenance JSON used to validate the pin, tree and bundle digest.
Defaults to reference-provenance.json beside Bundle.
.PARAMETER LegacyRegression
Requires the separate 1.5.7 bundle and exports DOTRETICULUM_LEGACY_* paths instead
of overwriting the canonical reference paths.
.EXAMPLE
.\Initialize-Reference.ps1 -Bundle ..\TestResults\reference-source\reference.bundle -Directory ..\TestResults\reference-python
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Bundle,
    [Parameter(Mandatory)] [string] $Directory,
    [string] $Python = 'python',
    [string] $Provenance = (Join-Path (Split-Path $Bundle -Parent) 'reference-provenance.json'),
    [switch] $LegacyRegression
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Compatibility\Support\Reference.ps1')
$reference = Get-ReferencePin -LegacyRegression:$LegacyRegression
$pin = $reference.Revision
$bundlePath = (Resolve-Path -LiteralPath $Bundle).Path
$pinnedTree = $reference.Tree
$provenanceData = Get-Content -LiteralPath $Provenance -Raw | ConvertFrom-Json
if ($provenanceData.pin -ne $pin -or $provenanceData.pinTree -ne $pinnedTree -or
    $provenanceData.bundleSha256 -ne (Get-FileHash -LiteralPath $bundlePath -Algorithm SHA256).Hash) {
    throw 'Reference provenance pin, pinned tree or bundle digest is invalid.'
}
if (Test-Path -LiteralPath $Directory) { throw 'Reference directory must be fresh.' }
$null = New-Item -ItemType Directory -Path $Directory
$directoryPath = (Resolve-Path -LiteralPath $Directory).Path
$checkout = Join-Path $directoryPath 'upstream'
$venv = Join-Path $directoryPath 'venv'
& git clone --no-checkout $bundlePath $checkout
if ($LASTEXITCODE -ne 0) { throw 'Reference bundle clone failed.' }
& git -C $checkout fsck --full --strict
if ($LASTEXITCODE -ne 0) { throw 'Reference object integrity check failed.' }
& git -C $checkout -c advice.detachedHead=false checkout --detach $pin
if ($LASTEXITCODE -ne 0) { throw 'Reference bundle does not contain the pinned revision.' }
$pinTree = & git -C $checkout rev-parse 'HEAD^{tree}'
if ($LASTEXITCODE -ne 0 -or $pinTree -ne $pinnedTree) { throw 'Reference pinned tree does not match the canonical pinned tree.' }
& $Python -m venv $venv
if ($LASTEXITCODE -ne 0) { throw 'Reference venv creation failed.' }
$interpreter = Join-Path $venv $(if ($IsWindows) { 'Scripts\python.exe' } else { 'bin\python' })
& $interpreter -m pip install --disable-pip-version-check -r (Join-Path $PSScriptRoot 'Interop\reference-requirements.txt') "rns==$($reference.Version)"
if ($LASTEXITCODE -ne 0) { throw 'Reference dependency installation failed.' }
$savedPath = $env:PYTHONPATH
$savedUpstream = $env:DOTRETICULUM_UPSTREAM
$savedLegacy = $env:DOTRETICULUM_LEGACY_REGRESSION
try {
    $env:PYTHONPATH = $checkout
    $env:DOTRETICULUM_UPSTREAM = $checkout
    $env:DOTRETICULUM_LEGACY_REGRESSION = if ($LegacyRegression) { '1' } else { $null }
    & $interpreter (Join-Path $PSScriptRoot 'Interop\verify_reference.py')
    if ($LASTEXITCODE -ne 0) { throw 'Pinned reference verification failed.' }
}
finally {
    $env:PYTHONPATH = $savedPath
    $env:DOTRETICULUM_UPSTREAM = $savedUpstream
    $env:DOTRETICULUM_LEGACY_REGRESSION = $savedLegacy
}
if ($env:GITHUB_ENV) {
    $prefix = if ($LegacyRegression) { 'DOTRETICULUM_LEGACY' } else { 'DOTRETICULUM' }
    "${prefix}_PYTHON=$interpreter" | Add-Content -LiteralPath $env:GITHUB_ENV
    "${prefix}_UPSTREAM=$checkout" | Add-Content -LiteralPath $env:GITHUB_ENV
}
[pscustomobject]@{ Python = $interpreter; Upstream = $checkout; Revision = $pin }
