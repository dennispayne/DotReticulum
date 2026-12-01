BeforeAll {
    . (Join-Path $PSScriptRoot 'ClaimsPublisher.ps1')
    $claimsRepository = 'dennispayne/DotReticulum'
    $claimsCommit = 'a' * 40
    $claimsTestRun = [ordered]@{
        id = 1001
        run_attempt = 2
        path = '.github/workflows/test.yml'
        event = 'workflow_run'
        status = 'completed'
        conclusion = 'cancelled'
        head_branch = 'main'
        head_sha = 'b' * 40
        display_title = "Test / Build / $claimsCommit / 2001"
        repository = @{ full_name = $claimsRepository }
        head_repository = @{ full_name = $claimsRepository }
        created_at = '2026-11-30T12:00:00Z'
    }

    function Copy-ClaimsHashtable([System.Collections.IDictionary] $Value) {
        return ($Value | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable)
    }
}

Describe 'Trusted claims publisher provenance' {
    It 'parses the exact Build identity from the Test title despite the workflow head SHA' {
        $eventRun = @{ id = 1001; run_attempt = 2; head_sha = 'b' * 40 }
        $identity = Assert-ClaimsAutomaticTestRun -Run $claimsTestRun -EventRun $eventRun `
            -Repository $claimsRepository
        $identity.TestCommit | Should -BeExactly $claimsCommit
        $identity.BuildRunId | Should -Be 2001

        $claimsTestRun.conclusion | Should -BeExactly 'cancelled'
        $failedRun = Copy-ClaimsHashtable $claimsTestRun
        $failedRun.conclusion = 'failure'
        { Assert-ClaimsAutomaticTestRun -Run $failedRun -EventRun $eventRun `
            -Repository $claimsRepository } | Should -Not -Throw
    }

    It 'requires exact source SHA and Build ID even for unavailable reporting' {
        $run = Copy-ClaimsHashtable $claimsTestRun
        $run.display_title = 'Test / Build / '
        $eventRun = @{ id = 1001; run_attempt = 2; head_sha = 'b' * 40 }

        { Assert-ClaimsAutomaticTestRun -Run $run -EventRun $eventRun `
            -Repository $claimsRepository } | Should -Throw '*exact source SHA and triggering Build run ID*'
    }

    It 'rejects untrusted tests and event-attempt drift' {
        $eventRun = @{ id = 1001; run_attempt = 2; head_sha = 'b' * 40 }
        $request = Copy-ClaimsHashtable $claimsTestRun
        $request.display_title = "Test / Test request / $claimsCommit"
        { Assert-ClaimsAutomaticTestRun -Run $request -EventRun $eventRun `
            -Repository $claimsRepository } |
            Should -Throw '*exact source SHA and triggering Build run ID*'

        $foreign = Copy-ClaimsHashtable $claimsTestRun
        $foreign.head_repository.full_name = 'fork/other'
        { Assert-ClaimsAutomaticTestRun -Run $foreign -EventRun $eventRun -Repository $claimsRepository } |
            Should -Throw '*completed automatic main Test*'

        { Assert-ClaimsAutomaticTestRun -Run $claimsTestRun `
            -EventRun @{ id = 1001; run_attempt = 1; head_sha = 'b' * 40 } -Repository $claimsRepository } |
            Should -Throw '*does not identify the current Test run attempt*'
        { Assert-ClaimsAutomaticTestRun -Run $claimsTestRun `
            -EventRun @{ id = 1001; run_attempt = 2; head_sha = 'c' * 40 } -Repository $claimsRepository } |
            Should -Throw '*API-validated Test run head SHA*'
    }

    It 'rejects PR Build producers even when the Test run itself appears to be from main' {
        $prBuild = @{
            id = 46352274769
            path = '.github/workflows/build.yml'
            status = 'completed'
            conclusion = 'success'
            event = 'pull_request'
            head_branch = 'dependabot/nuget/example'
            head_sha = $claimsCommit
            repository = @{ full_name = $claimsRepository }
            head_repository = @{ full_name = 'dependabot/DotReticulum' }
        }
        $misleadingTest = Copy-ClaimsHashtable $claimsTestRun
        $misleadingTest.id = 46352689541
        $misleadingTest.head_branch = 'main'
        $misleadingTest.head_repository.full_name = $claimsRepository
        $misleadingTest.display_title = "Test / Build / $claimsCommit / 46352274769"
        $misleadingTestIdentity = Get-ClaimsTestSourceIdentity -Run $misleadingTest

        $misleadingTestIdentity.BuildRunId | Should -Be 46352274769
        (Get-ClaimsBuildProducerTrust -BuildRun $prBuild -Repository $claimsRepository `
            -BuildRunId $misleadingTestIdentity.BuildRunId -TestCommit $misleadingTestIdentity.TestCommit) |
            Should -BeExactly 'Untrusted'
        { Resolve-ClaimsSourceEvidenceDisposition -SourceInventory @{ Disposition = 'Absent' } `
            -BuildTrust 'Untrusted' } | Should -Throw '*not a trusted successful main Build*'
    }

    It 'skips a newer PR-triggered Test after authenticating its Build and selects the latest trusted producer' {
        $pullRequestTest = Copy-ClaimsHashtable $claimsTestRun
        $pullRequestTest.id = 46352689541
        $pullRequestTest.created_at = '2026-12-02T13:00:00Z'
        $pullRequestTest.display_title = "Test / Build / $claimsCommit / 46352274769"
        $pullRequestTest.head_branch = 'main'
        $pullRequestTest.head_repository.full_name = $claimsRepository

        $laterTrustedTest = Copy-ClaimsHashtable $claimsTestRun
        $laterTrustedTest.id = 1002
        $laterTrustedTest.created_at = '2026-12-01T12:30:00Z'
        $laterTrustedTest.display_title = "Test / Build / $claimsCommit / 3001"

        $resolveProducer = {
            param($run)
            $resolvedTrust = if ([long]$run.id -eq 46352689541) { 'Untrusted' } else { 'TrustedSuccess' }
            [pscustomobject]@{ Trust = $resolvedTrust }
        }

        $selected = Get-ClaimsLatestTrustedTestRun -CurrentRun $claimsTestRun `
            -LatestRuns @($claimsTestRun, $laterTrustedTest, $pullRequestTest) `
            -Repository $claimsRepository -ResolveProducer $resolveProducer
        $selected.id | Should -Be 1002
    }

    It 'allows unavailable reporting only for an API-verified completed main Build when provenance is absent' {
        $inventory = Get-ClaimsSourceArtifactInventory -FetchInventory { @() }
        $inventory.Disposition | Should -BeExactly 'Absent'

        $incompleteMainBuild = @{
            id = 2001
            path = '.github/workflows/build.yml'
            status = 'completed'
            conclusion = 'failure'
            event = 'push'
            head_branch = 'main'
            head_sha = $claimsCommit
            repository = @{ full_name = $claimsRepository }
            head_repository = @{ full_name = $claimsRepository }
        }
        $trust = Get-ClaimsBuildProducerTrust -BuildRun $incompleteMainBuild `
            -Repository $claimsRepository -BuildRunId 2001 -TestCommit $claimsCommit
        $trust | Should -BeExactly 'TrustedIncomplete'
        (Resolve-ClaimsSourceEvidenceDisposition -SourceInventory $inventory -BuildTrust $trust) |
            Should -BeExactly 'Unavailable'
        $incompleteMainBuild.conclusion = $null
        { Get-ClaimsBuildProducerTrust -BuildRun $incompleteMainBuild `
            -Repository $claimsRepository -BuildRunId 2001 -TestCommit $claimsCommit } |
            Should -Throw '*missing or invalid conclusion*'
    }

    It 'fails closed for malformed source-artifact inventories and failed Builds with present provenance' {
        { Get-ClaimsSourceArtifactInventory -FetchInventory { throw 'GitHub API unavailable' } } |
            Should -Throw '*GitHub API unavailable*'
        { Resolve-ClaimsSourceArtifacts -Inventory @(@{
            name = 'source-provenance-invalid'; expired = $false
        }) } | Should -Throw '*artifact name is malformed*'
        { Resolve-ClaimsSourceEvidenceDisposition -SourceInventory @{ Disposition = 'Present' } `
            -BuildTrust 'TrustedIncomplete' } |
            Should -Throw '*requires a completed successful trusted main Build*'
    }

    It 'validates source-provenance data against the Test attempt and the exact trusted Build' {
        $sourceJob = @{
            name = 'Select exact Build'; attempt = 1; conclusion = 'success'
        }
        $source = [ordered]@{
            schemaVersion = 1
            repository = $claimsRepository
            testRunId = 1001
            reportAttempt = 1
            buildRunId = 2001
            testCommit = $claimsCommit
        }
        $validated = Assert-ClaimsSourceProvenance -Source $source -TestRun $claimsTestRun `
            -SourceJob $sourceJob -Repository $claimsRepository -TestCommit $claimsCommit
        $validated.ReportAttempt | Should -Be 1
        $validated.BuildRunId | Should -Be 2001

        $build = @{
            id = 2001
            path = '.github/workflows/build.yml'
            status = 'completed'
            conclusion = 'success'
            event = 'push'
            head_branch = 'main'
            head_sha = $claimsCommit
            repository = @{ full_name = $claimsRepository }
            head_repository = @{ full_name = $claimsRepository }
        }
        (Assert-ClaimsBuildRun -BuildRun $build -Repository $claimsRepository `
            -BuildRunId 2001 -TestCommit $claimsCommit) | Should -BeTrue

        $source.reportAttempt = 2
        { Assert-ClaimsSourceProvenance -Source $source -TestRun $claimsTestRun `
            -SourceJob $sourceJob -Repository $claimsRepository -TestCommit $claimsCommit } |
            Should -Throw '*disagrees with the exact Test run*'
        $source.reportAttempt = 1
        $source.testCommit = 'c' * 40
        { Assert-ClaimsSourceProvenance -Source $source -TestRun $claimsTestRun `
            -SourceJob $sourceJob -Repository $claimsRepository -TestCommit $claimsCommit } |
            Should -Throw '*disagrees with the exact Test run*'
        $source.testCommit = $claimsCommit
        $build.head_sha = 'b' * 40
        { Assert-ClaimsBuildRun -BuildRun $build -Repository $claimsRepository `
            -BuildRunId 2001 -TestCommit $claimsCommit } |
            Should -Throw '*Source-provenance Build identity*'
    }

    It 'requires tested source to remain an ancestor of main' {
        (Assert-ClaimsSourceAncestry 'ahead') | Should -BeTrue
        (Assert-ClaimsSourceAncestry 'identical') | Should -BeTrue
        { Assert-ClaimsSourceAncestry 'diverged' } |
            Should -Throw '*no longer an ancestor of main*'
        { Assert-ClaimsSourceAncestry 'behind' } |
            Should -Throw '*no longer an ancestor of main*'
    }

    It 'derives fixed report groups from each consumer job dependency rather than its own attempt' {
        $sourceJobs = @(
            @{ name = 'Select exact Build'; attempt = 1; conclusion = 'success' }
            @{ name = 'Select exact Build'; attempt = 3; conclusion = 'success' }
        )
        (Get-ClaimsReportAttempt -SourceJobs $sourceJobs -ConsumerAttempt 2) | Should -Be 1
        (Get-ClaimsReportAttempt -SourceJobs $sourceJobs -ConsumerAttempt 4) | Should -Be 3
        { Get-ClaimsReportAttempt -SourceJobs $sourceJobs -ConsumerAttempt 0 } |
            Should -Throw '*No successful source job precedes*'
    }

    It 'links only a uniquely identified completed producing step and otherwise falls back to the job' {
        $job = @{
            name = 'Reference retrieval (linux-x64)'; id = 987654; attempt = 1; status = 'completed'
            html_url = "https://github.com/$claimsRepository/actions/runs/1001/job/987654"
            steps = @(@{ name = 'Execute T001 with this native candidate'; number = 5; status = 'completed'; conclusion = 'failure' })
        }
        $row = @{ Id = 'T001'; Result = 'Failed' }
        $result = New-ClaimsResultEvidence -Candidate Linux -ReportRow $row -Job $job -Repository $claimsRepository -RunId 1001
        $result.evidenceUrl | Should -BeExactly "$($job.html_url)#step:5:1"
        $result.stepNumber | Should -Be 5
        $job.steps[0].conclusion = 'skipped'
        $result = New-ClaimsResultEvidence -Candidate Linux -ReportRow $row -Job $job -Repository $claimsRepository -RunId 1001
        $result.evidenceUrl | Should -BeExactly $job.html_url
        $result.Contains('stepNumber') | Should -BeFalse
        $job.steps[0].conclusion = 'failure'
        $job.steps += $job.steps[0]
        $result = New-ClaimsResultEvidence -Candidate Linux -ReportRow $row -Job $job -Repository $claimsRepository -RunId 1001
        $result.evidenceUrl | Should -BeExactly $job.html_url
        $job.name = 'Compatibility (linux-x64)'
        $job.steps = @(@{ name = 'Run remaining shared scenarios'; number = 9; status = 'completed'; conclusion = 'success' })
        $result = New-ClaimsResultEvidence -Candidate Linux -ReportRow @{ Id = 'T002'; Result = 'Passed' } `
            -Job $job -Repository $claimsRepository -RunId 1001
        $result.evidenceUrl | Should -BeExactly "$($job.html_url)#step:9:1"
        $job.name = 'Compatibility / Upstream'
        $job.steps = @(@{ name = 'Execute the same shared scenarios with upstream as the candidate'; number = 6; status = 'completed'; conclusion = 'success' })
        $result = New-ClaimsResultEvidence -Candidate Upstream -ReportRow @{ Id = 'T002'; Result = 'Passed' } `
            -Job $job -Repository $claimsRepository -RunId 1001
        $result.evidenceUrl | Should -BeExactly "$($job.html_url)#step:6:1"
    }

    It 'uses the job link when producing step metadata is absent or incomplete' {
        Set-StrictMode -Version Latest
        $job = @{
            name = 'Reference retrieval (linux-x64)'; id = 987654; attempt = 1; status = 'completed'
            html_url = "https://github.com/$claimsRepository/actions/runs/1001/job/987654"
        }
        $row = @{ Id = 'T001'; Result = 'Failed' }
        foreach ($case in 'absent', 'null', 'empty', 'incomplete') {
            switch ($case) {
                'absent' { $job.Remove('steps') }
                'null' { $job.steps = $null }
                'empty' { $job.steps = @() }
                'incomplete' { $job.steps = @(@{ name = 'Execute T001 with this native candidate' }) }
            }
            $result = New-ClaimsResultEvidence -Candidate Linux -ReportRow $row -Job $job -Repository $claimsRepository -RunId 1001
            $result.evidenceUrl | Should -BeExactly $job.html_url
            $result.Contains('stepNumber') | Should -BeFalse
        }
    }

    It 'attributes repeated selective-rerun job records to the original attempt' {
        $original = @{
            name = 'Reference retrieval (osx-arm64)'; attempt = 1; id = 100
            started_at = '2026-11-30T12:00:00Z'; completed_at = '2026-11-30T12:05:00Z'
            status = 'completed'; conclusion = 'success'
            steps = @(@{ name = 'Execute T001'; conclusion = 'success' })
        }
        $replay = $original.Clone()
        $replay.attempt = 2
        $replay.id = 200
        $rerun = $original.Clone()
        $rerun.attempt = 2
        $rerun.id = 201
        $rerun.started_at = '2026-11-30T12:10:00Z'
        $rerun.completed_at = '2026-11-30T12:15:00Z'
        $jobs = @(Get-ClaimsOriginalAttemptJobs -Jobs @($rerun, $replay, $original))
        $jobs.Count | Should -Be 2
        $jobs[0].id | Should -Be 100
        $jobs[0].attempt | Should -Be 1
        $jobs[1].id | Should -Be 201
        $replay.conclusion = 'failure'
        { Get-ClaimsOriginalAttemptJobs -Jobs @($original, $replay) } |
            Should -Throw '*Inconsistent repeated job*'
    }

    It 'ties exact artifacts to job completion and refuses ambiguous or wrong-job evidence' {
        $job = @{
            name = 'Reference retrieval (linux-x64)'
            id = 987654
            attempt = 2
            status = 'completed'
            started_at = '2026-11-30T12:00:00Z'
            completed_at = '2026-11-30T12:05:00Z'
            html_url = "https://github.com/$claimsRepository/actions/runs/1001/job/987654"
        }
        $artifact = @{ name = 'retrieval-linux-x64-1'; expired = $false; created_at = '2026-11-30T12:04:59Z' }
        (Test-ClaimsArtifactProducedByJob -Artifact $artifact -Job $job) | Should -BeTrue
        $artifact.created_at = '2026-11-30T12:06:00Z'
        (Test-ClaimsArtifactProducedByJob -Artifact $artifact -Job $job) | Should -BeFalse
        $artifact.created_at = '2026-11-30T11:59:59Z'
        (Test-ClaimsArtifactProducedByJob -Artifact $artifact -Job $job) | Should -BeFalse

        $artifact.created_at = '2026-11-30T12:04:59Z'
        $valid = New-ClaimsResultEvidence -Candidate Linux -ReportRow @{
            Id = 'T001'; Result = 'Passed'
        } -Job $job -Repository $claimsRepository -RunId 1001
        $valid.jobName | Should -BeExactly 'Reference retrieval (linux-x64)'
        $valid.attempt | Should -Be 2
        $job.name = 'Compatibility (linux-x64)'
        { New-ClaimsResultEvidence -Candidate Linux -ReportRow @{ Id = 'T001'; Result = 'Passed' } `
            -Job $job -Repository $claimsRepository -RunId 1001 } |
            Should -Throw '*not from its actual producing job*'
        $job.name = 'Reference retrieval (linux-x64)'
        { New-ClaimsResultEvidence -Candidate Linux -ReportRow @{ Id = 'T001'; Result = 'NotRun' } `
            -Job $job -Repository $claimsRepository -RunId 1001 } |
            Should -Throw '*Only an executed*'
    }

    It 'binds each artifact to the exact workflow run and permits workflow head SHA to differ from Build source' {
        $artifact = @{
            name = 'source-provenance-1'
            workflow_run = @{
                id = 1001
                head_sha = 'b' * 40
                head_branch = 'main'
            }
        }
        (Assert-ClaimsArtifactRun -Artifact $artifact -RunId 1001 -RunHeadSha ('b' * 40)) |
            Should -BeTrue
        { Assert-ClaimsArtifactRun -Artifact $artifact -RunId 1002 -RunHeadSha ('b' * 40) } |
            Should -Throw '*exact Test workflow run*'
        { Assert-ClaimsArtifactRun -Artifact $artifact -RunId 1001 -RunHeadSha ('c' * 40) } |
            Should -Throw '*exact Test workflow run*'
    }

    It 'creates only fresh owned workspaces and never deletes or reuses existing artifact directories' {
        $root = Join-Path $TestDrive 'claims-workspace'
        $workspace = New-ClaimsWorkspace -Path $root
        $destination = Join-Path $workspace 'source-1'
        $owned = New-ClaimsArtifactDirectory -WorkspaceRoot $workspace -Destination $destination
        Set-Content -LiteralPath (Join-Path $owned 'sentinel.json') -Value '{"keep":true}'

        { New-ClaimsWorkspace -Path $workspace } | Should -Throw '*must be fresh*'
        { New-ClaimsArtifactDirectory -WorkspaceRoot $workspace -Destination $destination } |
            Should -Throw '*already exists*'
        { New-ClaimsArtifactDirectory -WorkspaceRoot $workspace -Destination (Join-Path $TestDrive 'outside') } |
            Should -Throw '*inside the owned claims workspace*'
        (Get-Content -LiteralPath (Join-Path $owned 'sentinel.json') -Raw).Trim() |
            Should -BeExactly '{"keep":true}'
    }

    It 'uses the verified provenance SHA for checkout and passes a string SHA to the marker lookup' {
        $workflowPath = Join-Path $PSScriptRoot '..\..\..\.github\workflows\claims.yml'
        $workflow = Get-Content -LiteralPath $workflowPath -Raw
        $workflow | Should -Match '(?s)-ResolveSourceCommit.*?ref: \$\{\{ steps\.source\.outputs\.test-commit \}\}'
        $workflow | Should -Not -Match 'ref:\s*\$\{\{\s*github\.event\.workflow_run\.head_sha'
        $workflow | Should -Match '(?s)defaults:\s+run:\s+shell:\s+pwsh'

        $publisherPath = Join-Path $PSScriptRoot '..\Publish-Claims.ps1'
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            (Resolve-Path $publisherPath), [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $markerCalls = @($ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
                $node.GetCommandName() -ceq 'Get-ClaimsCurrentMarker'
        }, $true))
        $markerCalls.Count | Should -Be 1
        $markerCalls[0].CommandElements[1].Extent.Text | Should -BeExactly '$mainCommit'
    }

    It 'checks out validated Build source and renders the canonical inventory when provenance is absent' {
        $publisher = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Publish-Claims.ps1') -Raw
        $publisher | Should -Match '(?s)\$sourceCommit = if \(\$sourceDisposition -ceq ''Unavailable''\) \{ \$testCommit \}'
        $publisher | Should -Match '(?s)source-verified=true.*?test-commit=\$sourceCommit'
        $publisher | Should -Match '\$renderParameters\.SourceProvenanceUnavailable = \$true'
        $publisher | Should -Not -Match 'Publish-ClaimsUnavailableSnapshot'
        $publisher | Should -Match 'New-ClaimsDocument\.ps1'
    }

    It 'distinguishes stale publication, same-attempt reruns and already-current snapshots' {
        $target = @{ id = 1001; run_attempt = 2 }
        (Get-ClaimsPublicationDisposition -TargetRun $target `
            -LatestRun @{ id = 1002; run_attempt = 1 } -CurrentMarker $null) |
            Should -BeExactly 'Stale'
        (Get-ClaimsPublicationDisposition -TargetRun $target `
            -LatestRun $target -CurrentMarker @{ runId = 1001; attempt = 1; commit = $claimsCommit } -SourceComparison identical) |
            Should -BeExactly 'Publish'
        (Get-ClaimsPublicationDisposition -TargetRun $target `
            -LatestRun $target -CurrentMarker @{ runId = 1001; attempt = 2; commit = $claimsCommit } -SourceComparison identical) |
            Should -BeExactly 'AlreadyCurrent'
        (Get-ClaimsPublicationDisposition -TargetRun $target `
            -LatestRun $target -CurrentMarker @{ runId = 1002; attempt = 1; commit = $claimsCommit } -SourceComparison identical) |
            Should -BeExactly 'AlreadyCurrent'
        $marker = @{ runId = 999; attempt = 1; commit = $claimsCommit }
        (Get-ClaimsPublicationDisposition -TargetRun $target -LatestRun $target -CurrentMarker $marker `
            -SourceComparison ahead) | Should -BeExactly 'Publish'
        (Get-ClaimsPublicationDisposition -TargetRun $target -LatestRun $target -CurrentMarker $marker `
            -SourceComparison behind) | Should -BeExactly 'StaleSource'
        { Get-ClaimsPublicationDisposition -TargetRun $target -LatestRun $target -CurrentMarker $marker `
            -SourceComparison diverged } | Should -Throw '*diverged*'
        { Get-ClaimsPublicationDisposition -TargetRun $target -LatestRun $target `
            -CurrentMarker @{ runId = 999; attempt = 1; commit = 'unverified' } -SourceComparison identical } |
            Should -Throw '*marker is malformed*'
        { Get-ClaimsPublicationDisposition -TargetRun $target `
            -LatestRun $target -CurrentMarker @{ runId = 'bad'; attempt = 1 } } |
            Should -Throw '*marker is malformed*'
    }

    It 'revalidates source ancestry after a branch conflict' {
        $target = @{ id = 1001; run_attempt = 2 }
        $marker = @{ runId = 999; attempt = 1; commit = $claimsCommit }
        $states = [Collections.Queue]::new()
        $states.Enqueue(@{ LatestRun = $target; CurrentMarker = $marker; SourceComparison = 'ahead' })
        $states.Enqueue(@{ LatestRun = $target; CurrentMarker = $marker; SourceComparison = 'behind' })
        $updates = [pscustomobject]@{ Count = 0 }
        $read = { $states.Dequeue() }.GetNewClosure()
        $write = { $updates.Count++; 'Conflict' }.GetNewClosure()
        (Invoke-ClaimsBoundedPublication -TargetRun $target -ReadState $read -TryUpdate $write) |
            Should -BeExactly 'StaleSource'
        $updates.Count | Should -Be 1
    }

    It 'revalidates after a branch conflict and stops if a newer Test becomes current' {
        $target = @{ id = 1001; run_attempt = 2 }
        $states = [Collections.Queue]::new()
        $states.Enqueue(@{ LatestRun = $target; CurrentMarker = $null })
        $states.Enqueue(@{ LatestRun = @{ id = 1002; run_attempt = 1 }; CurrentMarker = $null })
        $counts = [pscustomobject]@{ Reads = 0; Updates = 0 }
        $readState = {
            $counts.Reads++
            $states.Dequeue()
        }.GetNewClosure()
        $tryUpdate = {
            $counts.Updates++
            'Conflict'
        }.GetNewClosure()
        (Invoke-ClaimsBoundedPublication -TargetRun $target -ReadState $readState `
            -TryUpdate $tryUpdate -MaxAttempts 3) | Should -BeExactly 'Stale'
        $counts.Reads | Should -Be 2
        $counts.Updates | Should -Be 1
    }

    It 'bounds non-force publication retries when the main ref repeatedly changes' {
        $target = @{ id = 1001; run_attempt = 2 }
        $counts = [pscustomobject]@{ Reads = 0; Updates = 0 }
        $readState = {
            $counts.Reads++
            @{ LatestRun = $target; CurrentMarker = $null }
        }.GetNewClosure()
        $tryUpdate = {
            $counts.Updates++
            'Conflict'
        }.GetNewClosure()
        {
            Invoke-ClaimsBoundedPublication -TargetRun $target -ReadState $readState `
                -TryUpdate $tryUpdate -MaxAttempts 3
        } | Should -Throw '*after 3 conflict revalidations*'
        $counts.Reads | Should -Be 3
        $counts.Updates | Should -Be 3
    }
}
