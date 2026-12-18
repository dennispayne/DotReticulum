Describe 'Compatibility claims Markdown renderer' {
    BeforeAll {
    $compatibilityRoot = Join-Path $PSScriptRoot '..'
    $renderer = Join-Path $compatibilityRoot 'New-ClaimsDocument.ps1'
    $catalog = Join-Path $compatibilityRoot 'catalog.json'
    . (Join-Path $PSScriptRoot 'Reference.ps1')
    $claimsDiscovery = @(& (Join-Path $compatibilityRoot 'Get-CompatibilityTests.ps1') -IncludeUncoveredClaims)
    $claimTests = @($claimsDiscovery | Where-Object TestId)
    if (!$claimTests.Count) {
        throw 'Claims document tests require at least one discovered catalog test.'
    }
    $claimReferencePin = Get-CompatibilityReferenceRevision
    $claimTestCommit = 'a' * 40
    $claimRepository = 'dennispayne/DotReticulum'
    . (Join-Path $PSScriptRoot 'ClaimsPublisher.ps1')
    $tokens = $null
    $parseErrors = $null
    $publisherAst = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $compatibilityRoot 'Publish-Claims.ps1'), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw 'Claims publisher has PowerShell parse errors.' }
    foreach ($name in 'Get-ClaimsCandidateData', 'Read-ClaimsJsonArray', 'Get-ClaimsArtifactFile',
        'Test-ClaimsRowsEqual', 'Get-ClaimsLatestArtifactProducer', 'Get-ClaimsArtifactJob') {
        $definition = $publisherAst.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name
        }, $true)
        . ([scriptblock]::Create($definition.Extent.Text))
    }
    function Receive-ClaimsArtifact { param($Artifact, $Destination) }

    function New-ClaimsDocumentFixture {
        param([string] $Directory)
        $null = New-Item -ItemType Directory -Path $Directory -Force
        $catalogDocument = Get-Content -LiteralPath $catalog -Raw | ConvertFrom-Json -AsHashtable
        $catalogDocument.claims += [ordered]@{
            id = 'C999'
            claim = 'A deliberately uncovered claim used only by this renderer test.'
            citation = [ordered]@{ path = 'README.md'; lines = '39' }
        }
        $fixtureCatalog = Join-Path $Directory 'catalog.json'
        ConvertTo-Json -InputObject $catalogDocument -Depth 8 |
            Set-Content -LiteralPath $fixtureCatalog -Encoding utf8
        $rows = @(
            foreach ($test in $claimTests) {
                [ordered]@{
                    Id = $test.TestId
                    ClaimId = $test.ClaimId
                    Name = $test.Name
                    Result = 'Passed'
                    File = $test.File
                    Line = $test.Line
                    Revision = $claimReferencePin
                }
            }
        )
        $reportPath = Join-Path $Directory 'linux.json'
        ConvertTo-Json -InputObject $rows -Depth 5 | Set-Content -LiteralPath $reportPath -Encoding utf8
        $reportHash = (Get-FileHash -LiteralPath $reportPath -Algorithm SHA256).Hash.ToLowerInvariant()
        $metadata = [ordered]@{
            schemaVersion = 2
            repository = $claimRepository
            testCommit = $claimTestCommit
            referencePin = $claimReferencePin
            testRunId = 123456
            testRunAttempt = 2
            candidates = [ordered]@{
                Linux = [ordered]@{
                    reportSha256 = $reportHash
                    results = [ordered]@{}
                }
            }
        }
        $jobId = 789010
        foreach ($row in $rows) {
            $jobId++
            $jobName = if ($row.Id -ceq 'T001') { 'Reference retrieval (linux-x64)' } else { 'Compatibility (linux-x64)' }
            $metadata.candidates.Linux.results[$row.Id] = [ordered]@{
                jobId = $jobId
                attempt = 1
                jobName = $jobName
                evidenceUrl = "https://github.com/$claimRepository/actions/runs/123456/job/$jobId"
            }
        }
        $metadataPath = Join-Path $Directory 'publisher.json'
        ConvertTo-Json -InputObject $metadata -Depth 8 | Set-Content -LiteralPath $metadataPath -Encoding utf8
        [pscustomobject]@{
            Directory = $Directory
            Rows = $rows
            Report = $reportPath
            Metadata = $metadataPath
            Catalog = $fixtureCatalog
            Publisher = $metadata
        }
    }

    function Invoke-ClaimsDocumentFixture {
        param(
            [Parameter(Mandatory)] $Fixture,
            [string] $Linux = $Fixture.Report,
            [string] $Windows
        )
        $parameters = @{
            PublisherMetadata = $Fixture.Metadata
            Catalog = $Fixture.Catalog
            LinuxReport = $Linux
        }
        if ($Windows) { $parameters.WindowsReport = $Windows }
        & $renderer @parameters
    }
    }

    It 'links tests to discovered source lines and individual results to exact job evidence' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'links')
        $windowsReport = Join-Path $fixture.Directory 'windows.json'
        Copy-Item -LiteralPath $fixture.Report -Destination $windowsReport
        $windowsHash = (Get-FileHash -LiteralPath $windowsReport -Algorithm SHA256).Hash.ToLowerInvariant()
        $publisher = $fixture.Publisher
        $publisher.candidates.Windows = [ordered]@{
            reportSha256 = $windowsHash
            results = [ordered]@{}
        }
        foreach ($row in $fixture.Rows) {
            $jobName = if ($row.Id -ceq 'T001') { 'Reference retrieval (win-x64)' } else { 'Compatibility (win-x64)' }
            $publisher.candidates.Windows.results[$row.Id] = [ordered]@{
                jobId = 987654
                attempt = 2
                jobName = $jobName
                evidenceUrl = "https://github.com/$claimRepository/actions/runs/123456/job/987654"
            }
        }
        ConvertTo-Json -InputObject $publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8

        $document = Invoke-ClaimsDocumentFixture $fixture -Windows $windowsReport
        $firstTest = $claimTests[0]
        $linuxJob = $fixture.Publisher.candidates.Linux.results[$firstTest.TestId]
        $document | Should -Match ([regex]::Escape("https://github.com/$claimRepository/blob/$claimTestCommit/$($firstTest.File)#L$($firstTest.Line)"))
        $document | Should -Match ([regex]::Escape("https://github.com/$claimRepository/actions/runs/123456"))
        $document | Should -Match 'Test run: \[.*\]\(<https://github\.com/'
        $document | Should -Match ([regex]::Escape($linuxJob.evidenceUrl))
        $document | Should -Match ([regex]::Escape('run 123456, attempt 1'))
        $document | Should -Match ([regex]::Escape('https://github.com/dennispayne/DotReticulum/actions/runs/123456/job/987654'))
        $document | Should -Match ([regex]::Escape('run 123456, attempt 2'))
        $document | Should -Match ([regex]::Escape($claimTests[0].CitationUri))
        $document | Should -Match ([regex]::Escape('A passing C001/T001 result demonstrates seeded incremental retrieval from a locally run pinned upstream rngit server only; it does not demonstrate full hosting/push, a fresh clone, public-network retrieval, or publisher authentication.'))
    }

    It 'shows uncovered claims, missing candidates, and failed individual results without an aggregate verdict' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'outcomes')
        $fixture.Rows[0].Result = 'Failed'
        ConvertTo-Json -InputObject $fixture.Rows -Depth 5 | Set-Content -LiteralPath $fixture.Report -Encoding utf8
        $fixture.Publisher.candidates.Linux.reportSha256 =
            (Get-FileHash -LiteralPath $fixture.Report -Algorithm SHA256).Hash.ToLowerInvariant()
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8

        $document = Invoke-ClaimsDocumentFixture $fixture
        $document | Should -Match ([regex]::Escape('**Uncovered:** no Compatibility test is currently mapped to this claim.'))
        $linuxJob = $fixture.Publisher.candidates.Linux.results[$claimTests[0].TestId]
        $failedLink = "[Failed](<$($linuxJob.evidenceUrl)>)"
        $document | Should -Match ([regex]::Escape($failedLink))
        $document | Should -Match ([regex]::Escape("| Unavailable | $failedLink | Unavailable | Unavailable |"))
        $document | Should -Not -Match '(?i)\*\*claim status:\*\*\s*passed'
    }

    It 'renders step links without row provenance and rejects a forged step fragment' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'step-link')
        $id = $claimTests[0].TestId
        $evidence = $fixture.Publisher.candidates.Linux.results[$id]
        $evidence.stepNumber = 5
        $evidence.evidenceUrl += '#step:5:1'
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        $document = Invoke-ClaimsDocumentFixture $fixture
        $document | Should -Match ([regex]::Escape("[Passed](<$($evidence.evidenceUrl)>) |"))
        $document | Should -Match 'attempt 1'
        $document | Should -Not -Match '\]\(<[^>]+>\) \(run '
        $evidence.evidenceUrl = $evidence.evidenceUrl.Replace('#step:5:1', '#step:6:1')
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        { Invoke-ClaimsDocumentFixture $fixture } | Should -Throw '*does not identify its declared step*'
    }

    It 'groups provenance once per producing job and attempt without listing individual cases' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'grouped-jobs')
        foreach ($row in $fixture.Rows) {
            $evidence = $fixture.Publisher.candidates.Linux.results[$row.Id]
            if ($row.Id -ceq 'T001') {
                $evidence.jobId = 111
                $evidence.attempt = 1
            }
            else {
                $evidence.jobId = 222
                $evidence.attempt = 2
            }
            $evidence.evidenceUrl = "https://github.com/$claimRepository/actions/runs/123456/job/$($evidence.jobId)"
        }
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        $first = Invoke-ClaimsDocumentFixture $fixture
        $second = Invoke-ClaimsDocumentFixture $fixture
        [string]$firstText = $first
        [string]$secondText = $second
        $firstText | Should -BeExactly $secondText
        $provenance = ($firstText -split '## Result provenance', 2)[1]
        $jobs = @($provenance -split "`n" | Where-Object { $_ -like '- *' })
        $jobs.Count | Should -Be 2
        $jobs[0] | Should -Match '/job/111>\) — run 123456, attempt 1$'
        $jobs[1] | Should -Match '/job/222>\) — run 123456, attempt 2$'
        $provenance | Should -Not -Match '\bT[0-9]{3,}\b'
        $firstText | Should -Match ([regex]::Escape('[Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/123456/job/222>)'))
    }

    It 'keeps a reported outcome without attributable evidence visible and unlinked' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'no-job-evidence')
        $id = $claimTests[0].TestId
        $fixture.Publisher.candidates.Linux.results.Remove($id)
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        $document = Invoke-ClaimsDocumentFixture $fixture
        $document | Should -Match '\| Unavailable \| Passed \| Unavailable \| Unavailable \|'
        $document | Should -Not -Match '\(unlinked\)'
    }

    It 'shows every candidate as unavailable when a failed or cancelled run has no candidate reports' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'no-reports')
        $fixture.Publisher.candidates = [ordered]@{}
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 |
            Set-Content -LiteralPath $fixture.Metadata -Encoding utf8

        $document = & $renderer -PublisherMetadata $fixture.Metadata -Catalog $fixture.Catalog `
            -SourceProvenanceUnavailable

        $document | Should -Match '\| Unavailable \| Unavailable \| Unavailable \| Unavailable \|'
        $document | Should -Match 'source-provenance artifact unavailable'
        $document | Should -Match ([regex]::Escape("Pinned reference: ``$claimReferencePin``"))
        $firstTest = $claimTests[0]
        $document | Should -Match ([regex]::Escape("https://github.com/$claimRepository/blob/$claimTestCommit/$($firstTest.File)#L$($firstTest.Line)"))
        $document | Should -Match 'C999'
        $document | Should -Not -Match 'actions/runs/123456/job/'
        $document | Should -Not -Match '(?i)\*\*claim status:\*\*\s*passed'
    }

    It 'refuses candidate evidence when source provenance is unavailable' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'no-source-evidence')
        { & $renderer -PublisherMetadata $fixture.Metadata -Catalog $fixture.Catalog `
            -LinuxReport $fixture.Report -SourceProvenanceUnavailable } |
            Should -Throw '*cannot support candidate reports*'
    }

    It 'shows a platform the source Build omitted as not run and rejects evidence for it' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'not-in-build')
        $document = & $renderer -PublisherMetadata $fixture.Metadata -Catalog $fixture.Catalog `
            -LinuxReport $fixture.Report -NotInBuild macOS
        $linuxJob = $fixture.Publisher.candidates.Linux.results[$claimTests[0].TestId]
        $document | Should -Match ([regex]::Escape("| Unavailable | [Passed](<$($linuxJob.evidenceUrl)>) | Not run (not in Build) | Unavailable |"))
        $document | Should -Match ([regex]::Escape('**Snapshot status:** the source Build did not include macOS'))
        { & $renderer -PublisherMetadata $fixture.Metadata -Catalog $fixture.Catalog `
            -LinuxReport $fixture.Report -NotInBuild Linux } | Should -Throw '*not in the source Build*'
        { & $renderer -PublisherMetadata $fixture.Metadata -Catalog $fixture.Catalog `
            -LinuxReport $fixture.Report -MacOSReport $fixture.Report -NotInBuild macOS } | Should -Throw '*not in the source Build*'
        { & $renderer -PublisherMetadata $fixture.Metadata -Catalog $fixture.Catalog `
            -LinuxReport $fixture.Report -NotInBuild macOS, macOS } | Should -Throw '*unique*'
    }
    It 'publishes a retrieval-only candidate with linked T001 and filtered NotRun outcomes' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'retrieval-only')
        foreach ($row in $fixture.Rows) {
            $row.Result = if ($row.Id -ceq 'T001') { 'Passed' } else { 'NotRun' }
        }
        $retrievalDirectory = Join-Path $fixture.Directory 'retrieval'
        $null = New-Item -ItemType Directory -Path $retrievalDirectory
        $retrievalPath = Join-Path $retrievalDirectory 'compatibility.json'
        ConvertTo-Json -InputObject $fixture.Rows -Depth 5 | Set-Content -LiteralPath $retrievalPath -Encoding utf8
        $Repository = $claimRepository
        $testRunId = 123456
        $job = @{
            name = 'Reference retrieval (linux-x64)'; id = 987654; attempt = 2; status = 'completed'
            started_at = '2026-11-30T12:00:00Z'; completed_at = '2026-11-30T12:05:00Z'
            html_url = "https://github.com/$claimRepository/actions/runs/123456/job/987654"
        }
        $inventory = @(@{ name = 'retrieval-linux-x64-1'; expired = $false; created_at = '2026-11-30T12:04:59Z' })
        $sourceJobs = @(@{ name = 'Select exact Build'; conclusion = 'success'; attempt = 1 })
        Mock Receive-ClaimsArtifact { $retrievalDirectory }
        $data = Get-ClaimsCandidateData -Candidate Linux -Rid 'linux-x64' -Inventory $inventory `
            -Jobs @($job) -ValidatedSourceJobs $sourceJobs -ValidatedBundles @{} -Directory $fixture.Directory
        $fixture.Publisher.candidates.Linux.reportSha256 = $data.ReportSha256
        $fixture.Publisher.candidates.Linux.results = $data.Results
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        $document = & $renderer -PublisherMetadata $fixture.Metadata -Catalog $fixture.Catalog -LinuxReport $data.ReportPath
        $document | Should -Match ([regex]::Escape("[Passed](<https://github.com/$claimRepository/actions/runs/123456/job/987654>)"))
        $document | Should -Match '\| Unavailable \| Not run \| Unavailable \| Unavailable \|'

        ($fixture.Rows | Where-Object Id -CEQ 'T001').Result = 'Failed'
        ConvertTo-Json -InputObject $fixture.Rows -Depth 5 | Set-Content -LiteralPath $retrievalPath -Encoding utf8
        $failedData = Get-ClaimsCandidateData -Candidate Linux -Rid 'linux-x64' -Inventory $inventory `
            -Jobs @($job) -ValidatedSourceJobs $sourceJobs -ValidatedBundles @{} -Directory $fixture.Directory
        $fixture.Publisher.candidates.Linux.reportSha256 = $failedData.ReportSha256
        $fixture.Publisher.candidates.Linux.results = $failedData.Results
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        $failedDocument = & $renderer -PublisherMetadata $fixture.Metadata -Catalog $fixture.Catalog `
            -LinuxReport $failedData.ReportPath
        $failedDocument | Should -Match ([regex]::Escape("[Failed](<https://github.com/$claimRepository/actions/runs/123456/job/987654>)"))

        $other = $fixture.Rows | Where-Object Id -CNE 'T001' | Select-Object -First 1
        $other.Result = 'Passed'
        ConvertTo-Json -InputObject $fixture.Rows -Depth 5 | Set-Content -LiteralPath $retrievalPath -Encoding utf8
        { Get-ClaimsCandidateData -Candidate Linux -Rid 'linux-x64' -Inventory $inventory `
            -Jobs @($job) -ValidatedSourceJobs $sourceJobs -ValidatedBundles @{} -Directory $fixture.Directory } |
            Should -Throw '*Retrieval report unexpectedly executed*'
        $inventory[0].created_at = '2026-11-30T12:06:00Z'
        { Get-ClaimsCandidateData -Candidate Linux -Rid 'linux-x64' -Inventory $inventory `
            -Jobs @($job) -ValidatedSourceJobs $sourceJobs -ValidatedBundles @{} -Directory $fixture.Directory } |
            Should -Throw '*Cannot validate the producing attempt*'
    }

    It 'renders deterministic output and escapes untrusted Markdown claim text' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'escaping')
        $catalogDocument = Get-Content -LiteralPath $fixture.Catalog -Raw | ConvertFrom-Json -AsHashtable
        $catalogDocument.claims[-1].claim = '<script>alert(1)</script> | [unsafe](https://example.invalid)'
        ConvertTo-Json -InputObject $catalogDocument -Depth 8 |
            Set-Content -LiteralPath $fixture.Catalog -Encoding utf8

        $first = Invoke-ClaimsDocumentFixture $fixture
        $second = Invoke-ClaimsDocumentFixture $fixture
        $firstText = [string]$first
        $secondText = [string]$second
        if ($firstText -cne $secondText) {
            $limit = [Math]::Min($firstText.Length, $secondText.Length)
            $difference = 0
            while ($difference -lt $limit -and $firstText[$difference] -ceq $secondText[$difference]) { $difference++ }
            throw "Renderer output differs at character $difference (lengths $($firstText.Length), $($secondText.Length))."
        }
        $first | Should -Match '&lt;script&gt;'
        $first | Should -Match '&#124;'
        $first | Should -Not -Match '<script>'
    }

    It 'rejects a report changed after publisher hashing' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'tampered')
        Add-Content -LiteralPath $fixture.Report -Value ' '
        { Invoke-ClaimsDocumentFixture $fixture } | Should -Throw '*SHA-256 mismatch*'
    }

    It 'rejects a supplied report without an evidence mapping and a publisher reference-pin mismatch' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'metadata')
        { Invoke-ClaimsDocumentFixture $fixture -Linux '' } |
            Should -Throw '*declares a Linux report, but no report was supplied*'
        $fixture.Publisher.candidates.Remove('Linux')
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        { Invoke-ClaimsDocumentFixture $fixture } | Should -Throw '*without publisher evidence metadata*'

        $fixture.Publisher.referencePin = 'b' * 40
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        { Invoke-ClaimsDocumentFixture $fixture -Linux '' } | Should -Throw '*does not match the canonical pin*'
    }

    It 'keeps NotRun outcomes unlinked and rejects evidence mapped to filtered NotRun rows or the wrong stage' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'notrun')
        $notRunRow = $fixture.Rows | Where-Object Id -CEQ 'T001'
        $notRunRow.Result = 'NotRun'
        ConvertTo-Json -InputObject $fixture.Rows -Depth 5 | Set-Content -LiteralPath $fixture.Report -Encoding utf8
        $fixture.Publisher.candidates.Linux.reportSha256 =
            (Get-FileHash -LiteralPath $fixture.Report -Algorithm SHA256).Hash.ToLowerInvariant()
        $firstId = $notRunRow.Id
        $fixture.Publisher.candidates.Linux.results.Remove($firstId)
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8

        $document = Invoke-ClaimsDocumentFixture $fixture
        $document | Should -Match '\| Unavailable \| Not run \| Unavailable \| Unavailable \|'
        $fixture.Publisher.candidates.Linux.results[$firstId] = [ordered]@{
            jobId = 789011
            attempt = 1
            jobName = 'Reference retrieval (linux-x64)'
            evidenceUrl = "https://github.com/$claimRepository/actions/runs/123456/job/789011"
        }
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        { Invoke-ClaimsDocumentFixture $fixture } | Should -Throw "*NotRun result $firstId cannot have job evidence*"

        $notRunRow.Result = 'Passed'
        $fixture.Publisher.candidates.Linux.results[$firstId].jobName = 'Compatibility (linux-x64)'
        ConvertTo-Json -InputObject $fixture.Rows -Depth 5 | Set-Content -LiteralPath $fixture.Report -Encoding utf8
        $fixture.Publisher.candidates.Linux.reportSha256 =
            (Get-FileHash -LiteralPath $fixture.Report -Algorithm SHA256).Hash.ToLowerInvariant()
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        { Invoke-ClaimsDocumentFixture $fixture } | Should -Throw '*mapped to the wrong producing job*'
    }

    It 'rejects duplicate IDs, report definitions inconsistent with discovery, and job URLs for another run' {
        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'inconsistent')
        $duplicate = @($fixture.Rows) + @($fixture.Rows[0])
        ConvertTo-Json -InputObject $duplicate -Depth 5 | Set-Content -LiteralPath $fixture.Report -Encoding utf8
        $fixture.Publisher.candidates.Linux.reportSha256 =
            (Get-FileHash -LiteralPath $fixture.Report -Algorithm SHA256).Hash.ToLowerInvariant()
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        { Invoke-ClaimsDocumentFixture $fixture } | Should -Throw '*Duplicate test ID*'

        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'definition-mismatch')
        $fixture.Rows[0].Line++
        ConvertTo-Json -InputObject $fixture.Rows -Depth 5 | Set-Content -LiteralPath $fixture.Report -Encoding utf8
        $fixture.Publisher.candidates.Linux.reportSha256 =
            (Get-FileHash -LiteralPath $fixture.Report -Algorithm SHA256).Hash.ToLowerInvariant()
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        { Invoke-ClaimsDocumentFixture $fixture } | Should -Throw '*Inconsistent Line*'

        $fixture = New-ClaimsDocumentFixture (Join-Path $TestDrive 'wrong-job')
        $firstId = $claimTests[0].TestId
        $fixture.Publisher.candidates.Linux.results[$firstId].evidenceUrl =
            "https://github.com/$claimRepository/actions/runs/999999/job/$($fixture.Publisher.candidates.Linux.results[$firstId].jobId)"
        ConvertTo-Json -InputObject $fixture.Publisher -Depth 8 | Set-Content -LiteralPath $fixture.Metadata -Encoding utf8
        { Invoke-ClaimsDocumentFixture $fixture } | Should -Throw '*does not identify its declared Test run and job*'
    }
}
