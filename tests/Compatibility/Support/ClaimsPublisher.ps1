function Assert-ClaimsAutomaticTestRun {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Run,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $EventRun,
        [Parameter(Mandatory)] [string] $Repository
    )
    $required = @('id', 'run_attempt', 'path', 'event', 'status', 'conclusion', 'head_branch',
        'head_sha', 'display_title', 'repository', 'head_repository', 'created_at')
    foreach ($field in $required) {
        if (!$Run.Contains($field)) { throw "Test run is missing $field." }
    }
    if ($Run.head_sha -isnot [string] -or $Run.head_sha -cnotmatch '^[0-9a-f]{40}$' -or
        $EventRun.head_sha -isnot [string] -or $EventRun.head_sha -cne $Run.head_sha) {
        throw 'Workflow event does not identify the API-validated Test run head SHA.'
    }
    if ([string]$Run.id -cne [string]$EventRun.id -or
        [string]$Run.run_attempt -cne [string]$EventRun.run_attempt -or
        [string]$Run.head_sha -cne [string]$EventRun.head_sha) {
        throw 'Workflow event does not identify the current Test run attempt.'
    }
    if ($Run.path -cne '.github/workflows/test.yml' -or $Run.event -cne 'workflow_run' -or
        $Run.status -cne 'completed' -or [string]::IsNullOrWhiteSpace($Run.conclusion) -or
        $Run.head_branch -cne 'main' -or $Run.repository.full_name -cne $Repository -or
        $Run.head_repository.full_name -cne $Repository) {
        throw 'Claims publication requires a completed automatic main Test from this repository.'
    }
    return Get-ClaimsTestSourceIdentity -Run $Run
}

function Get-ClaimsTestSourceIdentity {
    param([Parameter(Mandatory)] [System.Collections.IDictionary] $Run)
    $match = [regex]::Match([string]$Run.display_title,
        '^Test / Build / (?<commit>[0-9a-f]{40}) / (?<buildRunId>[1-9][0-9]*)$')
    if (!$match.Success) {
        throw 'Test run title must contain the exact source SHA and triggering Build run ID; legacy titles are not trusted.'
    }
    return [pscustomobject]@{
        TestCommit = $match.Groups['commit'].Value
        BuildRunId = [long]$match.Groups['buildRunId'].Value
    }
}

