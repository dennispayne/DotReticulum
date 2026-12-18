#Requires -Version 7.0

<#
.SYNOPSIS
Runs tooling and application process tests with Pester.
.DESCRIPTION
Requires Pester 5.7.1+. Uses the built Release DLL unless -Application is supplied.
-ToolingOnly needs no application. Git remote comparisons require Python and Upstream.
See docs\testing.md for the test groups, prerequisites and evidence boundaries.
.PARAMETER Application
Application executable or managed DLL under test. Defaults to the built Release DLL.
.PARAMETER ToolingOnly
Runs only tooling/reporting tests without requiring an application build.
Cannot be combined with GitRemote, GitHosting or NativePackaging.
.PARAMETER GitRemote
Adds live Git remote comparisons against the pinned Python reference.
Requires Python and Upstream.
.PARAMETER GitHosting
Builds the presentation subprocess fixture and adds Git hosting, signing and media tests.
.PARAMETER NativePackaging
Adds installation and package process tests. Requires Application to be a published
native executable rather than a managed DLL.
.PARAMETER InstallerDirectory
Directory containing installers to exercise with -ToolingOnly. Also requires
StagedPackageDirectory, InstallerVersion and InstallerBasename.
.PARAMETER StagedPackageDirectory
The validated staged package used to build the installers.
.PARAMETER InstallerVersion
The four-part application version used to build the installers.
.PARAMETER InstallerBasename
Installer filename prefix without an extension.
.PARAMETER InstallerOnly
Runs only the installer tests. Requires -ToolingOnly and the installer inputs.
.PARAMETER InstallerSystemTest
Also installs and removes packages on a disposable GitHub Actions runner.
.PARAMETER Python
Python interpreter for 1.5.7 regression cases. Defaults to DOTRETICULUM_PYTHON.
.PARAMETER Upstream
Verified 1.5.7 regression checkout. Defaults to DOTRETICULUM_UPSTREAM.
Set DOTRETICULUM_LEGACY_REGRESSION=1 when supplying the regression peer.
.PARAMETER AuthorizeRNodeFirmware
Opts into physical RAK4631 EEPROM-setting and same-version DFU reflash acceptance.
Requires RNodeUsbSerial, RNodeFirmwareVersion and an independently installed RNodeFlasher.
The test changes and restores display brightness; it never enables the LoRa radio.
.PARAMETER RNodeUsbSerial
Stable USB serial identity of the explicitly authorized RAK4631, not its changing COM port.
.PARAMETER RNodeFirmwareVersion
Exact installed firmware release to reinstall during authorized physical acceptance.
.PARAMETER RNodeFlasher
Absolute path to the independently installed adafruit-nrfutil executable.
.EXAMPLE
.\Invoke-PesterTests.ps1 -ToolingOnly
#>
[CmdletBinding()]
param(
    [string] $Application = (Join-Path $PSScriptRoot '..\src\DotReticulum.Applications\bin\Release\net10.0\DotReticulum.Applications.dll'),
    [switch] $ToolingOnly,
    [switch] $GitRemote,
    [switch] $GitHosting,
    [switch] $NativePackaging,
    [string] $InstallerDirectory,
    [string] $StagedPackageDirectory,
    [string] $InstallerVersion,
    [string] $InstallerBasename,
    [switch] $InstallerOnly,
    [switch] $InstallerSystemTest,
    [string] $Python = $env:DOTRETICULUM_PYTHON,
    [string] $Upstream = $env:DOTRETICULUM_UPSTREAM,
    [switch] $AuthorizeRNodeFirmware,
    [string] $RNodeUsbSerial,
    [string] $RNodeFirmwareVersion,
    [string] $RNodeFlasher
)

