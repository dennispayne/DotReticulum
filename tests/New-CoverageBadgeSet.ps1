#Requires -Version 7.0

<#
.SYNOPSIS
Creates the per-platform coverage badge set and its provenance from one Test.
.DESCRIPTION
Reads build-platforms.json from a consolidated Test summary artifact to learn
which platforms the source Build produced. Each included platform must have a
merged coverage report and receives a freshly generated badge. A platform the
Build intentionally omitted (macOS outside the weekly Build) keeps its existing
badge and the provenance of the Test that actually produced it; when no prior
evidence exists it receives an explicit "not run" badge with no provenance.
Coverage is never fabricated for an omitted platform. A summary without
build-platforms.json predates selective platforms and must contain all three.
Malformed, duplicate or contradictory inputs fail.
.PARAMETER CoverageDirectory
Downloaded consolidated test-summary artifact directory.
.PARAMETER OutputDirectory
Destination for <rid>.json badges that changed and source.json.
.PARAMETER RunId
Producing Test run ID.
.PARAMETER Attempt
Producing Test run attempt.
.PARAMETER Commit
Tested source commit.
.PARAMETER Url
Producing Test run URL.
.PARAMETER PreviousSource
Optional previously published source.json.
.EXAMPLE
.\New-CoverageBadgeSet.ps1 -CoverageDirectory artifacts/coverage -OutputDirectory artifacts/badges -RunId 84 -Attempt 1 -Commit $sha -Url $url -PreviousSource previous-source.json
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $CoverageDirectory,
    [Parameter(Mandatory)] [string] $OutputDirectory,
    [Parameter(Mandatory)] [long] $RunId,
    [Parameter(Mandatory)] [int] $Attempt,
    [Parameter(Mandatory)] [ValidatePattern('^[0-9a-f]{40}$')] [string] $Commit,
    [Parameter(Mandatory)] [string] $Url,
    [string] $PreviousSource
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$platforms = [ordered]@{ 'linux-x64' = 'Linux'; 'osx-arm64' = 'macOS'; 'win-x64' = 'Windows' }

$platformsPath = Join-Path $CoverageDirectory 'build-platforms.json'
if (Test-Path -LiteralPath $platformsPath) {
    $declared = Get-Content -LiteralPath $platformsPath -Raw | ConvertFrom-Json -AsHashtable
    if ($declared -isnot [System.Collections.IDictionary] -or @($declared.Keys).Count -ne 1 -or !$declared.Contains('rids') -or
        @($declared.rids | Where-Object { $_ -isnot [string] -or !$platforms.Contains($_) }).Count) {
        throw 'build-platforms.json must contain only known platform RIDs.'
    }
    $rids = @($declared.rids)
    if (@($rids | Sort-Object -Unique -CaseSensitive).Count -ne $rids.Count) { throw 'build-platforms.json contains duplicate RIDs.' }
    if ('linux-x64' -cnotin $rids -or 'win-x64' -cnotin $rids) { throw 'Every Build must include linux-x64 and win-x64.' }
}
else {
    $rids = @($platforms.Keys)
}

$previousPlatforms = @{}
if ($PreviousSource) {
    $previous = Get-Content -LiteralPath $PreviousSource -Raw | ConvertFrom-Json -AsHashtable
    if ($previous -isnot [System.Collections.IDictionary]) { throw 'Previous badge source must be an object.' }
    if ($previous.Contains('platforms')) {
        if ($previous.platforms -isnot [System.Collections.IDictionary]) { throw 'Previous badge platforms must be an object.' }
        foreach ($rid in $previous.platforms.Keys) {
            if (!$platforms.Contains($rid)) { throw "Unknown platform in previous badge source: $rid" }
            $previousPlatforms[$rid] = $previous.platforms[$rid]
        }
    }
    elseif ($previous.Contains('runId')) {
        # Legacy provenance: every platform badge came from the single recorded Test.
        foreach ($rid in $platforms.Keys) {
            $previousPlatforms[$rid] = [ordered]@{
                runId = $previous.runId; attempt = $previous.attempt; commit = $previous.commit; url = $previous.url
            }
        }
    }
}

$null = New-Item -ItemType Directory -Force -Path $OutputDirectory
$current = [ordered]@{ runId = $RunId; attempt = $Attempt; commit = $Commit; url = $Url }
$provenance = [ordered]@{}
foreach ($rid in $platforms.Keys) {
    $report = Join-Path $CoverageDirectory "coverage-merged-$rid.json"
    $badge = Join-Path $OutputDirectory "$rid.json"
    $label = "$($platforms[$rid]) line coverage"
    if ($rid -cin $rids) {
        & (Join-Path $PSScriptRoot 'New-CoverageBadge.ps1') -Report $report -Output $badge -Label $label
        $provenance[$rid] = [ordered]@{ runId = $RunId; attempt = $Attempt; commit = $Commit; url = $Url }
        continue
    }
    if (Test-Path -LiteralPath $report) { throw "Coverage report for $rid, which the source Build did not include." }
    if ($previousPlatforms.Contains($rid) -and $null -ne $previousPlatforms[$rid]) {
        # Keep the most recent actual evidence and its producing Test; write no new badge.
        $provenance[$rid] = $previousPlatforms[$rid]
        continue
    }
    [ordered]@{
        schemaVersion = 1
        label = $label
        message = 'not run'
        color = 'lightgrey'
        cacheSeconds = 300
    } | ConvertTo-Json | Set-Content -LiteralPath $badge -Encoding utf8
    $provenance[$rid] = $null
}

$current.platforms = $provenance
$current | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $OutputDirectory 'source.json') -Encoding utf8
