#Requires -Version 7.0

<#
.SYNOPSIS
Manually fetches pinned upstream Git objects from the hosted Reticulum node and records provenance.
.DESCRIPTION
A documented manual, human-initiated tool, used rarely (for example before an explicit
reference pin move). It contacts the hosted upstream repository node and public Reticulum
gateways, so it refuses to run under CI (GITHUB_ACTIONS=true or a truthy CI variable).
Automated runs use Save-ReferenceSource.ps1 and a local pinned upstream rngit server instead.

Requires a fresh destination and either a native application or verified Python
reference. Seeds older history from the GitHub mirror, then requires missing
objects and nonzero bundle bytes from the hosted Reticulum repository.
.PARAMETER Application
Published native executable whose rngit client performs the fetch.
Required in the Native parameter set; managed DLLs are rejected.
.PARAMETER Python
Python interpreter for the actual upstream Git helper.
Required in the Python parameter set instead of Application.
.PARAMETER Upstream
Verified pinned Python reference checkout. Required in the Python parameter set.
.PARAMETER Revision
Python reference revision. Defaults to the canonical compatibility pin and must match it.
.PARAMETER Directory
Fresh destination for the fetched repository, bundle, configuration and provenance.
.PARAMETER ClientIdentity
Existing persistent Reticulum identity file that the client presents when it identifies
on the link. Reuse the same identity across manual runs so the node operator sees one
recognizable client. When omitted, a new identity is generated for this run and a warning
is shown. The file is copied into Directory; keep that directory private and never commit it.
.PARAMETER Gateway
Reticulum TCP gateway hostnames or IPv4 addresses, using the same port.
Defaults to rmap.world.
.PARAMETER Port
Gateway TCP port, from 1 through 65535. Defaults to 4242.
.PARAMETER TimeoutSeconds
Timeout for Git subprocesses and the Reticulum fetch, from 1 through 3600 seconds.
Defaults to 900; native fetch process cleanup is allowed an additional 30 seconds.
.EXAMPLE
.\Receive-Reference.ps1 -Application ..\artifacts\native\DotReticulum.Applications.exe -Directory ..\TestResults\reference-fetch -ClientIdentity $HOME\.rngit\client_identity
.EXAMPLE
.\Receive-Reference.ps1 -Application ..\artifacts\native\DotReticulum.Applications.exe -Directory ..\TestResults\reference-fetch -Gateway 'first.example','second.example'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, ParameterSetName = 'Native')] [string] $Application,
    [Parameter(Mandatory, ParameterSetName = 'Python')] [string] $Python,
    [Parameter(Mandatory, ParameterSetName = 'Python')] [string] $Upstream,
    [Parameter(ParameterSetName = 'Python')] [string] $Revision,
    [Parameter(Mandatory)] [string] $Directory,
    [string] $ClientIdentity,
    [ValidateNotNullOrEmpty()] [string[]] $Gateway = @('rmap.world'),
    [ValidateRange(1, 65535)] [int] $Port = 4242,
    [ValidateRange(1, 3600)] [int] $TimeoutSeconds = 900
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Pester\Support\TestProcess.ps1')
. (Join-Path $PSScriptRoot 'Compatibility\Support\Reference.ps1')
Assert-ReferenceManualExecution 'Receive-Reference.ps1'
$network = New-ReferenceGatewayConfiguration -Gateway $Gateway -Port $Port
if (Test-Path -LiteralPath $Directory) { throw 'Fetch directory must be fresh.' }
$pin = Get-CompatibilityReferenceRevision
if (!$Revision) { $Revision = $pin }
if ($Revision -ne $pin) { throw 'Reference retrieval revision must match the canonical pin.' }
$applicationPath = if ($Application) { (Resolve-Path -LiteralPath $Application).Path }
if ($Application -and [IO.Path]::GetExtension($applicationPath) -eq '.dll') { throw 'Hosted reference retrieval requires the published native executable.' }
if ($ClientIdentity) {
    if (!(Test-Path -LiteralPath $ClientIdentity -PathType Leaf)) { throw 'ClientIdentity must be an existing identity file.' }
}
else {
    Write-Warning 'No -ClientIdentity supplied; this run presents a new throwaway identity. Reuse a persistent identity for manual hosted retrieval.'
}
$null = New-Item -ItemType Directory -Path $Directory
$root = (Resolve-Path -LiteralPath $Directory).Path
$repository = Join-Path $root 'repository.git'
$config = Join-Path $root 'config'
$null = New-Item -ItemType Directory -Path $config
$url = 'rns://7649a50d84610232d1416b41d2896aff/reticulum/reticulum'
$seed = '7f2b3b9b524c9386316379af1313b43a5e4f7a5d'

