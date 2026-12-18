#Requires -Version 7.0

<#
.SYNOPSIS
Renders the bounded Compatibility claims report as Markdown.
.DESCRIPTION
Reads the canonical catalog and read-only Pester discovery, then validates
optional per-candidate Compatibility JSON against discovery and a separate
publisher metadata document before rendering individual outcomes. It performs
no network calls and never infers aggregate claim results.

Publisher metadata schema (also in ClaimsPublisherMetadata.schema.json):
{
  "schemaVersion": 2,
  "repository": "owner/repository",
  "testCommit": "<40 lowercase hex commit>",
  "referencePin": "<40 lowercase hex RNS reference>",
  "testRunId": 123456,
  "testRunAttempt": 2,
  "candidates": {
    "Linux": {
      "reportSha256": "<64 lowercase hex>",
      "results": {
        "T001": {
          "jobId": 789012,
          "attempt": 1,
          "jobName": "Reference retrieval (linux-x64)",
          "evidenceUrl": "https://github.com/owner/repository/actions/runs/123456/job/789012"
        }
      }
    }
  }
}
Candidate keys are Upstream, Linux, macOS, and Windows. Each result maps to its
actual producer job and attempt; T001 must map to Reference retrieval and other
native tests to Compatibility. Each candidate report is tied to its SHA-256.
When the producing job exposes a uniquely identified executed test step, optional
stepNumber and the corresponding #step:<number>:1 URL target its first log line.
This identifies the step, not the individual Pester case.
Omit a candidate entry when no report is available. Unmapped results remain
visible but unlinked; NotRun results are shown as not run and never linked.

.PARAMETER PublisherMetadata
Validated publisher-produced metadata JSON. The renderer verifies its shape,
commit/reference pins, exact job URL, candidate name, and report hash.
.PARAMETER UpstreamReport
Individual Upstream Compatibility JSON array.
.PARAMETER LinuxReport
Individual Linux Compatibility JSON array.
.PARAMETER MacOSReport
Individual macOS Compatibility JSON array.
.PARAMETER WindowsReport
Individual Windows Compatibility JSON array.
.PARAMETER OutputPath
Optional destination for the rendered Markdown. If omitted, writes content to
the pipeline. Use docs/Claims.md when running the publisher.
.PARAMETER Catalog
Canonical catalog override, primarily for controlled validation.
.PARAMETER SourceRoot
Checkout of the exact tested source commit, used for catalog/discovery and
commit-pinned test file locations. Defaults to the repository checkout.
.PARAMETER SourceProvenanceUnavailable
Disclose that candidate reports could not be validated because the source
provenance artifact was absent. Candidate metadata must be empty.
.PARAMETER NotInBuild
Native candidates (Linux, macOS, Windows) whose platform the source Build
intentionally did not produce, such as macOS outside the weekly Build. They
render as 'Not run (not in Build)' and must have no report or metadata.
.EXAMPLE
pwsh -NoProfile -File tests/Compatibility/New-ClaimsDocument.ps1 `
  -PublisherMetadata artifacts/claims-publisher.json `
  -UpstreamReport artifacts/upstream.json -LinuxReport artifacts/linux.json `
  -MacOSReport artifacts/macos.json -WindowsReport artifacts/windows.json `
  -OutputPath docs/Claims.md
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $PublisherMetadata,
    [string] $UpstreamReport,
    [string] $LinuxReport,
    [string] $MacOSReport,
    [string] $WindowsReport,
    [string] $OutputPath,
    [string] $Catalog,
    [string] $SourceRoot = (Join-Path $PSScriptRoot '..\..'),
    [switch] $SourceProvenanceUnavailable,
    [ValidateSet('Linux', 'macOS', 'Windows')] [string[]] $NotInBuild = @()
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Assert-ExactFields {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Value,
        [Parameter(Mandatory)] [string[]] $Expected,
        [Parameter(Mandatory)] [string] $Context
    )
    $actual = @($Value.Keys | ForEach-Object { [string] $_ } | Sort-Object -CaseSensitive)
    $expectedSorted = @($Expected | Sort-Object -CaseSensitive)
    if (($actual -join "`n") -cne ($expectedSorted -join "`n")) {
        throw "$Context has missing or unknown fields."
    }
}