function Get-ClaimsNewerTestRuns {
    param(
        [Parameter(Mandatory)] [object[]] $LatestRuns,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $CurrentRun,
        [Parameter(Mandatory)] [string] $Repository,
        [ValidateRange(1, 100)] [int] $MaximumCandidates = 20
    )
    $currentCreated = [DateTimeOffset]::Parse([string]$CurrentRun.created_at).ToUnixTimeMilliseconds()
    $currentId = [long]$CurrentRun.id
    $currentAttempt = [int]$CurrentRun.run_attempt
    $newer = @($LatestRuns | Where-Object {
        $_.path -ceq '.github/workflows/test.yml' -and $_.event -ceq 'workflow_run' -and
        $_.status -ceq 'completed' -and $_.head_branch -ceq 'main' -and
        $_.repository.full_name -ceq $Repository -and $_.head_repository.full_name -ceq $Repository -and
        $_.display_title -cnotmatch '^Test / Test request(?: / .*)?$' -and
        (
            [DateTimeOffset]::Parse([string]$_.created_at).ToUnixTimeMilliseconds() -gt $currentCreated -or
            ([DateTimeOffset]::Parse([string]$_.created_at).ToUnixTimeMilliseconds() -eq $currentCreated -and
                ([long]$_.id -gt $currentId -or
                    ([long]$_.id -eq $currentId -and [int]$_.run_attempt -gt $currentAttempt)))
        )
    } | Sort-Object `
        @{ Expression = { [DateTimeOffset]::Parse([string]$_.created_at).ToUnixTimeMilliseconds() }; Descending = $false },
        @{ Expression = { [long]$_.id }; Descending = $false },
        @{ Expression = { [int]$_.run_attempt }; Descending = $false })
    if ($newer.Count -gt $MaximumCandidates) {
        throw "More than $MaximumCandidates newer Test runs require source-producer validation."
    }
    return $newer
}

function Get-ClaimsLatestTrustedTestRun {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary] $CurrentRun,
        [Parameter(Mandatory)] [object[]] $LatestRuns,
        [Parameter(Mandatory)] [string] $Repository,
        [Parameter(Mandatory)] [scriptblock] $ResolveProducer
    )
    $newerRuns = Get-ClaimsNewerTestRuns -LatestRuns $LatestRuns `
        -CurrentRun $CurrentRun -Repository $Repository
    foreach ($candidate in $newerRuns | Sort-Object `
        @{ Expression = { [DateTimeOffset]::Parse([string]$_.created_at).ToUnixTimeMilliseconds() }; Descending = $true },
        @{ Expression = { [long]$_.id }; Descending = $true },
        @{ Expression = { [int]$_.run_attempt }; Descending = $true }) {
        $producer = & $ResolveProducer $candidate
        if ($producer.Trust -in @('TrustedSuccess', 'TrustedIncomplete')) {
            return $candidate
        }
    }
    return $CurrentRun
}

function Assert-ClaimsArtifactRun {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Artifact,
        [Parameter(Mandatory)] [long] $RunId,
        [Parameter(Mandatory)] [string] $RunHeadSha
    )
    $workflowRun = $Artifact.workflow_run
    if ($workflowRun -isnot [System.Collections.IDictionary] -or
        ($workflowRun.id -isnot [long] -and $workflowRun.id -isnot [int]) -or
        $workflowRun.id -ne $RunId -or $workflowRun.head_sha -cne $RunHeadSha -or
        $workflowRun.head_branch -cne 'main') {
        throw "Artifact $($Artifact.name) does not identify the exact Test workflow run."
    }
    return $true
}

function Resolve-ClaimsSourceArtifacts {
    param([Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Inventory)
    foreach ($artifact in $Inventory) {
        if ($artifact -isnot [System.Collections.IDictionary] -or
            $artifact.name -isnot [string] -or [string]::IsNullOrWhiteSpace($artifact.name)) {
            throw 'Test artifact inventory contains a malformed artifact record.'
        }
    }
    $all = @($Inventory | Where-Object { $_.name -imatch '^source-provenance(?:-|$)' })
    if (!$all.Count) {
        return [pscustomobject]@{ Disposition = 'Absent'; Artifacts = @() }
    }
    if (@($all | Where-Object { $_.name -cnotmatch '^source-provenance-[1-9][0-9]*$' }).Count) {
        throw 'Source-provenance artifact name is malformed.'
    }
    $duplicates = @($all | Group-Object name | Where-Object Count -GT 1)
    if ($duplicates.Count) {
        throw 'Multiple source-provenance artifacts have the same report group.'
    }
    $available = @($all | Where-Object { !$_.expired })
    if (!$available.Count) {
        throw 'Source-provenance artifacts exist but are expired; exact Build validation is unavailable.'
    }
    return [pscustomobject]@{ Disposition = 'Present'; Artifacts = $available }
}

function Get-ClaimsSourceArtifactInventory {
    param([Parameter(Mandatory)] [scriptblock] $FetchInventory)
    $inventory = @(& $FetchInventory)
    $resolved = Resolve-ClaimsSourceArtifacts -Inventory $inventory
    $resolved | Add-Member -NotePropertyName Inventory -NotePropertyValue $inventory
    return $resolved
}

function Resolve-ClaimsSourceEvidenceDisposition {
    param(
        [Parameter(Mandatory)] [object] $SourceInventory,
        [Parameter(Mandatory)] [ValidateSet('TrustedSuccess', 'TrustedIncomplete', 'Untrusted')] [string] $BuildTrust
    )
    if ($BuildTrust -ceq 'Untrusted') {
        throw 'The Test run triggering Build is not a trusted successful main Build.'
    }
    if ($SourceInventory.Disposition -ceq 'Absent') { return 'Unavailable' }
    if ($SourceInventory.Disposition -cne 'Present') {
        throw 'Source-provenance inventory has an unknown disposition.'
    }
    if ($BuildTrust -cne 'TrustedSuccess') {
        throw 'Candidate evidence requires a completed successful trusted main Build.'
    }
    return 'Validate'
}

function New-ClaimsWorkspace {
    param([Parameter(Mandatory)] [string] $Path)
    $fullPath = [IO.Path]::GetFullPath($Path)
    if (Test-Path -LiteralPath $fullPath) {
        throw "Claims workspace must be fresh; refusing to reuse existing path: $fullPath"
    }
    $null = New-Item -ItemType Directory -Path $fullPath -ErrorAction Stop
    return $fullPath
}

function New-ClaimsArtifactDirectory {
    param(
        [Parameter(Mandatory)] [string] $WorkspaceRoot,
        [Parameter(Mandatory)] [string] $Destination
    )
    $root = [IO.Path]::GetFullPath($WorkspaceRoot).TrimEnd([IO.Path]::DirectorySeparatorChar) +
        [IO.Path]::DirectorySeparatorChar
    $destinationPath = [IO.Path]::GetFullPath($Destination)
    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    if (!$destinationPath.StartsWith($root, $comparison)) {
        throw 'Artifact destination must be inside the owned claims workspace.'
    }
    if (Test-Path -LiteralPath $destinationPath) {
        throw "Artifact destination already exists; refusing to remove or reuse it: $destinationPath"
    }
    $null = New-Item -ItemType Directory -Path $destinationPath -ErrorAction Stop
    return $destinationPath
}

function Assert-ClaimsSourceProvenance {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Source,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $TestRun,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $SourceJob,
        [Parameter(Mandatory)] [string] $Repository,
        [AllowNull()] [string] $TestCommit
    )
    $expectedFields = @('schemaVersion', 'repository', 'testRunId', 'reportAttempt', 'buildRunId', 'testCommit')
    $actualFields = @($Source.Keys | ForEach-Object { [string]$_ } | Sort-Object -CaseSensitive)
    if (($actualFields -join "`n") -cne (($expectedFields | Sort-Object -CaseSensitive) -join "`n")) {
        throw 'Source provenance has missing or unknown fields.'
    }
    if (($Source.schemaVersion -isnot [long] -and $Source.schemaVersion -isnot [int]) -or
        $Source.schemaVersion -ne 1 -or $Source.repository -cne $Repository -or
        [string]$Source.testRunId -cne [string]$TestRun.id -or
        ($Source.reportAttempt -isnot [long] -and $Source.reportAttempt -isnot [int]) -or
        $Source.reportAttempt -lt 1 -or $Source.reportAttempt -ne $SourceJob.attempt -or
        ($Source.buildRunId -isnot [long] -and $Source.buildRunId -isnot [int]) -or
        $Source.buildRunId -lt 1 -or $Source.testCommit -isnot [string] -or
        $Source.testCommit -cnotmatch '^[0-9a-f]{40}$' -or
        ($TestCommit -and $Source.testCommit -cne $TestCommit)) {
        throw 'Source provenance disagrees with the exact Test run, source job attempt or tested commit.'
    }
    if ($SourceJob.name -cne 'Select exact Build' -or $SourceJob.conclusion -cne 'success') {
        throw 'Source provenance must be produced by the successful Select exact Build job.'
    }
    return [pscustomobject]@{
        Repository = $Repository
        TestRunId = [long]$Source.testRunId
        ReportAttempt = [int]$Source.reportAttempt
        BuildRunId = [long]$Source.buildRunId
        TestCommit = [string]$Source.testCommit
    }
}

function Assert-ClaimsBuildRun {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary] $BuildRun,
        [Parameter(Mandatory)] [string] $Repository,
        [Parameter(Mandatory)] [long] $BuildRunId,
        [Parameter(Mandatory)] [string] $TestCommit
    )
    if ((Get-ClaimsBuildProducerTrust -BuildRun $BuildRun -Repository $Repository `
        -BuildRunId $BuildRunId -TestCommit $TestCommit) -cne 'TrustedSuccess') {
        throw 'Source Build producer is a PR, fork or non-main workflow; it is not trusted for publication.'
    }
    return $true
}

