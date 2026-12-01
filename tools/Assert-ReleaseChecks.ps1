#Requires -Version 7.3

<#
.SYNOPSIS
Requires successful main-branch CI for a release commit.
.DESCRIPTION
Checks the latest Build and Static analysis runs for the exact commit, then
requires the automatic Test run produced by that Build to have succeeded.
Missing, unfinished, failed or mismatched evidence blocks publication.
.PARAMETER Commit
Full SHA of the commit being released.
.PARAMETER Repository
GitHub owner and repository, defaulting to GITHUB_REPOSITORY.
.EXAMPLE
.\Assert-ReleaseChecks.ps1 -Commit (git rev-parse HEAD)
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [ValidatePattern('^[0-9a-f]{40}$')] [string] $Commit,
    [string] $Repository = $env:GITHUB_REPOSITORY
)

$ErrorActionPreference = 'Stop'
if ($Repository -cnotmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') {
    throw 'Expected an explicit owner/repository.'
}

function Get-WorkflowRuns([string] $Workflow) {
    $endpoint = "repos/$Repository/actions/workflows/$Workflow/runs?branch=main&head_sha=$Commit&per_page=100"
    $json = & gh api $endpoint
    if ($LASTEXITCODE -ne 0) { throw "GitHub API request failed: $endpoint" }
    $result = $json | ConvertFrom-Json
    if ($null -eq $result.total_count -or $result.total_count -gt 100 -or $null -eq $result.workflow_runs) {
        throw "Incomplete workflow inventory for $Workflow."
    }
    return @($result.workflow_runs)
}

function Test-TrustedRun($Run, [string] $Path, [string[]] $Events) {
    return $Run.repository.full_name -ceq $Repository -and
        $Run.head_repository.full_name -ceq $Repository -and
        $Run.path -ceq ".github/workflows/$Path" -and
        $Run.head_branch -ceq 'main' -and $Run.head_sha -ceq $Commit -and
        $Run.event -cin $Events -and [string]$Run.id -cmatch '^[1-9][0-9]*$'
}

function Assert-Success($Run, [string] $Name) {
    if (!$Run) { throw "No trusted $Name run exists for $Commit." }
    if ($Run.status -cne 'completed' -or $Run.conclusion -cne 'success') {
        throw "$Name run $($Run.id) is $($Run.status) / $($Run.conclusion), not successful."
    }
    Write-Host "$Name run $($Run.id) passed for $Commit."
}

$build = @(Get-WorkflowRuns 'build.yml' | Where-Object {
    Test-TrustedRun $_ 'build.yml' @('push', 'workflow_dispatch')
} | Sort-Object { [long]$_.id } -Descending | Select-Object -First 1)
Assert-Success $build[0] 'Build'

$analysis = @(Get-WorkflowRuns 'codeql.yml' | Where-Object {
    Test-TrustedRun $_ 'codeql.yml' @('push', 'workflow_dispatch')
} | Sort-Object { [long]$_.id } -Descending | Select-Object -First 1)
Assert-Success $analysis[0] 'Static analysis'

$testTitle = "Test / Build / $Commit / $($build[0].id)"
$test = @(Get-WorkflowRuns 'test.yml' | Where-Object {
    (Test-TrustedRun $_ 'test.yml' @('workflow_run')) -and $_.display_title -ceq $testTitle
} | Sort-Object { [long]$_.id } -Descending | Select-Object -First 1)
Assert-Success $test[0] 'automatic Test'

$buildCompleted = [DateTimeOffset]::MinValue
$testCreated = [DateTimeOffset]::MinValue
if (![DateTimeOffset]::TryParse([string]$build[0].updated_at, [ref]$buildCompleted) -or
    ![DateTimeOffset]::TryParse([string]$test[0].created_at, [ref]$testCreated) -or
    $testCreated -lt $buildCompleted) {
    throw 'Test must have been created after the latest Build attempt completed.'
}

if ($env:GITHUB_STEP_SUMMARY) {
    "Release CI: Build [$($build[0].id)]($($build[0].html_url)), Test [$($test[0].id)]($($test[0].html_url)), Static analysis [$($analysis[0].id)]($($analysis[0].html_url)); exact commit ``$Commit``." |
        Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY
}