function Read-JsonObject {
    param([Parameter(Mandatory)] [string] $Path, [Parameter(Mandatory)] [string] $Context)
    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) { throw "$Context does not exist: $Path" }
    try { Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable -NoEnumerate -ErrorAction Stop }
    catch { throw "$Context is not valid JSON: $($_.Exception.Message)" }
}

function ConvertTo-MarkdownText {
    param([AllowEmptyString()] [string] $Value)
    $text = $Value.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;')
    $text = $text.Replace('\', '\\').Replace('`', '\`').Replace('*', '\*').Replace('_', '\_')
    $text = $text.Replace('{', '\{').Replace('}', '\}').Replace('[', '\[').Replace(']', '\]')
    $text = $text.Replace('(', '\(').Replace(')', '\)').Replace('#', '\#').Replace('+', '\+')
    $text = $text.Replace('-', '\-').Replace('!', '\!').Replace('|', '&#124;')
    return ($text -replace '[\r\n]+', ' ')
}

function Read-CandidateReport {
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Candidate,
        [Parameter(Mandatory)] [string] $ReferencePin,
        [Parameter(Mandatory)] [hashtable] $DiscoveredById,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Evidence
    )
    if (!$Evidence.Contains($Candidate)) {
        throw "A report for $Candidate was supplied without publisher evidence metadata."
    }
    $file = Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($file.PSIsContainer) { throw "$Candidate report must be a file." }
    $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($hash -cne $Evidence[$Candidate].reportSha256) {
        throw "SHA-256 mismatch for the $Candidate report."
    }
    $rows = Read-JsonObject -Path $file.FullName -Context "$Candidate report"
    if ($rows -isnot [array] -or $rows.Count -eq 0) {
        throw "$Candidate report must be a nonempty JSON array."
    }
    $byId = @{}
    foreach ($row in $rows) {
        if ($row -isnot [System.Collections.IDictionary]) { throw "Malformed test record in $Candidate report." }
        Assert-ExactFields $row @('Id', 'ClaimId', 'Name', 'Result', 'File', 'Line', 'Revision') "$Candidate test record"
        if ($row.Id -isnot [string] -or $row.Id -cnotmatch '^T[0-9]{3,}$' -or
            !$DiscoveredById.ContainsKey($row.Id)) {
            throw "Unknown or invalid test ID in $Candidate report."
        }
        if ($byId.ContainsKey($row.Id)) { throw "Duplicate test ID $($row.Id) in $Candidate report." }
        $definition = $DiscoveredById[$row.Id]
        foreach ($field in 'ClaimId', 'Name', 'File', 'Line') {
            if ($field -eq 'Line') {
                if (($row.Line -isnot [long] -and $row.Line -isnot [int]) -or $row.Line -lt 1) {
                    throw "Invalid Line for $($row.Id) in $Candidate report."
                }
            }
            elseif ($row[$field] -isnot [string]) {
                throw "Invalid $field for $($row.Id) in $Candidate report."
            }
            $discoveredValue = $definition.PSObject.Properties[$field].Value
            if ([string]$row[$field] -cne [string]$discoveredValue) {
                throw "Inconsistent $field for $($row.Id) in $Candidate report."
            }
        }
        if ($row.Result -isnot [string] -or $row.Result -cnotin @('Passed', 'Failed', 'Skipped', 'NotRun', 'Inconclusive')) {
            throw "Invalid result for $($row.Id) in $Candidate report."
        }
        if ($row.Revision -isnot [string] -or $row.Revision -cne $ReferencePin) {
            throw "Reference pin mismatch for $($row.Id) in $Candidate report."
        }
        $byId[$row.Id] = $row
    }
    if ($byId.Count -ne $DiscoveredById.Count) {
        throw "$Candidate report does not contain exactly the read-only discovered test IDs."
    }
    return $byId
}

function Assert-PublisherMetadata {
    param([Parameter(Mandatory)] [string] $Path, [Parameter(Mandatory)] [string] $ExpectedPin)
    $metadata = Read-JsonObject -Path $Path -Context 'Publisher metadata'
    if ($metadata -isnot [System.Collections.IDictionary]) { throw 'Publisher metadata must be a JSON object.' }
    Assert-ExactFields $metadata @('schemaVersion', 'repository', 'testCommit', 'referencePin', 'testRunId', 'testRunAttempt', 'candidates') 'Publisher metadata'
    if (($metadata.schemaVersion -isnot [long] -and $metadata.schemaVersion -isnot [int]) -or
        $metadata.schemaVersion -ne 2) {
        throw 'Unsupported publisher metadata schemaVersion.'
    }
    if ($metadata.repository -isnot [string] -or $metadata.repository -cnotmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') {
        throw 'Publisher repository must be owner/repository.'
    }
    if (@($metadata.repository.Split('/') | Where-Object { $_ -in '.', '..' }).Count) {
        throw 'Publisher repository contains an invalid path segment.'
    }
    foreach ($field in 'testCommit', 'referencePin') {
        if ($metadata[$field] -isnot [string] -or $metadata[$field] -cnotmatch '^[0-9a-f]{40}$') {
            throw "Publisher $field must be an exact lowercase 40-character SHA."
        }
    }
    if ($metadata.referencePin -cne $ExpectedPin) { throw 'Publisher referencePin does not match the canonical pin.' }
    foreach ($field in 'testRunId', 'testRunAttempt') {
        if (($metadata[$field] -isnot [long] -and $metadata[$field] -isnot [int]) -or $metadata[$field] -lt 1) {
            throw "Publisher $field must be a positive integer."
        }
    }
    if ($metadata.candidates -isnot [System.Collections.IDictionary]) { throw 'Publisher candidates must be an object.' }
    $validCandidates = @('Upstream', 'Linux', 'macOS', 'Windows')
    foreach ($candidate in $metadata.candidates.Keys) {
        if ($candidate -cnotin $validCandidates) { throw "Unknown candidate in publisher metadata: $candidate" }
        $entry = $metadata.candidates[$candidate]
        if ($entry -isnot [System.Collections.IDictionary]) { throw "Evidence for $candidate must be an object." }
        Assert-ExactFields $entry @('reportSha256', 'results') "$candidate evidence"
        if ($entry.reportSha256 -isnot [string] -or $entry.reportSha256 -cnotmatch '^[0-9a-f]{64}$') {
            throw "$candidate reportSha256 must be a lowercase SHA-256."
        }
        if ($entry.results -isnot [System.Collections.IDictionary]) {
            throw "$candidate results must be an object keyed by stable test ID."
        }
        foreach ($testId in $entry.results.Keys) {
            if ($testId -cnotmatch '^T[0-9]{3,}$') { throw "Invalid result evidence test ID for $candidate." }
            $resultEvidence = $entry.results[$testId]
            if ($resultEvidence -isnot [System.Collections.IDictionary]) {
                throw "Evidence for $candidate $testId must be an object."
            }
            $fields = @('jobId', 'attempt', 'jobName', 'evidenceUrl')
            if ($resultEvidence.Contains('stepNumber')) { $fields += 'stepNumber' }
            Assert-ExactFields $resultEvidence $fields "$candidate $testId evidence"
            foreach ($field in 'jobId', 'attempt') {
                if (($resultEvidence[$field] -isnot [long] -and $resultEvidence[$field] -isnot [int]) -or
                    $resultEvidence[$field] -lt 1) {
                    throw "$candidate $testId $field must be a positive integer."
                }
            }
            if ($resultEvidence.attempt -gt $metadata.testRunAttempt) {
                throw "$candidate $testId evidence attempt exceeds the Test run attempt."
            }
            $expectedJob = if ($candidate -eq 'Upstream') { 'Compatibility / Upstream' }
                elseif ($testId -ceq 'T001') {
                    "Reference retrieval ($(switch ($candidate) {
                        Linux { 'linux-x64' }; macOS { 'osx-arm64' }; Windows { 'win-x64' }
                    }))"
                }
                else {
                    "Compatibility ($(switch ($candidate) {
                        Linux { 'linux-x64' }; macOS { 'osx-arm64' }; Windows { 'win-x64' }
                    }))"
                }
            if ($resultEvidence.jobName -isnot [string] -or $resultEvidence.jobName -cne $expectedJob) {
                throw "$candidate $testId is mapped to the wrong producing job."
            }
            $uri = $null
            if ($resultEvidence.evidenceUrl -isnot [string] -or
                ![Uri]::TryCreate($resultEvidence.evidenceUrl, [UriKind]::Absolute, [ref]$uri) -or
                $uri.Scheme -cne 'https' -or $uri.Host -cne 'github.com' -or !$uri.IsDefaultPort -or
                $uri.UserInfo -or $uri.Query) {
                throw "$candidate $testId evidenceUrl must be an exact GitHub Actions job or step URL."
            }
            $pathPattern = '^/' + [regex]::Escape($metadata.repository) + '/actions/runs/' +
                [regex]::Escape([string]$metadata.testRunId) + '/job/' +
                [regex]::Escape([string]$resultEvidence.jobId) + '/?$'
            if ($uri.AbsolutePath -cnotmatch $pathPattern) {
                throw "$candidate $testId evidenceUrl does not identify its declared Test run and job."
            }
            if ($resultEvidence.Contains('stepNumber')) {
                $step = $resultEvidence.stepNumber
                if (($step -isnot [int] -and $step -isnot [long]) -or $step -lt 1 -or
                    $uri.Fragment -cne "#step:${step}:1") {
                    throw "$candidate $testId evidenceUrl does not identify its declared step."
                }
            }
            elseif ($uri.Fragment) { throw "$candidate $testId evidenceUrl has an undeclared step." }
        }
    }
    return $metadata
}

$SourceRoot = [IO.Path]::GetFullPath($SourceRoot)
$compatibilityRoot = Join-Path $SourceRoot 'tests\Compatibility'
. (Join-Path $compatibilityRoot 'Support\Reference.ps1')
. (Join-Path $compatibilityRoot 'Support\Catalog.ps1')

$canonicalPin = Get-CompatibilityReferenceRevision
$metadata = Assert-PublisherMetadata -Path $PublisherMetadata -ExpectedPin $canonicalPin
if ($SourceProvenanceUnavailable -and $metadata.candidates.Count) {
    throw 'Unavailable source provenance cannot support candidate reports.'
}
if (@($NotInBuild | Sort-Object -Unique -CaseSensitive).Count -ne $NotInBuild.Count) { throw 'NotInBuild candidates must be unique.' }
if ($SourceProvenanceUnavailable -and $NotInBuild.Count) {
    throw 'Unavailable source provenance cannot establish which platforms the Build omitted.'
}
$suppliedNativeReports = @{ Linux = $LinuxReport; macOS = $MacOSReport; Windows = $WindowsReport }
foreach ($candidate in $NotInBuild) {
    if ($candidate -cnotin $suppliedNativeReports.Keys) { throw "Unknown NotInBuild candidate: $candidate" }
    if ($metadata.candidates.Contains($candidate) -or $suppliedNativeReports[$candidate]) {
        throw "$candidate is not in the source Build and cannot have a report or evidence."
    }
}
$Catalog = if ($Catalog) { [IO.Path]::GetFullPath($Catalog) } else { Join-Path $compatibilityRoot 'catalog.json' }
$claims = @(Get-CompatibilityClaims -Path $Catalog)
$discoveryPath = Join-Path $compatibilityRoot 'Get-CompatibilityTests.ps1'
$discovered = @(& $discoveryPath -IncludeUncoveredClaims)
$claimById = @{}
foreach ($claim in $claims) { $claimById[$claim.id] = $claim }
$discoveredById = @{}
$testsByClaim = @{}
foreach ($item in $discovered) {
    if (!$item.TestId) { continue }
    if ($discoveredById.ContainsKey($item.TestId)) { throw "Duplicate discovered test ID: $($item.TestId)" }
    if (!$claimById.ContainsKey($item.ClaimId) -or $item.Claim -cne $claimById[$item.ClaimId].claim) {
        throw "Discovery disagrees with the canonical catalog for $($item.TestId)."
    }
    $catalogCitation = $claimById[$item.ClaimId].citation
    $citationUri = if ($catalogCitation.PSObject.Properties['uri']) { $catalogCitation.uri } else { $null }
    if ($item.Citation -cne "$($catalogCitation.path):$($catalogCitation.lines)" -or
        $item.CitationUri -cne $citationUri) {
        throw "Discovery citation disagrees with the canonical catalog for $($item.TestId)."
    }
    if ($item.File -isnot [string] -or $item.File -cnotmatch '^tests/Compatibility/Claims/[A-Za-z0-9_.-]+\.Tests\.ps1$' -or
        ($item.Line -isnot [int] -and $item.Line -isnot [long]) -or $item.Line -lt 1) {
        throw "Invalid discovered source location for $($item.TestId)."
    }
    $discoveredById[$item.TestId] = $item
    if (!$testsByClaim.ContainsKey($item.ClaimId)) { $testsByClaim[$item.ClaimId] = [System.Collections.Generic.List[object]]::new() }
    $testsByClaim[$item.ClaimId].Add($item)
}

$reportPaths = [ordered]@{
    Upstream = $UpstreamReport
    Linux = $LinuxReport
    macOS = $MacOSReport
    Windows = $WindowsReport
}
$candidateReports = @{}
foreach ($candidate in $reportPaths.Keys) {
    if ($reportPaths[$candidate]) {
        $candidateReports[$candidate] = Read-CandidateReport -Path $reportPaths[$candidate] `
            -Candidate $candidate -ReferencePin $canonicalPin -DiscoveredById $discoveredById `
            -Evidence $metadata.candidates
        $reportedTests = $candidateReports[$candidate]
        foreach ($testId in $metadata.candidates[$candidate].results.Keys) {
            if (!$reportedTests.ContainsKey($testId)) {
                throw "$candidate evidence references a test missing from its report: $testId."
            }
            if ($reportedTests[$testId].Result -ceq 'NotRun') {
                throw "$candidate NotRun result $testId cannot have job evidence."
            }
        }
    }
    elseif ($metadata.candidates.Contains($candidate)) {
        throw "Publisher metadata declares a $candidate report, but no report was supplied."
    }
}

$sourceBase = "https://github.com/$($metadata.repository)/blob/$($metadata.testCommit)"
$lines = [System.Collections.Generic.List[string]]::new()
$lines.Add('# Compatibility claims')
$lines.Add('')
$lines.Add("Tested commit: ``$($metadata.testCommit)``")
$lines.Add('')
$lines.Add("Pinned reference: ``$canonicalPin``")
$lines.Add('')
$testRunUrl = "https://github.com/$($metadata.repository)/actions/runs/$($metadata.testRunId)"
$lines.Add("Test run: [``$($metadata.testRunId)``](<$testRunUrl>) (attempt ``$($metadata.testRunAttempt)``)")
$lines.Add('')
$lines.Add("<!-- claims-publisher run=$($metadata.testRunId) attempt=$($metadata.testRunAttempt) commit=$($metadata.testCommit) -->")
$lines.Add('')
if ($SourceProvenanceUnavailable) {
    $lines.Add('**Snapshot status:** source-provenance artifact unavailable; no candidate reports could be validated.')
    $lines.Add('')
}
if ($NotInBuild.Count) {
    $lines.Add("**Snapshot status:** the source Build did not include $($NotInBuild -join ', '); macOS builds only weekly, on include_macos dispatch and in releases, so those results are not run rather than unavailable.")
    $lines.Add('')
}
$lines.Add('Each result is an individual Pester case outcome. No claim-level pass is inferred from its tests.')
$lines.Add('Links open the producing test step when identified, otherwise the job; they do not pinpoint individual case lines. Unlinked outcomes lack attributable job evidence.')
$lines.Add('')
$lines.Add('A passing C001/T001 result demonstrates seeded incremental retrieval from a locally run pinned upstream rngit server only; it does not demonstrate full hosting/push, a fresh clone, public-network retrieval, or publisher authentication.')
$lines.Add('')
$provenanceGroups = [ordered]@{}
foreach ($claim in $claims | Sort-Object { $_.id } -CaseSensitive) {
    $claimText = ConvertTo-MarkdownText $claim.claim
    $lines.Add("## $(ConvertTo-MarkdownText $claim.id): $claimText")
    $lines.Add('')
    $citationText = "$(ConvertTo-MarkdownText $claim.citation.path):$(ConvertTo-MarkdownText $claim.citation.lines)"
    $citationUri = if ($claim.citation.PSObject.Properties['uri']) { $claim.citation.uri } else { $null }
    if ($null -ne $citationUri) {
        $parsedCitation = $null
        if ($citationUri -isnot [string] -or ![Uri]::TryCreate($citationUri, [UriKind]::Absolute, [ref]$parsedCitation) -or
            $parsedCitation.Scheme -cne 'https' -or $citationUri -match '[\s<>]') {
            throw "Invalid verified citation URI for $($claim.id)."
        }
        $citationText = "[$citationText](<$citationUri>)"
    }
    $lines.Add("Citation: $citationText")
    $lines.Add('')
    if (!$testsByClaim.ContainsKey($claim.id)) {
        $lines.Add('**Uncovered:** no Compatibility test is currently mapped to this claim.')
        $lines.Add('')
        continue
    }
    $lines.Add('| Test | Behavior | Upstream | Linux | macOS | Windows |')
    $lines.Add('| --- | --- | --- | --- | --- | --- |')
    foreach ($test in $testsByClaim[$claim.id] | Sort-Object { $_.TestId } -CaseSensitive) {
        $file = $test.File
        $testUrl = "$sourceBase/$file#L$($test.Line)"
        $testLink = "[$(ConvertTo-MarkdownText $test.TestId)](<$testUrl>)"
        $resultCells = foreach ($candidate in @('Upstream', 'Linux', 'macOS', 'Windows')) {
            if ($candidate -cin $NotInBuild) {
                'Not run (not in Build)'
                continue
            }
            if (!$candidateReports.ContainsKey($candidate)) {
                'Unavailable'
                continue
            }
            $record = $candidateReports[$candidate][$test.TestId]
            $resultText = ConvertTo-MarkdownText $record.Result
            if ($record.Result -ceq 'NotRun') {
                'Not run'
                continue
            }
            $candidateEvidence = $metadata.candidates[$candidate]
            if (!$candidateEvidence.results.Contains($test.TestId)) {
                $resultText
                continue
            }
            $evidence = $candidateEvidence.results[$test.TestId]
            $key = "$($evidence.jobId):$($evidence.attempt)"
            if (!$provenanceGroups.Contains($key)) {
                $provenanceGroups[$key] = $evidence
            }
            "[$resultText](<$($evidence.evidenceUrl)>)"
        }
        $behavior = ConvertTo-MarkdownText $test.Name
        $lines.Add("| $testLink | $behavior | $($resultCells -join ' | ') |")
    }
    $lines.Add('')
}
if ($provenanceGroups.Count) {
    $lines.Add('## Result provenance')
    $lines.Add('')
    foreach ($evidence in $provenanceGroups.Values) {
        $jobUrl = "https://github.com/$($metadata.repository)/actions/runs/$($metadata.testRunId)/job/$($evidence.jobId)"
        $lines.Add("- [$(ConvertTo-MarkdownText $evidence.jobName)](<$jobUrl>) — run $($metadata.testRunId), attempt $($evidence.attempt)")
    }
    $lines.Add('')
}

$document = ($lines -join "`n") + "`n"
if ($OutputPath) {
    Set-Content -LiteralPath $OutputPath -Value $document -Encoding utf8
}
else {
    Write-Output -NoEnumerate $document
}
