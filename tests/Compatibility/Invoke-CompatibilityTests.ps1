#Requires -Version 7.0

<#
.SYNOPSIS
Runs shared advertised-claim acceptance against candidate executables.
.DESCRIPTION
Requires Pester 5.7.1+ and a verified pinned Python reference. Selects DotReticulum,
Upstream or Both and saves individual outcomes. All cases use local peers: T001 runs
an actual pinned upstream rngit server on loopback and fetches from it with the
candidate's Git client. No case contacts the hosted upstream Reticulum node or a
public Reticulum gateway. Results are saved without writing an Actions job summary;
New-CompatibilitySummary.ps1 renders the combined table.
With no arguments, prepares a fresh native build and provisions the pinned reference
from the GitHub comparison mirror automatically, then runs Both. Requires Git, Python,
the .NET SDK, native build tools and HTTPS access to github.com. Nothing is installed
globally; Python dependencies are installed into the run's virtual environment.
Use -Prepare to retain this automatic setup while overriding selected parameters.
See docs\testing.md for the suite map and evidence boundaries.
.PARAMETER Application
Path to the candidate executable or managed DLL. Explicit runs default to the
built Release DLL. Preparation publishes a native candidate unless this is supplied
or only Upstream is selected.
.PARAMETER Python
Python interpreter for the verified reference. Defaults to DOTRETICULUM_PYTHON.
With ProvisionReference, the provisioned reference supplies this path and this
value (or python on Windows / python3 elsewhere) only creates its virtual environment.
.PARAMETER Upstream
Verified pinned reference checkout. Defaults to DOTRETICULUM_UPSTREAM.
With ProvisionReference, the provisioned reference supplies this path.
.PARAMETER OutputDirectory
Fresh directory for candidate observations, NUnit XML and JSON reports.
Preparation defaults to a unique TestResults\compatibility-local-* directory.
Explicit runs without Prepare default to TestResults\compatibility.
.PARAMETER Label
Legacy label accepted for existing callers; currently has no effect on saved reports.
.PARAMETER NoJobSummary
Legacy switch accepted for existing callers; this runner never writes a job summary.
.PARAMETER Implementation
Candidate selection: Both, DotReticulum or Upstream. Defaults to Both.
.PARAMETER ProvisionReference
Provisions the pinned reference from the GitHub comparison mirror into a fresh
ReferenceDirectory with Save-ReferenceSource.ps1, then creates its verified checkout and
isolated Python environment with Initialize-Reference.ps1. Requires ReferenceDirectory.
.PARAMETER ReferenceDirectory
Reference directory containing reference.bundle and reference-provenance.json. Must be
fresh when ProvisionReference is enabled; otherwise it must already be provisioned for T001.
Preparation defaults to the reference subdirectory of OutputDirectory.
.PARAMETER Prepare
Publishes the native candidate when Application is omitted, enables ProvisionReference
and chooses fresh results/reference directories when omitted. Runs automatically
when no parameters are supplied. Use with overrides such as Implementation or OutputDirectory.
Explicit invocations without Prepare retain manual setup.
.PARAMETER Stage
Runs all cases, only the retrieval case (T001), or the remaining cases. Staged runs
write individual Pester reports for an explicit CI handoff and need an already
provisioned reference; the remaining cases do not depend on T001's outcome.
.PARAMETER ProbeStampInterop
Runs the stamp-dependent scenarios even for the as-yet unstamped .NET candidate.
Use for diagnosis; actual failures remain failures.
.EXAMPLE
.\Invoke-CompatibilityTests.ps1
.EXAMPLE
.\Invoke-CompatibilityTests.ps1 -Prepare -Implementation Upstream
.EXAMPLE
.\Invoke-CompatibilityTests.ps1 -Application .\artifacts\native\DotReticulum.Applications.exe -Implementation DotReticulum -ProvisionReference -ReferenceDirectory .\TestResults\reference
.EXAMPLE
.\Invoke-CompatibilityTests.ps1 -Python C:\Reference\venv\Scripts\python.exe -Upstream C:\Reference\upstream
#>
[CmdletBinding()]
param(
    [string] $Application = (Join-Path $PSScriptRoot '..\..\src\DotReticulum.Applications\bin\Release\net10.0\DotReticulum.Applications.dll'),
    [string] $Python = $env:DOTRETICULUM_PYTHON,
    [string] $Upstream = $env:DOTRETICULUM_UPSTREAM,
    [string] $OutputDirectory = (Join-Path $PSScriptRoot '..\..\TestResults\compatibility'),
    [string] $Label = 'Advertised-core compatibility',
    [switch] $NoJobSummary,
    [ValidateSet('Both', 'DotReticulum', 'Upstream')] [string] $Implementation = 'Both',
    [switch] $ProvisionReference,
    [string] $ReferenceDirectory,
    [switch] $Prepare,
    [ValidateSet('All', 'Retrieval', 'Remaining')] [string] $Stage = 'All',
    [switch] $ProbeStampInterop
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Support\Discovery.ps1')
. (Join-Path $PSScriptRoot 'Support\Export.ps1')
Initialize-CompatibilityPester
$prepareRun = $Prepare -or $PSBoundParameters.Count -eq 0
if ($prepareRun) {
    if ($PSBoundParameters.ContainsKey('ProvisionReference') -and !$ProvisionReference) {
        throw '-Prepare requires reference provisioning; omit -ProvisionReference:$false.'
    }
    . (Join-Path $PSScriptRoot 'Support\Preparation.ps1')
    $options = @{ Python = $Python; ReferenceDirectory = $ReferenceDirectory; Implementation = $Implementation }
    foreach ($name in 'Application', 'OutputDirectory') {
        if ($PSBoundParameters.ContainsKey($name)) { $options[$name] = $PSBoundParameters[$name] }
    }
    $prepared = Initialize-CompatibilityLocalRun @options
    $Application = $prepared.Application
    $Python = $prepared.Python
    $OutputDirectory = $prepared.OutputDirectory
    $ReferenceDirectory = $prepared.ReferenceDirectory
    $ProvisionReference = $true
}
elseif (Test-Path -LiteralPath $OutputDirectory) { throw 'Comparison directory must be fresh.' }
if ($Stage -ne 'All' -and ($prepareRun -or $Implementation -eq 'Both')) {
    throw 'Staged execution requires an explicit single implementation and no automatic preparation.'
}
if ($ProvisionReference) {
    if (!$ReferenceDirectory -or (Test-Path -LiteralPath $ReferenceDirectory)) {
        throw '-ProvisionReference requires a fresh -ReferenceDirectory.'
    }
    if ($Stage -ne 'All') { throw 'Staged execution requires an already provisioned reference; provision it before the first stage.' }
}
$revision = Get-CompatibilityReferenceRevision
if (!$prepareRun) { $null = New-Item -ItemType Directory -Path $OutputDirectory }
$root = (Resolve-Path -LiteralPath $OutputDirectory).Path
$native = if ($Implementation -ne 'Upstream') { (Resolve-Path -LiteralPath $Application).Path } else { $null }
$referenceRoot = if ($ReferenceDirectory) { [IO.Path]::GetFullPath($ReferenceDirectory) } else { $null }
if ($Stage -eq 'Retrieval' -and !$referenceRoot) { throw 'The retrieval stage requires a provisioned -ReferenceDirectory.' }
if ($ProvisionReference) {
    & (Join-Path $PSScriptRoot '..\Save-ReferenceSource.ps1') -Directory $referenceRoot
    $environmentDirectory = Join-Path $referenceRoot 'python'
    $bootstrapPython = if ($Python) { $Python } elseif ($IsWindows) { 'python' } else { 'python3' }
    $null = & (Join-Path $PSScriptRoot '..\Initialize-Reference.ps1') -Bundle (Join-Path $referenceRoot 'reference.bundle') `
        -Directory $environmentDirectory -Python $bootstrapPython | Out-Host
    $Python = Join-Path $environmentDirectory $(if ($IsWindows) { 'venv\Scripts\python.exe' } else { 'venv\bin\python' })
    $Upstream = Join-Path $environmentDirectory 'upstream'
}
$implementations = if ($Implementation -eq 'Both') { @('DotReticulum', 'Upstream') } else { @($Implementation) }
$failed = $false
foreach ($candidate in $implementations) {
    $directory = Join-Path $root $candidate
    $null = New-Item -ItemType Directory -Path $directory
    $context = @{
        Application = $native; Python = $Python; Upstream = $Upstream; Revision = $revision
        OutputDirectory = $directory; Implementation = $candidate; ReferenceDirectory = $referenceRoot
        ProbeStampInterop = $ProbeStampInterop
    }
    $null = Get-CompatibilityDiscovery $context
    $file = if ($candidate -eq 'Upstream') { 'upstream.json' } else { 'compatibility.json' }
    $configuration = New-CompatibilityConfiguration $context
    if ($Stage -eq 'Retrieval') { $configuration.Filter.Tag = 'T001' }
    if ($Stage -eq 'Remaining') { $configuration.Filter.ExcludeTag = 'T001' }
    $configuration.Output.Verbosity = 'Detailed'
    $configuration.TestResult.Enabled = $true
    $configuration.TestResult.OutputFormat = 'NUnitXml'
    $configuration.TestResult.OutputPath = Join-Path $root "$candidate.nunit.xml"
    $result = Invoke-Pester -Configuration $configuration
    Export-CompatibilityResults $result $revision (Join-Path $root $file)
    $stampSkippedRetrieval = $Stage -eq 'Retrieval' -and $candidate -eq 'DotReticulum' -and
        !$ProbeStampInterop -and $result.SkippedCount -eq 1
    if ($result.FailedCount -gt 0 -or $result.FailedContainersCount -gt 0 -or $result.FailedBlocksCount -gt 0 -or
        (!$stampSkippedRetrieval -and ($result.PassedCount -eq 0 -or $result.Result -ne 'Passed'))) {
        $failed = $true
    }
}
if ($failed) { exit 1 }