function Get-ClaimsBuildProducerTrust {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary] $BuildRun,
        [Parameter(Mandatory)] [string] $Repository,
        [Parameter(Mandatory)] [long] $BuildRunId,
        [Parameter(Mandatory)] [string] $TestCommit
    )
    if ([string]$BuildRun.id -cne [string]$BuildRunId -or
        $BuildRun.path -cne '.github/workflows/build.yml' -or
        $BuildRun.head_sha -cne $TestCommit -or
        $BuildRun.repository.full_name -cne $Repository -or !$BuildRun.head_repository.full_name) {
        throw 'Source-provenance Build identity, workflow or source commit does not match the API run.'
    }
    if ($BuildRun.status -cne 'completed') {
        throw 'The titled triggering Build has not completed.'
    }
    if ($BuildRun.conclusion -cnotin @(
        'success', 'failure', 'cancelled', 'timed_out', 'action_required', 'neutral', 'skipped', 'stale'
    )) {
        throw 'The completed triggering Build has a missing or invalid conclusion.'
    }
    if ($BuildRun.event -cin @('push', 'workflow_dispatch', 'schedule') -and $BuildRun.head_branch -ceq 'main' -and
        $BuildRun.head_repository.full_name -ceq $Repository) {
        if ($BuildRun.conclusion -ceq 'success') { return 'TrustedSuccess' }
        return 'TrustedIncomplete'
    }
    return 'Untrusted'
}

function Assert-ClaimsSourceAncestry {
    param([Parameter(Mandatory)] [string] $ComparisonStatus)
    if ($ComparisonStatus -cnotin @('ahead', 'identical')) {
        throw 'Test source commit is no longer an ancestor of main.'
    }
    return $true
}