$ErrorActionPreference = 'Stop'
if (($GitRemote -or $GitHosting -or $NativePackaging -or $AuthorizeRNodeFirmware) -and $ToolingOnly) { throw 'Application suites cannot be combined with -ToolingOnly.' }
if ($InstallerDirectory -or $StagedPackageDirectory -or $InstallerVersion -or $InstallerBasename -or $InstallerOnly -or $InstallerSystemTest) {
    if (!$ToolingOnly -or !$InstallerDirectory -or !$StagedPackageDirectory -or !$InstallerVersion -or !$InstallerBasename) {
        throw 'Installer testing requires -ToolingOnly, -InstallerDirectory, -StagedPackageDirectory, -InstallerVersion and -InstallerBasename.'
    }
}
if ($InstallerSystemTest -and ($env:GITHUB_ACTIONS -ne 'true' -or
        $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:DOTRETICULUM_DISPOSABLE_INSTALL_TEST -ne '1')) {
    throw 'System installation tests require an explicitly opted-in disposable GitHub-hosted runner.'
}
if ($AuthorizeRNodeFirmware -and (!$RNodeUsbSerial -or !$RNodeFirmwareVersion -or !$RNodeFlasher)) {
    throw '-AuthorizeRNodeFirmware requires -RNodeUsbSerial, -RNodeFirmwareVersion and -RNodeFlasher.'
}
if (!$AuthorizeRNodeFirmware -and ($RNodeUsbSerial -or $RNodeFirmwareVersion -or $RNodeFlasher)) {
    throw 'Physical RNode parameters require -AuthorizeRNodeFirmware.'
}
if ($GitRemote -and ([string]::IsNullOrWhiteSpace($Python) -or [string]::IsNullOrWhiteSpace($Upstream))) {
    throw '-GitRemote requires -Python and -Upstream, or their DOTRETICULUM_* environment variables.'
}
if ($Python -and $Upstream -and $env:DOTRETICULUM_LEGACY_REGRESSION -ne '1' -and !$ToolingOnly) {
    throw 'Mixed-peer process regressions require the verified 1.5.7 peer and DOTRETICULUM_LEGACY_REGRESSION=1. Use Invoke-CompatibilityTests.ps1 for the 1.6.2 reference.'
}
if ($ToolingOnly -and !$PSBoundParameters.ContainsKey('Application')) { $Application = '' }
Import-Module Pester -MinimumVersion 5.7.1 -ErrorAction Stop
$containers = @()
if (!$InstallerOnly) {
    $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\Tooling\Coverage.Tests.ps1')
    $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\Tooling\StaticAnalysis.Tests.ps1')
    $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\Tooling\BuildArtifacts.Tests.ps1')
    $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\Tooling\ReleaseChecks.Tests.ps1')
}
if ($InstallerDirectory) {
    $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\Tooling\NativeInstallers.Tests.ps1') -Data @{
        InstallerDirectory = (Resolve-Path -LiteralPath $InstallerDirectory).Path
        StagedPackageDirectory = (Resolve-Path -LiteralPath $StagedPackageDirectory).Path
        Version = $InstallerVersion
        Basename = $InstallerBasename
        SystemTest = [bool]$InstallerSystemTest
    }
}
if (!$ToolingOnly) {
    $resolved = (Resolve-Path -LiteralPath $Application).Path
    if ($NativePackaging) {
        if ([IO.Path]::GetExtension($resolved) -eq '.dll') {
            throw '-NativePackaging requires a published native application, not a managed DLL.'
        }
        $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\ProcessIntegration\NativePackageInstallation.Tests.ps1') -Data @{
            Application = $resolved
        }
    }
    $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\ProcessIntegration\Cli.Tests.ps1') -Data @{ Application = $resolved }
    $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\ProcessIntegration\DaemonConfiguration.Tests.ps1') -Data @{ Application = $resolved }
    $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\ProcessIntegration\AuthenticatedTcpInterface.Tests.ps1') -Data @{ Application = $resolved }
    $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\ProcessIntegration\StreamedResourceStorage.Tests.ps1') -Data @{ Application = $resolved }
    $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\ProcessIntegration\NativeInterfaceProcesses.Tests.ps1') -Data @{ Application = $resolved }
    $processSuites = @(
        @{ Name = 'Identity'; File = 'IdentityCli' }
        @{ Name = 'NetworkUtilities'; File = 'NetworkUtilityProcesses' }
        @{ Name = 'Shell'; File = 'RemoteShell' }
        @{ Name = 'Device'; File = 'DeviceMaintenance' }
        @{ Name = 'Transfer'; File = 'FileTransferAndRemoteExecution' }
    )
    foreach ($suite in $processSuites) {
        $data = @{
            Application = $resolved
            Python = $Python
            Upstream = $Upstream
        }
        if ($suite.Name -eq 'Device') {
            $data.AuthorizeRNodeFirmware = [bool] $AuthorizeRNodeFirmware
            $data.RNodeUsbSerial = $RNodeUsbSerial
            $data.RNodeFirmwareVersion = $RNodeFirmwareVersion
            $data.RNodeFlasher = $RNodeFlasher
        }
        $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot "Pester\ProcessIntegration\$($suite.File).Tests.ps1") -Data $data
    }
    $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\ProcessIntegration\SharedRuntime.Tests.ps1') -Data @{
        Application = $resolved
        Python = $Python
        Upstream = $Upstream
    }
    if ($GitHosting) {
        $presentationProject = Join-Path $PSScriptRoot 'Fixtures\RngitPresentationBackend\RngitPresentationBackend.csproj'
        & dotnet build $presentationProject -c Release --nologo -v quiet
        if ($LASTEXITCODE -ne 0) { throw 'Presentation subprocess fixture build failed.' }
        $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\ProcessIntegration\RngitHosting.Tests.ps1') -Data @{
            Application = $resolved
            Python = $Python
            Upstream = $Upstream
        }
        $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\ProcessIntegration\Rngcs.Tests.ps1') -Data @{
            Application = $resolved
            Python = $Python
            Upstream = $Upstream
        }
        $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\ProcessIntegration\MediaTemplates.Tests.ps1')
    }
    if ($GitRemote) {
        $containers += New-PesterContainer -Path (Join-Path $PSScriptRoot 'Pester\ProcessIntegration\GitRemote.Tests.ps1') -Data @{
            Application = $resolved
            Python = (Resolve-Path -LiteralPath $Python).Path
            Upstream = (Resolve-Path -LiteralPath $Upstream).Path
        }
    }
}
$configuration = New-PesterConfiguration
$configuration.Run.Container = $containers
$configuration.Run.PassThru = $true
$configuration.Output.Verbosity = 'Detailed'
$result = Invoke-Pester -Configuration $configuration
if ($result.FailedCount -gt 0 -or $result.Result -ne 'Passed' -or $result.PassedCount -eq 0) { exit 1 }
