#Requires -Version 7.0

<#
.SYNOPSIS
Provisions the pinned upstream source from the GitHub comparison mirror and records provenance.
.DESCRIPTION
Fetches exactly the canonical pinned commit (and its history) from the GitHub comparison
mirror into a fresh bare repository, verifies Git object integrity strictly and requires the
pinned commit and tree to equal the canonical constants in tests/Interop/reference_environment.py.
Writes reference.bundle (full history, so the parent of the pin is available) and
reference-provenance.json. This only provisions an already chosen pin; it never selects a new
pin, does not authenticate the publisher and does not contact the hosted Reticulum node or any
Reticulum gateway.
.PARAMETER Directory
Fresh destination for the bare repository, bundle and provenance.
.PARAMETER Url
Git URL to fetch the pin from. Defaults to the GitHub comparison mirror; any other URL is
recorded as a generic Git source rather than the mirror.
.PARAMETER TimeoutSeconds
Timeout for each Git subprocess, from 1 through 3600 seconds. Defaults to 600.
.PARAMETER LegacyRegression
Provisions the separate 1.5.7 reference for unstamped Integration regressions.
.EXAMPLE
.\Save-ReferenceSource.ps1 -Directory ..\TestResults\reference-source
.EXAMPLE
.\Save-ReferenceSource.ps1 -Directory ..\TestResults\reference-source -TimeoutSeconds 1200
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Directory,
    [ValidateNotNullOrEmpty()] [string] $Url,
    [ValidateRange(1, 3600)] [int] $TimeoutSeconds = 600,
    [switch] $LegacyRegression
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Compatibility\Support\Reference.ps1')
$mirror = Get-CompatibilityReferenceMirror
if (!$Url) { $Url = $mirror }
if (Test-Path -LiteralPath $Directory) { throw 'Reference source directory must be fresh.' }
$reference = Get-ReferencePin -LegacyRegression:$LegacyRegression
$pin = $reference.Revision
$pinnedTree = $reference.Tree

function Invoke-Git([string[]] $Arguments) {
    $result = Invoke-TestProcess git $Arguments -TimeoutSeconds $TimeoutSeconds
    if ($result.Code -ne 0) { throw "Git failed: $($result.Error)" }
    return $result.Output.Trim()
}

$null = New-Item -ItemType Directory -Path $Directory
$root = (Resolve-Path -LiteralPath $Directory).Path
$repository = Join-Path $root 'repository.git'
$null = Invoke-Git @('init', '--bare', '--initial-branch=main', $repository)
$null = Invoke-Git @('--git-dir', $repository, 'fetch', '--no-tags', $Url, $pin)
$null = Invoke-Git @('--git-dir', $repository, 'update-ref', 'refs/heads/main', $pin)
$null = Invoke-Git @('--git-dir', $repository, 'update-ref', 'refs/heads/pinned-reference', $pin)
$null = Invoke-Git @('--git-dir', $repository, 'fsck', '--full', '--strict')
$commit = Invoke-Git @('--git-dir', $repository, 'rev-parse', "$pin^{commit}")
$tree = Invoke-Git @('--git-dir', $repository, 'rev-parse', "$pin^{tree}")
if ($commit -ne $pin -or $tree -ne $pinnedTree) { throw 'Provisioned pin commit or tree does not match the canonical pin.' }
$null = Invoke-Git @('--git-dir', $repository, 'cat-file', '-e', "$pin^1^{commit}")
$bundle = Join-Path $root 'reference.bundle'
$null = Invoke-Git @('--git-dir', $repository, 'bundle', 'create', $bundle, '--all')
$null = Invoke-Git @('--git-dir', $repository, 'bundle', 'verify', $bundle)
[ordered]@{
    source = if ($Url -eq $mirror) { 'github-mirror' } else { 'git-url' }
    url = $Url
    pin = $pin
    pinTree = $tree
    head = $commit
    tree = $tree
    bundleSha256 = (Get-FileHash -LiteralPath $bundle -Algorithm SHA256).Hash
    publisherAuthenticated = $false
    hostedNodeContacted = $false
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $root 'reference-provenance.json') -Encoding utf8