function Get-ClaimsReportAttempt {
    param(
        [Parameter(Mandatory)] [object[]] $SourceJobs,
        [Parameter(Mandatory)] [int] $ConsumerAttempt
    )
    $eligible = @($SourceJobs | Where-Object {
        $_.name -ceq 'Select exact Build' -and $_.conclusion -ceq 'success' -and
        [int]$_.attempt -le $ConsumerAttempt
    } | Sort-Object { [int]$_.attempt } -Descending)
    if (!$eligible.Count) { throw "No successful source job precedes workflow attempt $ConsumerAttempt." }
    return [int]$eligible[0].attempt
}

function Get-ClaimsOriginalAttemptJobs {
    param([Parameter(Mandatory)] [object[]] $Jobs)

    $originals = [System.Collections.Generic.List[object]]::new()
    foreach ($job in @($Jobs | Sort-Object { [int]$_.attempt })) {
        $matches = @($originals | Where-Object {
            $_.name -ceq $job.name -and $_.started_at -ceq $job.started_at -and
            $_.completed_at -ceq $job.completed_at
        })
        if ($matches.Count -gt 1) { throw "Ambiguous repeated job '$($job.name)'." }
        if (!$matches.Count) {
            $originals.Add($job)
            continue
        }
        $original = $matches[0]
        if ([int]$original.attempt -ge [int]$job.attempt -or
            $original.status -cne $job.status -or $original.conclusion -cne $job.conclusion -or
            (ConvertTo-Json -InputObject $original.steps -Depth 20 -Compress) -cne
            (ConvertTo-Json -InputObject $job.steps -Depth 20 -Compress)) {
            throw "Inconsistent repeated job '$($job.name)'."
        }
    }
    return @($originals)
}

function Test-ClaimsArtifactProducedByJob {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Artifact,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Job
    )
    if ($Artifact.expired -or [string]$Job.status -cne 'completed' -or
        !$Job.started_at -or !$Job.completed_at -or !$Artifact.created_at) { return $false }
    try {
        $created = [DateTimeOffset]::Parse([string]$Artifact.created_at)
        $started = [DateTimeOffset]::Parse([string]$Job.started_at)
        $completed = [DateTimeOffset]::Parse([string]$Job.completed_at)
        return ($created -ge $started -and $created -le $completed)
    }
    catch { return $false }
}

function Assert-ClaimsJobUrl {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Job,
        [Parameter(Mandatory)] [string] $Repository,
        [Parameter(Mandatory)] [long] $RunId
    )
    $uri = $null
    if ($Job.id -isnot [long] -and $Job.id -isnot [int]) { throw 'GitHub job ID must be numeric.' }
    if ($Job.id -lt 1 -or $Job.name -isnot [string] -or
        ![Uri]::TryCreate([string]$Job.html_url, [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -cne 'https' -or $uri.Host -cne 'github.com' -or !$uri.IsDefaultPort -or
        $uri.UserInfo -or $uri.Query -or $uri.Fragment) {
        throw 'GitHub job has invalid identity or URL.'
    }
    $expected = '^/' + [regex]::Escape($Repository) + '/actions/runs/' +
        [regex]::Escape([string]$RunId) + '/job/' + [regex]::Escape([string]$Job.id) + '/?$'
    if ($uri.AbsolutePath -cnotmatch $expected) { throw 'GitHub job URL does not match the exact run and job IDs.' }
    return [pscustomobject]@{
        JobId = [long]$Job.id
        Attempt = [int]$Job.attempt
        JobName = [string]$Job.name
        EvidenceUrl = [string]$Job.html_url
    }
}

function New-ClaimsResultEvidence {
    param(
        [Parameter(Mandatory)] [string] $Candidate,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $ReportRow,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Job,
        [Parameter(Mandatory)] [string] $Repository,
        [Parameter(Mandatory)] [long] $RunId
    )
    if ($ReportRow.Result -notin @('Passed', 'Failed', 'Skipped', 'Inconclusive')) {
        throw "Only an executed $Candidate test result may receive job evidence."
    }
    $expectedJobName = if ($Candidate -ceq 'Upstream') { 'Compatibility / Upstream' }
        elseif ($ReportRow.Id -ceq 'T001') {
            "Reference retrieval ($(switch ($Candidate) {
                Linux { 'linux-x64' }; macOS { 'osx-arm64' }; Windows { 'win-x64' }
                default { throw "Unknown native candidate: $Candidate" }
            }))"
        }
        else {
            "Compatibility ($(switch ($Candidate) {
                Linux { 'linux-x64' }; macOS { 'osx-arm64' }; Windows { 'win-x64' }
                default { throw "Unknown native candidate: $Candidate" }
            }))"
        }
    if ($Job.name -cne $expectedJobName -or [string]$Job.status -cne 'completed') {
        throw "$Candidate $($ReportRow.Id) result is not from its actual producing job."
    }
    $valid = Assert-ClaimsJobUrl -Job $Job -Repository $Repository -RunId $RunId
    $evidence = [ordered]@{
        jobId = $valid.JobId
        attempt = $valid.Attempt
        jobName = $valid.JobName
        evidenceUrl = $valid.EvidenceUrl
    }
    $stepName = if ($Candidate -ceq 'Upstream') { 'Execute the same shared scenarios with upstream as the candidate' }
        elseif ($ReportRow.Id -ceq 'T001') { 'Execute T001 with this native candidate' }
        else { 'Run remaining shared scenarios' }
    if ($Job.Contains('steps') -and $Job.steps -is [array]) {
        $steps = @($Job.steps | Where-Object {
            $_ -is [System.Collections.IDictionary] -and $_.Contains('name') -and $_.name -ceq $stepName
        })
        if ($steps.Count -eq 1 -and $steps[0] -is [System.Collections.IDictionary] -and
            $steps[0].Contains('number') -and $steps[0].Contains('status') -and $steps[0].Contains('conclusion') -and
            ($steps[0].number -is [int] -or $steps[0].number -is [long]) -and $steps[0].number -gt 0 -and
            $steps[0].status -ceq 'completed' -and $steps[0].conclusion -cin @('success', 'failure')) {
            $evidence.stepNumber = $steps[0].number
            $evidence.evidenceUrl = "$($valid.EvidenceUrl.TrimEnd('/'))#step:$($steps[0].number):1"
        }
    }
    return $evidence
}

