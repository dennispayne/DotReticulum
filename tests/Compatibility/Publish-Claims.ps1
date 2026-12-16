#Requires -Version 7.0

<#
.SYNOPSIS
Publishes the latest trusted automatic main Test as docs/Claims.md.
.DESCRIPTION
Validates the completed Test event, source-provenance artifact, exact Build,
report-group source attempt, candidate reports, producer jobs and job attempts.
Only JSON/report metadata is read from downloaded artifacts; no artifact is
executed. Publication is serialized by claims.yml and uses a bounded,
non-force Git ref update with current-run and branch-head revalidation.
.PARAMETER EventPath
workflow_run event payload. Defaults to GITHUB_EVENT_PATH.
.PARAMETER Repository
Expected owner/repository. Defaults to GITHUB_REPOSITORY.
.PARAMETER SourceRoot
Exact tested-source checkout used for catalog/discovery and test links. Required
for publication after source-provenance preflight.
.PARAMETER ResolveSourceCommit
Validates source provenance and the exact Build, then emits the ancestry-checked
source SHA for the workflow's exact tested-source checkout.
.PARAMETER Workspace
Owned directory for downloaded JSON and rendered Markdown.
.EXAMPLE
.\Publish-Claims.ps1 -EventPath $env:GITHUB_EVENT_PATH -SourceRoot tested-source
#>
[CmdletBinding()]
param(
    [string] $EventPath = $env:GITHUB_EVENT_PATH,
    [string] $Repository = $env:GITHUB_REPOSITORY,
    [string] $SourceRoot,
    [switch] $ResolveSourceCommit,
    [string] $Workspace = 'TestResults/claims-publisher'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Support\ClaimsPublisher.ps1')

function Invoke-ClaimsApi {
    param([Parameter(Mandatory)] [string] $Endpoint, [object] $Body, [string] $Method = 'GET')
    try {
        if ($null -eq $Body) { $json = & gh api $Endpoint 2>&1 }
        else {
            $inputJson = $Body | ConvertTo-Json -Depth 20 -Compress
            $json = $inputJson | & gh api $Endpoint --method $Method --input - 2>&1
        }
        $exitCode = $LASTEXITCODE
    }
    catch {
        $json = $_.Exception.Message
        $exitCode = $LASTEXITCODE
    }
    if ($exitCode -ne 0) {
        $details = ($json | Out-String).Trim()
        throw "GitHub API request failed: $Endpoint $details"
    }
    try { return ($json | ConvertFrom-Json -AsHashtable -ErrorAction Stop) }
    catch { throw "GitHub API returned malformed JSON: $Endpoint" }
}

function Get-ClaimsTestRuns {
    param([Parameter(Mandatory)] [string] $Repo)
    $runs = [System.Collections.Generic.List[object]]::new()
    for ($page = 1; $page -le 10; $page++) {
        $response = Invoke-ClaimsApi "repos/$Repo/actions/workflows/test.yml/runs?branch=main&status=completed&per_page=100&page=$page"
        if ($response.workflow_runs -isnot [array]) { throw 'Test workflow runs response is malformed.' }
        foreach ($run in $response.workflow_runs) { $runs.Add($run) }
        if ($response.workflow_runs.Count -lt 100) { return @($runs) }
    }
    throw 'Test run history exceeded the bounded 1,000-run scan.'
}

function Get-ClaimsRunBuildProducer {
    param([Parameter(Mandatory)] [System.Collections.IDictionary] $Run)
    $identity = Get-ClaimsTestSourceIdentity -Run $Run
    $build = Invoke-ClaimsApi "repos/$Repository/actions/runs/$($identity.BuildRunId)"
    $trust = Get-ClaimsBuildProducerTrust -BuildRun $build -Repository $Repository `
        -BuildRunId $identity.BuildRunId -TestCommit $identity.TestCommit
    return [pscustomobject]@{
        Identity = $identity
        BuildRun = $build
        Trust = $trust
    }
}

function Get-ClaimsAttemptJobs {
    param([Parameter(Mandatory)] [long] $RunId, [Parameter(Mandatory)] [int] $Attempts)
    if ($Attempts -gt 20) { throw 'Test run has too many attempts for bounded provenance validation.' }
    $jobs = [System.Collections.Generic.List[object]]::new()
    for ($attemptNumber = 1; $attemptNumber -le $Attempts; $attemptNumber++) {
        $response = Invoke-ClaimsApi "repos/$Repository/actions/runs/$RunId/attempts/$attemptNumber/jobs?per_page=100"
        if ($response.jobs -isnot [array] -or $response.total_count -gt 100 -or
            $response.jobs.Count -ne $response.total_count) {
            throw "Attempt $attemptNumber job inventory is incomplete or exceeds the bounded scan."
        }
        foreach ($job in $response.jobs) {
            if ($job -isnot [System.Collections.IDictionary]) { throw 'GitHub job record is malformed.' }
            $job.attempt = $attemptNumber
            $jobs.Add($job)
        }
    }
    return @(Get-ClaimsOriginalAttemptJobs -Jobs @($jobs))
}

function Get-ClaimsArtifacts {
    param(
        [Parameter(Mandatory)] [long] $RunId,
        [Parameter(Mandatory)] [string] $RunHeadSha
    )
    $response = Invoke-ClaimsApi "repos/$Repository/actions/runs/$RunId/artifacts?per_page=100"
    if ($response.artifacts -isnot [array] -or $response.total_count -gt 100 -or
        $response.artifacts.Count -ne $response.total_count) {
        throw 'Test artifact inventory is incomplete or exceeds the bounded scan.'
    }
    foreach ($artifact in $response.artifacts) {
        $null = Assert-ClaimsArtifactRun -Artifact $artifact -RunId $RunId -RunHeadSha $RunHeadSha
    }
    return @($response.artifacts)
}

function Get-ClaimsArtifact {
    param([Parameter(Mandatory)] [object[]] $Inventory, [Parameter(Mandatory)] [string] $Name)
    $matches = @($Inventory | Where-Object { $_.name -ceq $Name -and !$_.expired })
    if ($matches.Count -gt 1) { throw "Multiple unexpired artifacts have the exact name $Name." }
    if (!$matches.Count) { return $null }
    return $matches[0]
}

function Get-ClaimsArtifactJob {
    param(
        [Parameter(Mandatory)] [object] $Artifact,
        [Parameter(Mandatory)] [object[]] $Jobs,
        [Parameter(Mandatory)] [string] $JobName,
        [Parameter(Mandatory)] [int] $ReportAttempt,
        [Parameter(Mandatory)] [object[]] $ValidatedSourceJobs
    )
    $matches = @(
        foreach ($job in $Jobs) {
            if ($job.name -cne $JobName) { continue }
            try { $group = Get-ClaimsReportAttempt -SourceJobs $ValidatedSourceJobs -ConsumerAttempt $job.attempt }
            catch {
                if ($_.Exception.Message -like 'No successful source job precedes workflow attempt*') { continue }
                throw
            }
            if ($group -eq $ReportAttempt -and (Test-ClaimsArtifactProducedByJob -Artifact $Artifact -Job $job)) {
                $job
            }
        }
    )
    if ($matches.Count -gt 1) { throw "Artifact $($Artifact.name) matches multiple attempts of '$JobName'." }
    if (!$matches.Count) { return $null }
    return $matches[0]
}

function Get-ClaimsLatestArtifactProducer {
    param(
        [Parameter(Mandatory)] [object[]] $Inventory,
        [Parameter(Mandatory)] [object[]] $Jobs,
        [Parameter(Mandatory)] [string] $Prefix,
        [Parameter(Mandatory)] [string] $JobName,
        [Parameter(Mandatory)] [object[]] $ValidatedSourceJobs
    )
    $pairs = [System.Collections.Generic.List[object]]::new()
    $matchingArtifacts = @($Inventory | Where-Object {
        !$_.expired -and $_.name -match ('^' + [regex]::Escape($Prefix) + '-[1-9][0-9]*$')
    })
    $duplicates = @($matchingArtifacts | Group-Object name | Where-Object Count -GT 1)
    if ($duplicates.Count) { throw "Duplicate artifact names for $Prefix." }
    foreach ($artifact in $matchingArtifacts) {
        $reportAttempt = [int]($artifact.name -replace ('^' + [regex]::Escape($Prefix) + '-'), '')
        if ($reportAttempt -notin @($ValidatedSourceJobs | ForEach-Object { [int]$_.attempt })) {
            throw "Artifact $($artifact.name) has no validated source-provenance attempt."
        }
        $job = Get-ClaimsArtifactJob -Artifact $artifact -Jobs $Jobs -JobName $JobName `
            -ReportAttempt $reportAttempt -ValidatedSourceJobs $ValidatedSourceJobs
        if ($null -eq $job) { throw "Cannot validate the producing attempt for artifact $($artifact.name)." }
        $pairs.Add([pscustomobject]@{ Artifact = $artifact; Job = $job; ReportAttempt = $reportAttempt })
    }
    if (!$pairs.Count) { return $null }
    return ($pairs | Sort-Object `
        @{ Expression = { [int]$_.Job.attempt }; Descending = $true },
        @{ Expression = { [DateTimeOffset]::Parse([string]$_.Artifact.created_at) }; Descending = $true } |
        Select-Object -First 1)
}

function Receive-ClaimsArtifact {
    param(
        [Parameter(Mandatory)] [object] $Artifact,
        [Parameter(Mandatory)] [string] $Destination,
        [long] $MaximumBytes = 32MB
    )
    $size = [long]$Artifact.size_in_bytes
    if ($size -le 0 -or $size -gt $MaximumBytes) { throw "Artifact $($Artifact.name) is empty or exceeds its size bound." }
    $Destination = New-ClaimsArtifactDirectory -WorkspaceRoot $script:ClaimsWorkspacePath `
        -Destination $Destination
    $null = & gh run download ([long]$Artifact.workflow_run.id) --repo $Repository `
        --name $Artifact.name --dir $Destination
    if ($LASTEXITCODE -ne 0) { throw "Could not download exact Test artifact $($Artifact.name)." }
    $entries = @(Get-ChildItem -LiteralPath $Destination -Recurse -Force)
    if (@($entries | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }).Count) {
        throw "Downloaded artifact $($Artifact.name) contains a reparse point."
    }
    $rootPath = [IO.Path]::GetFullPath($Destination).TrimEnd([IO.Path]::DirectorySeparatorChar) +
        [IO.Path]::DirectorySeparatorChar
    $pathComparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    foreach ($entry in $entries) {
        if (![IO.Path]::GetFullPath($entry.FullName).StartsWith(
            $rootPath, $pathComparison)) {
            throw "Downloaded artifact $($Artifact.name) escaped its owned directory."
        }
    }
    $files = @($entries | Where-Object { !$_.PSIsContainer })
    if (!$files.Count -or @($files | Where-Object Length -GT $MaximumBytes).Count) {
        throw "Downloaded artifact $($Artifact.name) is empty or contains an oversized file."
    }
    return $Destination
}

function Get-ClaimsValidatedReferenceBundles {
    param(
        [Parameter(Mandatory)] [object[]] $Inventory,
        [Parameter(Mandatory)] [object[]] $Jobs,
        [Parameter(Mandatory)] [object[]] $ValidatedSourceJobs,
        [Parameter(Mandatory)] [string] $Directory,
        [Parameter(Mandatory)] [string] $ReferencePin,
        [Parameter(Mandatory)] [string] $ReferenceTree
    )
    $validated = @{}
    foreach ($artifact in $Inventory | Where-Object { !$_.expired -and $_.name -match '^reference-source-[1-9][0-9]*$' }) {
        $reportAttempt = [int]($artifact.name -replace '^reference-source-', '')
        if ($reportAttempt -notin @($ValidatedSourceJobs | ForEach-Object { [int]$_.attempt })) {
            throw "Reference bundle artifact $($artifact.name) has no validated source-provenance attempt."
        }
        $job = Get-ClaimsArtifactJob -Artifact $artifact -Jobs $Jobs `
            -JobName 'Reference retrieval (linux-x64)' -ReportAttempt $reportAttempt `
            -ValidatedSourceJobs $ValidatedSourceJobs
        if (!$job) { throw "Cannot validate the Linux retrieval attempt for $($artifact.name)." }
        $download = Receive-ClaimsArtifact $artifact (Join-Path $Directory "reference-$reportAttempt") 256MB
        $bundle = Get-ClaimsArtifactFile $download 'reference.bundle' 256MB
        $provenancePath = Get-ClaimsArtifactFile $download 'reference-provenance.json'
        if (!$bundle -or !$provenancePath) { throw "$($artifact.name) is missing its bundle or provenance JSON." }
        $provenance = Get-Content -LiteralPath $provenancePath -Raw | ConvertFrom-Json -AsHashtable
        # Canonical source is provisioned from the GitHub comparison mirror; reject claimed hosted-node contact.
        if ($provenance.pin -cne $ReferencePin -or $provenance.pinTree -cne $ReferenceTree -or
            $provenance.source -cne 'github-mirror' -or
            $provenance.hostedNodeContacted -isnot [bool] -or $provenance.hostedNodeContacted -or
            $provenance.publisherAuthenticated -isnot [bool] -or $provenance.publisherAuthenticated -or
            $provenance.bundleSha256 -isnot [string] -or
            $provenance.bundleSha256 -cne (Get-FileHash -LiteralPath $bundle -Algorithm SHA256).Hash) {
            throw "Canonical reference bundle provenance failed validation for group $reportAttempt."
        }
        $validated[$reportAttempt] = $true
    }
    return $validated
}

function Get-ClaimsArtifactFile {
    param(
        [Parameter(Mandatory)] [string] $Directory,
        [Parameter(Mandatory)] [string] $Name,
        [long] $MaximumBytes = 10MB
    )
    $matches = @(Get-ChildItem -LiteralPath $Directory -Recurse -File | Where-Object Name -CEQ $Name)
    if ($matches.Count -gt 1) { throw "Artifact contains multiple $Name files." }
    if (!$matches.Count) { return $null }
    if ($matches[0].Length -gt $MaximumBytes) { throw "Artifact file $Name exceeds its size bound." }
    return $matches[0].FullName
}

function Read-ClaimsJsonArray {
    param([Parameter(Mandatory)] [string] $Path, [Parameter(Mandatory)] [string] $Context)
    try { $rows = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable -NoEnumerate -ErrorAction Stop }
    catch { throw "$Context is malformed JSON." }
    if ($rows -isnot [array] -or !$rows.Count) { throw "$Context must be a nonempty JSON array." }
    return ,$rows
}

function Get-ClaimsJobById {
    param([Parameter(Mandatory)] [object[]] $Jobs, [Parameter(Mandatory)] [long] $JobId)
    $matches = @($Jobs | Where-Object { [long]$_.id -eq $JobId })
    if ($matches.Count -ne 1) { throw "Expected one exact source job ID $JobId." }
    return $matches[0]
}

function Test-ClaimsRowsEqual {
    param([Parameter(Mandatory)] [System.Collections.IDictionary] $Left,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Right)
    foreach ($field in 'Id', 'ClaimId', 'Name', 'Result', 'File', 'Line', 'Revision') {
        if ([string]$Left[$field] -cne [string]$Right[$field]) { return $false }
    }
    return $true
}

function Get-ClaimsCandidateData {
    param(
        [Parameter(Mandatory)] [string] $Candidate,
        [AllowNull()] [AllowEmptyString()] [string] $Rid,
        [Parameter(Mandatory)] [object[]] $Inventory,
        [Parameter(Mandatory)] [object[]] $Jobs,
        [Parameter(Mandatory)] [object[]] $ValidatedSourceJobs,
        [Parameter(Mandatory)] [hashtable] $ValidatedBundles,
        [Parameter(Mandatory)] [string] $Directory
    )
    $candidateJobName = if ($Candidate -ceq 'Upstream') { 'Compatibility / Upstream' } else { "Compatibility ($Rid)" }
    $candidatePrefix = if ($Candidate -ceq 'Upstream') { 'compatibility-upstream' } else { "compatibility-$Rid" }
    $producer = Get-ClaimsLatestArtifactProducer -Inventory $Inventory -Jobs $Jobs `
        -Prefix $candidatePrefix -JobName $candidateJobName -ValidatedSourceJobs $ValidatedSourceJobs
    $reportPath = $null
    $reportJob = $null
    $reportAttempt = $null
    $reportEntryName = if ($Candidate -ceq 'Upstream') { 'upstream.json' } else { 'compatibility.json' }
    $remainingRows = @{}
    if ($null -ne $producer) {
        $download = Receive-ClaimsArtifact $producer.Artifact (Join-Path $Directory "$Candidate-report")
        $reportPath = Get-ClaimsArtifactFile $download $reportEntryName
        if (!$reportPath) { throw "$($producer.Artifact.name) has no $reportEntryName." }
        $reportJob = $producer.Job
        $reportAttempt = $producer.ReportAttempt
        if ($Candidate -ne 'Upstream') {
            $remainingFile = Get-ClaimsArtifactFile $download 'remaining-stage.json'
            if ($remainingFile) {
                $remainingReport = Read-ClaimsJsonArray $remainingFile "$Candidate remaining-stage report"
                foreach ($row in $remainingReport) {
                    if ($remainingRows.ContainsKey($row.Id)) { throw "Duplicate $($row.Id) in remaining-stage report." }
                    $remainingRows[$row.Id] = $row
                }
            }
        }
    }

    $retrievalRows = @{}
    $retrievalJob = $null
    if ($Candidate -ne 'Upstream') {
        $retrievalPrefix = "retrieval-$Rid"
        $retrievalProducer = if ($null -ne $producer) {
            $retrievalArtifact = Get-ClaimsArtifact $Inventory "$retrievalPrefix-$reportAttempt"
            if ($null -ne $retrievalArtifact) {
                $job = Get-ClaimsArtifactJob -Artifact $retrievalArtifact -Jobs $Jobs `
                    -JobName "Reference retrieval ($Rid)" -ReportAttempt $reportAttempt `
                    -ValidatedSourceJobs $ValidatedSourceJobs
                if (!$job) { throw "Cannot validate the retrieval attempt for $($retrievalArtifact.name)." }
                [pscustomobject]@{ Artifact = $retrievalArtifact; Job = $job }
            }
        }
        else {
            Get-ClaimsLatestArtifactProducer -Inventory $Inventory -Jobs $Jobs `
                -Prefix $retrievalPrefix -JobName "Reference retrieval ($Rid)" -ValidatedSourceJobs $ValidatedSourceJobs
        }
        if ($null -ne $retrievalProducer) {
            $retrievalArtifact = $retrievalProducer.Artifact
            $retrievalJob = $retrievalProducer.Job
            $retrievalDirectory = Receive-ClaimsArtifact $retrievalArtifact `
                (Join-Path $Directory "$Candidate-retrieval")
            $retrievalReport = Get-ClaimsArtifactFile $retrievalDirectory 'compatibility.json'
            if (!$retrievalReport) { throw "$($retrievalArtifact.name) has no compatibility.json." }
            $retrievalReportRows = Read-ClaimsJsonArray $retrievalReport "$Candidate retrieval report"
            foreach ($row in $retrievalReportRows) {
                if ($row -isnot [System.Collections.IDictionary] -or $row.Id -isnot [string] -or
                    $row.Id -cnotmatch '^T[0-9]{3,}$' -or $retrievalRows.ContainsKey($row.Id)) {
                    throw 'Malformed or duplicate test ID in retrieval report.'
                }
                if ($row.Id -cne 'T001' -and $row.Result -cne 'NotRun') {
                    throw "Retrieval report unexpectedly executed $($row.Id)."
                }
                $retrievalRows[$row.Id] = $row
            }
            if (!$retrievalRows.ContainsKey('T001')) { throw 'Retrieval report is missing T001.' }
            if (!$reportPath) { $reportPath = $retrievalReport }
        }
    }
    if (!$reportPath) { return $null }

    $rows = Read-ClaimsJsonArray $reportPath "$Candidate report"
    $byId = @{}
    foreach ($row in $rows) {
        if ($row -isnot [System.Collections.IDictionary] -or
            $row.Id -isnot [string] -or $byId.ContainsKey($row.Id)) {
            throw "$Candidate report has malformed or duplicate test IDs."
        }
        $byId[$row.Id] = $row
    }
    $resultEvidence = [ordered]@{}
    if ($Candidate -ceq 'Upstream') {
        foreach ($row in $rows) {
            if ($row.Result -ceq 'NotRun' -or !$ValidatedBundles.ContainsKey($reportAttempt)) { continue }
            $resultEvidence[$row.Id] = New-ClaimsResultEvidence -Candidate $Candidate `
                -ReportRow $row -Job $reportJob -Repository $Repository -RunId $testRunId
        }
    }
    else {
        if ($remainingRows.Count) {
            foreach ($row in $rows | Where-Object { $_.Id -cne 'T001' }) {
                if (!$remainingRows.ContainsKey($row.Id)) {
                    throw "Remaining-stage report is missing $($row.Id)."
                }
                if (!(Test-ClaimsRowsEqual $row $remainingRows[$row.Id])) {
                    throw "Combined $Candidate report disagrees with remaining-stage result $($row.Id)."
                }
            }
        }
        $retrievalPrecededCompatibility = $retrievalJob -and $reportJob -and
            ([DateTimeOffset]::Parse([string]$retrievalJob.completed_at) -le
                [DateTimeOffset]::Parse([string]$reportJob.started_at))
        if ($retrievalPrecededCompatibility -and $retrievalRows.ContainsKey('T001') -and
            $byId.ContainsKey('T001') -and !(Test-ClaimsRowsEqual $byId['T001'] $retrievalRows['T001'])) {
            throw "$Candidate combined report T001 disagrees with the retrieval report consumed by its Compatibility job."
        }
        if ($retrievalJob -and $retrievalRows.ContainsKey('T001') -and
            $byId.ContainsKey('T001') -and $byId['T001'].Result -cne 'NotRun' -and
            (!$reportJob -or $retrievalPrecededCompatibility) -and
            (Test-ClaimsRowsEqual $byId['T001'] $retrievalRows['T001'])) {
            $resultEvidence.T001 = New-ClaimsResultEvidence -Candidate $Candidate `
                -ReportRow $byId['T001'] -Job $retrievalJob -Repository $Repository -RunId $testRunId
        }
        if ($reportJob) {
            foreach ($row in $rows) {
                if ($row.Id -ceq 'T001' -or $row.Result -ceq 'NotRun' -or
                    !$remainingRows.ContainsKey($row.Id) -or !$ValidatedBundles.ContainsKey($reportAttempt)) { continue }
                if (!(Test-ClaimsRowsEqual $row $remainingRows[$row.Id])) { continue }
                $resultEvidence[$row.Id] = New-ClaimsResultEvidence -Candidate $Candidate `
                    -ReportRow $row -Job $reportJob -Repository $Repository -RunId $testRunId
            }
        }
    }
    $destination = Join-Path $Directory "$Candidate.json"
    Copy-Item -LiteralPath $reportPath -Destination $destination -Force
    return [pscustomobject]@{
        ReportPath = $destination
        ReportSha256 = (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash.ToLowerInvariant()
        Results = $resultEvidence
    }
}

function Get-ClaimsCurrentMarker {
    param([Parameter(Mandatory)] [string] $MainCommit)
    try {
        $document = Invoke-ClaimsApi "repos/$Repository/contents/docs/Claims.md?ref=$MainCommit"
    }
    catch {
        if ($_.Exception.Message -match '(?i)HTTP 404|Not Found') { return $null }
        throw
    }
    if ($document.type -cne 'file' -or $document.encoding -cne 'base64') {
        throw 'Existing docs/Claims.md is not a normal GitHub file.'
    }
    $text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($document.content))
    $matches = [regex]::Matches($text, '(?m)^<!-- claims-publisher run=(?<run>[1-9][0-9]*) attempt=(?<attempt>[1-9][0-9]*) commit=(?<commit>[0-9a-f]{40}) -->$')
    if ($matches.Count -ne 1) { throw 'Existing docs/Claims.md has no unique validated publisher marker.' }
    return @{
        runId = [long]$matches[0].Groups['run'].Value
        attempt = [int]$matches[0].Groups['attempt'].Value
        commit = $matches[0].Groups['commit'].Value
    }
}

function Get-ClaimsCurrentState {
    param([Parameter(Mandatory)] [long] $TargetRunId)
    $currentRun = Invoke-ClaimsApi "repos/$Repository/actions/runs/$TargetRunId"
    if ($currentRun.path -cne '.github/workflows/test.yml' -or
        $currentRun.event -cne 'workflow_run' -or $currentRun.status -cne 'completed' -or
        $currentRun.head_branch -cne 'main' -or $currentRun.repository.full_name -cne $Repository -or
        $currentRun.head_repository.full_name -cne $Repository) {
        throw 'Current publication target is not a completed same-repository main Test run.'
    }
    $producer = Get-ClaimsRunBuildProducer -Run $currentRun
    if ($producer.Trust -ceq 'Untrusted') {
        throw 'Current Test run was triggered by an untrusted PR, fork or non-main Build.'
    }
    $latestRuns = Get-ClaimsTestRuns $Repository
    $latest = Get-ClaimsLatestTrustedTestRun -CurrentRun $currentRun -LatestRuns $latestRuns `
        -Repository $Repository -ResolveProducer { param($run) Get-ClaimsRunBuildProducer -Run $run }
    $reference = Invoke-ClaimsApi "repos/$Repository/git/ref/heads/main"
    $mainCommit = [string]$reference.object.sha
    $commitData = Invoke-ClaimsApi "repos/$Repository/git/commits/$mainCommit"
    if ($commitData.sha -cne $mainCommit -or !$commitData.tree.sha) {
        throw 'Current main commit or tree response is malformed.'
    }
    $comparison = Invoke-ClaimsApi "repos/$Repository/compare/$($producer.Identity.TestCommit)...$mainCommit"
    $null = Assert-ClaimsSourceAncestry $comparison.status
    $marker = Get-ClaimsCurrentMarker $mainCommit
    $sourceComparison = $null
    if ($marker) {
        if ($marker.commit -ceq $producer.Identity.TestCommit) {
            $sourceComparison = 'identical'
        }
        else {
            $sourceRelation = Invoke-ClaimsApi "repos/$Repository/compare/$($marker.commit)...$($producer.Identity.TestCommit)"
            $sourceComparison = [string]$sourceRelation.status
            if ($sourceComparison -cnotin @('ahead', 'behind', 'identical')) {
                throw 'Existing Claims source comparison is malformed or diverged.'
            }
        }
    }
    return @{
        LatestRun = $latest
        CurrentMarker = $marker
        SourceComparison = $sourceComparison
        MainSha = $mainCommit
        MainTree = [string]$commitData.tree.sha
    }
}

function Invoke-ClaimsPublicationUpdate {
    param([System.Collections.IDictionary] $State, [string] $Content)
    $fresh = Get-ClaimsCurrentState ([long]$testRunId)
    if ([string]$fresh.LatestRun.id -cne [string]$testRunId -or
        [string]$fresh.LatestRun.run_attempt -cne [string]$testRunAttempt) { return 'Conflict' }
    if ($fresh.MainSha -cne $State.MainSha) { return 'Conflict' }
    if ($fresh.CurrentMarker -and
        (Get-ClaimsPublicationDisposition -TargetRun $targetRun -LatestRun $fresh.LatestRun `
            -CurrentMarker $fresh.CurrentMarker -SourceComparison $fresh.SourceComparison) -ne 'Publish') { return 'Conflict' }
    $blob = Invoke-ClaimsApi "repos/$Repository/git/blobs" @{
        content = $Content
        encoding = 'utf-8'
    } 'POST'
    $tree = Invoke-ClaimsApi "repos/$Repository/git/trees" @{
        base_tree = $State.MainTree
        tree = @(@{ path = 'docs/Claims.md'; mode = '100644'; type = 'blob'; sha = $blob.sha })
    } 'POST'
    $commit = Invoke-ClaimsApi "repos/$Repository/git/commits" @{
        message = "Publish Compatibility claims for Test $testRunId attempt $testRunAttempt"
        tree = $tree.sha
        parents = @($State.MainSha)
    } 'POST'
    $fresh = Get-ClaimsCurrentState ([long]$testRunId)
    if ([string]$fresh.LatestRun.id -cne [string]$testRunId -or
        [string]$fresh.LatestRun.run_attempt -cne [string]$testRunAttempt -or
        $fresh.MainSha -cne $State.MainSha) { return 'Conflict' }
    if ((Get-ClaimsPublicationDisposition -TargetRun $targetRun -LatestRun $fresh.LatestRun `
        -CurrentMarker $fresh.CurrentMarker -SourceComparison $fresh.SourceComparison) -ne 'Publish') { return 'Conflict' }
    try {
        $null = Invoke-ClaimsApi "repos/$Repository/git/refs/heads/main" @{
            sha = $commit.sha
            force = $false
        } 'PATCH'
    }
    catch {
        if ($_.Exception.Message -match '(?i)HTTP (409|422)|non-fast-forward|reference update failed') {
            return 'Conflict'
        }
        throw
    }
    return 'Published'
}

if ($Repository -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { throw 'Repository must be owner/repository.' }
if (!$ResolveSourceCommit -and [string]::IsNullOrWhiteSpace($SourceRoot)) {
    throw 'SourceRoot is required when publishing Claims.md.'
}
if (!$env:GH_TOKEN) { throw 'GH_TOKEN is required for trusted GitHub API validation and publication.' }
$event = Get-Content -LiteralPath $EventPath -Raw | ConvertFrom-Json -AsHashtable
if ($event.workflow_run -isnot [System.Collections.IDictionary]) { throw 'Expected a workflow_run event.' }
$eventRun = $event.workflow_run
$testRunId = [long]$eventRun.id
$testRunAttempt = [int]$eventRun.run_attempt
$testRun = Invoke-ClaimsApi "repos/$Repository/actions/runs/$testRunId"
$latestRuns = Get-ClaimsTestRuns $Repository
$testIdentity = Assert-ClaimsAutomaticTestRun -Run $testRun -EventRun $eventRun `
    -Repository $Repository

$workspacePath = New-ClaimsWorkspace -Path $Workspace
$script:ClaimsWorkspacePath = $workspacePath

$jobs = @(Get-ClaimsAttemptJobs -RunId $testRunId -Attempts $testRunAttempt)
$sourceJobs = @($jobs | Where-Object name -CEQ 'Select exact Build')
$sourceArtifactInventory = Get-ClaimsSourceArtifactInventory -FetchInventory {
    Get-ClaimsArtifacts -RunId $testRunId -RunHeadSha $testRun.head_sha
}
$artifacts = $sourceArtifactInventory.Inventory
$testProducer = Get-ClaimsRunBuildProducer -Run $testRun
if ($testProducer.Identity.TestCommit -cne $testIdentity.TestCommit -or
    $testProducer.Identity.BuildRunId -ne $testIdentity.BuildRunId) {
    throw 'Test run title producer identity changed during validation.'
}
if ($testProducer.Trust -ceq 'Untrusted') {
    throw 'Test run was triggered by a PR, fork or non-main Build; it cannot publish claims.'
}
$latestTrustedRun = Get-ClaimsLatestTrustedTestRun -CurrentRun $testRun -LatestRuns $latestRuns `
    -Repository $Repository -ResolveProducer { param($run) Get-ClaimsRunBuildProducer -Run $run }
if ([string]$latestTrustedRun.id -cne [string]$testRunId -or
    [string]$latestTrustedRun.run_attempt -cne [string]$testRunAttempt) {
    Write-Host "Claims publication skipped: newer trusted Test run $($latestTrustedRun.id) exists."
    if ($ResolveSourceCommit -and $env:GITHUB_OUTPUT) {
        'source-verified=stale' | Add-Content -LiteralPath $env:GITHUB_OUTPUT
    }
    elseif ($ResolveSourceCommit) {
        Write-Output 'source-verified=stale'
    }
    exit 0
}
$sourceDisposition = Resolve-ClaimsSourceEvidenceDisposition `
    -SourceInventory $sourceArtifactInventory -BuildTrust $testProducer.Trust
$testCommit = $testIdentity.TestCommit
$buildRun = $testProducer.BuildRun
$mainRef = Invoke-ClaimsApi "repos/$Repository/git/ref/heads/main"
$mainCommit = [string]$mainRef.object.sha
$ancestry = Invoke-ClaimsApi "repos/$Repository/compare/$testCommit...$mainCommit"
$null = Assert-ClaimsSourceAncestry $ancestry.status
$sourceFiles = @{}
$validatedSourceJobs = [System.Collections.Generic.List[object]]::new()
$buildRids = $null
$sourceArtifacts = $sourceArtifactInventory.Artifacts
foreach ($artifact in $sourceArtifacts) {
    $reportAttempt = [int]($artifact.name -replace '^source-provenance-', '')
    $sourceMatches = @($sourceJobs | Where-Object {
        [int]$_.attempt -eq $reportAttempt -and
        (Test-ClaimsArtifactProducedByJob -Artifact $artifact -Job $_)
    })
    if ($sourceMatches.Count -gt 1) { throw "Source provenance artifact $($artifact.name) matches multiple source jobs." }
    if (!$sourceMatches.Count) { throw "Cannot validate the producing source-job attempt for $($artifact.name)." }
    $sourceJob = $sourceMatches[0]
    $directory = Receive-ClaimsArtifact $artifact (Join-Path $workspacePath "source-$reportAttempt")
    $sourceJson = Get-ClaimsArtifactFile $directory 'source.json'
    if (!$sourceJson) { throw "$($artifact.name) contains no source.json." }
    $source = Get-Content -LiteralPath $sourceJson -Raw | ConvertFrom-Json -AsHashtable
    $provenance = Assert-ClaimsSourceProvenance -Source $source -TestRun $testRun `
        -SourceJob $sourceJob -Repository $Repository -TestCommit $testCommit
    if ($provenance.ReportAttempt -ne $reportAttempt) { throw 'Source artifact name and reportAttempt disagree.' }
    if ($provenance.BuildRunId -ne $testIdentity.BuildRunId) {
        throw 'Source-provenance Build run ID disagrees with the exact triggering Build in the Test title.'
    }
    $null = Assert-ClaimsBuildRun -BuildRun $buildRun -Repository $Repository `
        -BuildRunId $provenance.BuildRunId -TestCommit $provenance.TestCommit
    $previousOutput = $env:GITHUB_OUTPUT
    $previousSummary = $env:GITHUB_STEP_SUMMARY
    try {
        $env:GITHUB_OUTPUT = $null
        $env:GITHUB_STEP_SUMMARY = $null
        $resolvedBuild = & (Join-Path $PSScriptRoot '..\Resolve-TestBuild.ps1') `
            -RunId ([string]$provenance.BuildRunId) -Repository $Repository -EventPath '' -PassThru
    }
    finally {
        $env:GITHUB_OUTPUT = $previousOutput
        $env:GITHUB_STEP_SUMMARY = $previousSummary
    }
    if ($resolvedBuild.Commit -cne $provenance.TestCommit -or !$resolvedBuild.Attested) {
        throw 'Resolve-TestBuild did not validate the exact trusted source Build.'
    }
    if ($null -ne $buildRids -and ((@($buildRids) -join ',') -cne (@($resolvedBuild.Rids) -join ','))) {
        throw 'Selective Test attempts disagree on the source Build platforms.'
    }
    $buildRids = @($resolvedBuild.Rids)
    $validatedSourceJobs.Add($sourceJob)
    $sourceFiles[$reportAttempt] = $provenance
}
if ($sourceDisposition -cne 'Unavailable' -and !$validatedSourceJobs.Count) {
    throw 'No exact same-run source-provenance artifact can validate the Test source Build.'
}
$distinctSources = @($sourceFiles.Values | Group-Object { "$($_.BuildRunId):$($_.TestCommit)" })
if ($sourceDisposition -cne 'Unavailable' -and $distinctSources.Count -ne 1) {
    throw 'Selective Test attempts disagree on their validated source Build or commit.'
}
$sourceCommit = if ($sourceDisposition -ceq 'Unavailable') { $testCommit } else { [string]$sourceFiles.Values[0].TestCommit }
if ($sourceCommit -cne $testCommit) {
    throw 'Test title, source-provenance and verified Build source commits disagree.'
}
if ($ResolveSourceCommit) {
    if ($env:GITHUB_OUTPUT) {
        'source-verified=true' | Add-Content -LiteralPath $env:GITHUB_OUTPUT
        "test-commit=$sourceCommit" | Add-Content -LiteralPath $env:GITHUB_OUTPUT
    }
    else {
        Write-Output "test-commit=$sourceCommit"
    }
    exit 0
}
$SourceRoot = [IO.Path]::GetFullPath($SourceRoot)
$checkoutSha = (& git -C $SourceRoot rev-parse --verify HEAD 2>&1 | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $checkoutSha -cne $sourceCommit) {
    throw 'SourceRoot is not the exact verified source-provenance/Build checkout.'
}
$pinSource = Join-Path ([IO.Path]::GetFullPath($SourceRoot)) 'tests\Interop\reference_environment.py'
$pinMatch = [regex]::Match((Get-Content -LiteralPath $pinSource -Raw), '(?m)^PINNED_RNS_SHA\s*=\s*"([0-9a-f]{40})"')
if (!$pinMatch.Success) { throw 'Tested source checkout has no canonical RNS reference pin.' }
$referencePin = $pinMatch.Groups[1].Value
$treeMatch = [regex]::Match((Get-Content -LiteralPath $pinSource -Raw), '(?m)^PINNED_RNS_TREE\s*=\s*"([0-9a-f]{40})"')
if (!$treeMatch.Success) { throw 'Tested source checkout has no canonical RNS reference tree.' }
$referenceTree = $treeMatch.Groups[1].Value
$validatedBundles = @{}
if ($sourceDisposition -cne 'Unavailable') {
    $validatedBundles = Get-ClaimsValidatedReferenceBundles -Inventory $artifacts -Jobs $jobs `
        -ValidatedSourceJobs @($validatedSourceJobs) -Directory $workspacePath -ReferencePin $referencePin -ReferenceTree $referenceTree
}

$platforms = [ordered]@{
    Linux = @{ Rid = 'linux-x64'; Retrieval = 'Reference retrieval (linux-x64)' }
    macOS = @{ Rid = 'osx-arm64'; Retrieval = 'Reference retrieval (osx-arm64)' }
    Windows = @{ Rid = 'win-x64'; Retrieval = 'Reference retrieval (win-x64)' }
}
$candidateReportPaths = @{}
$candidateMetadata = [ordered]@{}
$notInBuild = [System.Collections.Generic.List[string]]::new()
foreach ($candidate in $(if ($sourceDisposition -cne 'Unavailable') { @('Upstream', 'Linux', 'macOS', 'Windows') })) {
    $rid = if ($platforms.Contains($candidate)) { $platforms[$candidate].Rid } else { $null }
    if ($rid -and $rid -cnotin $buildRids) {
        # The source Build intentionally omitted this platform (macOS builds weekly); show it as
        # not run rather than unavailable, and reject any evidence claiming otherwise.
        if (@($artifacts | Where-Object { $_.name -clike "compatibility-$rid-*" -or $_.name -clike "retrieval-$rid-*" }).Count) {
            throw "Test has $candidate evidence although its source Build did not include $rid."
        }
        $notInBuild.Add($candidate)
        continue
    }
    $candidateData = Get-ClaimsCandidateData -Candidate $candidate -Rid $rid `
        -Inventory $artifacts -Jobs $jobs -ValidatedSourceJobs @($validatedSourceJobs) `
        -ValidatedBundles $validatedBundles -Directory $workspacePath
    if ($null -eq $candidateData) { continue }
    $candidateReportPaths[$candidate] = $candidateData.ReportPath
    $candidateMetadata[$candidate] = [ordered]@{
        reportSha256 = $candidateData.ReportSha256
        results = $candidateData.Results
    }
}

$metadata = [ordered]@{
    schemaVersion = 2
    repository = $Repository
    testCommit = $testCommit
    referencePin = $referencePin
    testRunId = $testRunId
    testRunAttempt = $testRunAttempt
    candidates = $candidateMetadata
}
$metadataPath = Join-Path $workspacePath 'publisher-metadata.json'
$metadata | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $metadataPath -Encoding utf8
$documentPath = Join-Path $workspacePath 'Claims.md'
$renderParameters = @{
    PublisherMetadata = $metadataPath
    SourceRoot = [IO.Path]::GetFullPath($SourceRoot)
    OutputPath = $documentPath
}
if ($sourceDisposition -ceq 'Unavailable') { $renderParameters.SourceProvenanceUnavailable = $true }
if ($notInBuild.Count) { $renderParameters.NotInBuild = [string[]]$notInBuild }
foreach ($candidate in $candidateReportPaths.Keys) {
    $parameterName = switch ($candidate) {
        Upstream { 'UpstreamReport' }
        Linux { 'LinuxReport' }
        macOS { 'MacOSReport' }
        Windows { 'WindowsReport' }
    }
    $renderParameters[$parameterName] = $candidateReportPaths[$candidate]
}
& (Join-Path $PSScriptRoot 'New-ClaimsDocument.ps1') @renderParameters
$markdown = Get-Content -LiteralPath $documentPath -Raw
$targetRun = @{ id = $testRunId; run_attempt = $testRunAttempt; evidenceVerified = $true }
$publication = Invoke-ClaimsBoundedPublication -TargetRun $targetRun `
    -ReadState { Get-ClaimsCurrentState -TargetRunId $testRunId } `
    -TryUpdate { param($state, $try) Invoke-ClaimsPublicationUpdate -State $state -Content $markdown } `
    -MaxAttempts 3
Write-Host "Claims publication disposition: $publication (Test $testRunId attempt $testRunAttempt; source $testCommit)."
if ($publication -eq 'Stale') { exit 0 }