function Invoke-Git([string[]] $Arguments) {
    $result = Invoke-TestProcess git $Arguments -TimeoutSeconds $TimeoutSeconds
    if ($result.Code -ne 0) { throw "Git failed: $($result.Error)" }
    return $result.Output.Trim()
}

$null = Invoke-Git @('init', '--bare', '--initial-branch=main', $repository)
$null = Invoke-Git @('--git-dir', $repository, 'fetch', '--no-tags',
    'https://github.com/markqvist/Reticulum.git', $seed)
$null = Invoke-Git @('--git-dir', $repository, 'update-ref', 'refs/heads/main', $seed)
$missing = Invoke-TestProcess git @('--git-dir', $repository, 'cat-file', '-e', "$pin^{commit}")
if ($missing.Code -eq 0) { throw 'The target pin must be absent before the Reticulum fetch.' }
$fetchArguments = @{
    Url = $url; Repository = $repository; Directory = $root; Configuration = $network.Configuration
    TimeoutSeconds = $TimeoutSeconds; ClientIdentity = $ClientIdentity
}
$bytes = if ($Application) {
    Invoke-ReferenceGitFetch @fetchArguments -Application $applicationPath
}
else {
    Invoke-ReferenceGitFetch @fetchArguments -Python $Python -Upstream $Upstream -Revision $Revision -Seed $seed
}
if ($bytes -le 0) {
    throw 'Reference retrieval requires nonzero Git bundle bytes over Reticulum.'
}
$null = Invoke-Git @('--git-dir', $repository, 'fsck', '--full', '--strict')
$headCommit = Invoke-Git @('--git-dir', $repository, 'rev-parse', 'HEAD')
$headTree = Invoke-Git @('--git-dir', $repository, 'rev-parse', 'HEAD^{tree}')
$null = Invoke-Git @('--git-dir', $repository, 'cat-file', '-e', "$pin^{commit}")
$pinTree = Invoke-Git @('--git-dir', $repository, 'rev-parse', "$pin^{tree}")
if ($pinTree -ne (Get-CompatibilityReferenceTree)) { throw 'The fetched pin tree does not match the canonical pinned tree.' }
$null = Invoke-Git @('--git-dir', $repository, 'update-ref', 'refs/heads/pinned-reference', $pin)
$bundle = Join-Path $root 'reference.bundle'
$null = Invoke-Git @('--git-dir', $repository, 'bundle', 'create', $bundle, '--all')
[ordered]@{
    source = 'reticulum-hosted'
    url = $url
    gateway = $Gateway[0]
    gateways = $network.Gateways
    seed = $seed
    seedSource = 'GitHub comparison mirror; only history through the parent of the pin'
    pin = $pin
    pinTree = $pinTree
    pinInitiallyMissing = ($missing.Code -ne 0)
    head = $headCommit
    tree = $headTree
    networkBundleBytes = $bytes
    bundleSha256 = (Get-FileHash -LiteralPath $bundle -Algorithm SHA256).Hash
    publisherAuthenticated = $false
    hostedNodeContacted = $true
    persistentClientIdentity = [bool] $ClientIdentity
    candidate = if ($Application) { 'DotReticulum' } else { 'Upstream' }
    applicationSha256 = if ($Application) { (Get-FileHash -LiteralPath $applicationPath -Algorithm SHA256).Hash } else { $null }
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $root 'reference-provenance.json') -Encoding utf8