function Get-ClaimsPublicationDisposition {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary] $TargetRun,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $LatestRun,
        [AllowNull()] [object] $CurrentMarker,
        [AllowNull()] [string] $SourceComparison
    )
    if ([string]$TargetRun.id -cne [string]$LatestRun.id -or
        [string]$TargetRun.run_attempt -cne [string]$LatestRun.run_attempt) {
        return 'Stale'
    }
    if ($null -ne $CurrentMarker) {
        if (($CurrentMarker.runId -isnot [long] -and $CurrentMarker.runId -isnot [int]) -or
            ($CurrentMarker.attempt -isnot [long] -and $CurrentMarker.attempt -isnot [int]) -or
            $CurrentMarker.runId -lt 1 -or $CurrentMarker.attempt -lt 1 -or
            $CurrentMarker.commit -isnot [string] -or
            $CurrentMarker.commit -cnotmatch '^[0-9a-f]{40}$') {
            throw 'Existing Claims publisher marker is malformed.'
        }
        if ($SourceComparison -ceq 'behind') { return 'StaleSource' }
        if ($SourceComparison -cnotin @('ahead', 'identical')) {
            throw 'Existing Claims source comparison is missing, malformed or diverged.'
        }
        if ($CurrentMarker.runId -gt $TargetRun.id -or
            ($CurrentMarker.runId -eq $TargetRun.id -and $CurrentMarker.attempt -ge $TargetRun.run_attempt)) {
            return 'AlreadyCurrent'
        }
    }
    return 'Publish'
}

function Invoke-ClaimsBoundedPublication {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary] $TargetRun,
        [Parameter(Mandatory)] [scriptblock] $ReadState,
        [Parameter(Mandatory)] [scriptblock] $TryUpdate,
        [ValidateRange(1, 5)] [int] $MaxAttempts = 3
    )
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        $state = & $ReadState
        if ($state -isnot [System.Collections.IDictionary] -or
            !$state.Contains('LatestRun') -or !$state.Contains('CurrentMarker')) {
            throw 'Claims publication state is malformed.'
        }
        $sourceComparison = if ($state.Contains('SourceComparison')) { $state.SourceComparison } else { $null }
        $disposition = Get-ClaimsPublicationDisposition -TargetRun $TargetRun `
            -LatestRun $state.LatestRun -CurrentMarker $state.CurrentMarker -SourceComparison $sourceComparison
        if ($disposition -ne 'Publish') { return $disposition }
        $result = & $TryUpdate $state $attempt
        if ($result -eq 'Published') { return 'Published' }
        if ($result -ne 'Conflict') { throw 'Claims ref update returned an unknown result.' }
    }
    throw "Claims main-ref update did not succeed after $MaxAttempts conflict revalidations."
}
