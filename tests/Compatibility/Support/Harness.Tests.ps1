param(
    [string] $Application,
    [string] $Python,
    [string] $Upstream
)

Describe 'Compatibility harness' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'Discovery.ps1')
        . (Join-Path $PSScriptRoot 'Export.ps1')
        . (Join-Path $PSScriptRoot 'Preparation.ps1')
        . (Join-Path $PSScriptRoot '..\..\Pester\Support\TestProcess.ps1')
        $harnessRunner = Join-Path $PSScriptRoot '..\Invoke-CompatibilityTests.ps1'
        $harnessWork = Join-Path $PSScriptRoot "..\..\..\TestResults\compatibility-harness-$([guid]::NewGuid().ToString('N'))"
        $null = New-Item -ItemType Directory -Path $harnessWork
        $harnessApplication = if ($Application) { (Resolve-Path -LiteralPath $Application).Path } else { $null }
        $harnessPython = if ($Python) { (Resolve-Path -LiteralPath $Python).Path } else { $null }
        $harnessUpstream = if ($Upstream) { (Resolve-Path -LiteralPath $Upstream).Path } else { $null }
    }

    AfterAll {
        if ($harnessWork -and (Test-Path -LiteralPath $harnessWork)) {
            Remove-Item -LiteralPath $harnessWork -Recurse -Force
        }
    }

    Context 'Local compatibility preparation' {
        BeforeEach {
            Mock Get-Command {
                param($Name)
                $command = @($Name)[0]
                [pscustomobject]@{ Source = (Join-Path $TestDrive "$command-first") }
                [pscustomobject]@{ Source = (Join-Path $TestDrive "$command-second") }
            } -ParameterFilter { @($Name)[0] -in @('python', 'python3', 'git') }
        }

        It 'creates separate owned run directories and defaults the reference beneath each run' {
            Mock Publish-CompatibilityApplication { param($Directory) Join-Path $Directory 'candidate' }
            $first = Initialize-CompatibilityLocalRun -Implementation Both
            $second = Initialize-CompatibilityLocalRun -Implementation Both
            try {
                $first.OutputDirectory | Should -Not -Be $second.OutputDirectory
                foreach ($run in $first, $second) {
                    $run.OutputDirectory | Should -Exist
                    $run.ReferenceDirectory | Should -Be (Join-Path $run.OutputDirectory 'reference')
                    $run.ReferenceDirectory | Should -Not -Exist
                    $run.Application | Should -Be (Join-Path $run.OutputDirectory 'native\candidate')
                    $pythonCommand = if ($IsWindows) { 'python' } else { 'python3' }
                    $run.Python | Should -Be (Get-Command $pythonCommand -CommandType Application | Select-Object -First 1).Source
                }
                Should -Invoke Publish-CompatibilityApplication -Times 2 -Exactly
            }
            finally {
                Remove-Item -LiteralPath $first.OutputDirectory -Recurse -Force
                Remove-Item -LiteralPath $second.OutputDirectory -Recurse -Force
            }
        }

        It 'honors explicit native and directory overrides without publishing or overwriting artifacts' {
            Mock Publish-CompatibilityApplication { throw 'An explicit candidate must not be rebuilt.' }
            $application = Join-Path $TestDrive 'candidate'
            'owned fixture' | Set-Content -LiteralPath $application
            $output = Join-Path $TestDrive 'prepared'
            $reference = Join-Path $TestDrive 'reference'
            $run = Initialize-CompatibilityLocalRun -Application $application -OutputDirectory $output `
                -ReferenceDirectory $reference -Implementation DotReticulum
            $run.Application | Should -Be $application
            $run.OutputDirectory | Should -Be $output
            $run.ReferenceDirectory | Should -Be $reference
            { Initialize-CompatibilityLocalRun -OutputDirectory $output -Implementation Both } |
                Should -Throw '*Comparison directory must be fresh*'
            $null = New-Item -ItemType Directory -Path $reference
            { Initialize-CompatibilityLocalRun -OutputDirectory (Join-Path $TestDrive 'other') `
                -ReferenceDirectory $reference -Implementation Both } | Should -Throw '*Reference directory must be fresh*'
            Should -Invoke Publish-CompatibilityApplication -Times 0 -Exactly
        }

        It 'rejects invalid preparation modes before publishing and preserves native build failures' {
            Mock Publish-CompatibilityApplication { throw 'Native candidate publication failed (exit 7).' }
            $upstreamOnly = Initialize-CompatibilityLocalRun -Implementation Upstream -OutputDirectory (Join-Path $TestDrive 'upstream-only')
            $upstreamOnly.Application | Should -BeNullOrEmpty
            $upstreamOnly.ReferenceDirectory | Should -Not -Exist
            $dll = Join-Path $TestDrive 'candidate.dll'
            'owned fixture' | Set-Content -LiteralPath $dll
            { Initialize-CompatibilityLocalRun -Application $dll -Implementation Both } | Should -Throw '*not a managed DLL*'
            Should -Invoke Publish-CompatibilityApplication -Times 0 -Exactly
            $output = Join-Path $TestDrive 'failed-publish'
            { Initialize-CompatibilityLocalRun -OutputDirectory $output -Implementation Both } |
                Should -Throw '*publication failed*'
            Should -Invoke Publish-CompatibilityApplication -Times 1 -Exactly
            (Join-Path $output 'reference\reference-provenance.json') | Should -Not -Exist
        }

        It 'rejects disabling provisioning during automatic preparation without creating reports' {
            $output = Join-Path $harnessWork 'contradictory-preparation'
            $result = Invoke-TestProcess pwsh @('-NoProfile', '-File', $harnessRunner,
                '-Prepare', '-ProvisionReference:$false', '-OutputDirectory', $output)
            $result.Code | Should -Be 1
            $result.Error | Should -Match 'requires reference provisioning'
            $output | Should -Not -Exist
        }

        It 'rejects provisioning into an existing reference or before a staged run without creating reports' {
            $application = Join-Path $TestDrive 'provisioning-candidate'
            'fixture' | Set-Content -LiteralPath $application
            $reference = Join-Path $harnessWork 'existing-reference'
            $null = New-Item -ItemType Directory -Path $reference
            $output = Join-Path $harnessWork 'existing-reference-output'
            $result = Invoke-TestProcess pwsh @('-NoProfile', '-File', $harnessRunner, '-Application', $application,
                '-Implementation', 'DotReticulum', '-ProvisionReference', '-ReferenceDirectory', $reference, '-OutputDirectory', $output)
            $result.Code | Should -Be 1
            $result.Error | Should -Match 'requires a fresh -ReferenceDirectory'
            $output | Should -Not -Exist
            @(Get-ChildItem -LiteralPath $reference -Force).Count | Should -Be 0
            $staged = Invoke-TestProcess pwsh @('-NoProfile', '-File', $harnessRunner, '-Application', $application,
                '-Implementation', 'DotReticulum', '-ProvisionReference', '-ReferenceDirectory', (Join-Path $harnessWork 'staged-reference'),
                '-OutputDirectory', $output, '-Stage', 'Remaining')
            $staged.Code | Should -Be 1
            $staged.Error | Should -Match 'already provisioned reference'
            $output | Should -Not -Exist
            (Join-Path $harnessWork 'staged-reference') | Should -Not -Exist
        }
    }

    Context 'Reference gateway configuration' {
        BeforeAll {
            . (Join-Path $PSScriptRoot 'Reference.ps1')
        }

        It 'configures each gateway as a separate TCP interface and records its port' {
            $network = New-ReferenceGatewayConfiguration -Gateway 'first.example', 'second.example', 'third.example' -Port 4242
            @($network.Gateways).Count | Should -Be 3
            $network.Gateways[0].host | Should -BeExactly 'first.example'
            $network.Gateways[1].host | Should -BeExactly 'second.example'
            $network.Gateways[2].host | Should -BeExactly 'third.example'
            @($network.Gateways | Where-Object port -NE 4242).Count | Should -Be 0
            $network.Configuration | Should -Match '(?m)^  \[\[CI gateway 1\]\]$'
            $network.Configuration | Should -Match '(?m)^    target_host = first\.example$'
            $network.Configuration | Should -Match '(?m)^  \[\[CI gateway 2\]\]$'
            $network.Configuration | Should -Match '(?m)^    target_host = second\.example$'
            $network.Configuration | Should -Match '(?m)^  \[\[CI gateway 3\]\]$'
            $network.Configuration | Should -Match '(?m)^    target_host = third\.example$'
            ([regex]::Matches($network.Configuration, '(?m)^    type = TCPClientInterface$')).Count | Should -Be 3
        }

        It 'allows a single gateway and rejects malformed or duplicate gateways' {
            $network = New-ReferenceGatewayConfiguration -Gateway 'first.example'
            @($network.Gateways).Count | Should -Be 1
            $network.Configuration | Should -Not -Match 'CI gateway 2'
            { New-ReferenceGatewayConfiguration -Gateway 'first.example', 'bad/gateway' } |
                Should -Throw '*Gateway must be a DNS hostname or IPv4 address*'
            { New-ReferenceGatewayConfiguration -Gateway 'first.example', 'second.example', 'FIRST.EXAMPLE' } |
                Should -Throw '*gateways must be distinct*'
            { New-ReferenceGatewayConfiguration -Gateway @() } | Should -Throw
            { New-ReferenceGatewayConfiguration -Gateway 'first.example', '' } | Should -Throw
        }


        It 'hides routine route chatter on success while retaining complete diagnostics and warnings' {
            $directory = Join-Path $TestDrive 'quiet-fetch'
            $null = New-Item -ItemType Directory -Path $directory
            $stdout = "Received 42 bundle bytes over Reticulum`n"
            $stderr = @(
                'Resolving path and establishing link...'
                "Path request for $('a' * 32) on TcpClientPacketInterface"
                "Destination $('b' * 32) is now 11 hops away on TcpClientPacketInterface"
                'A real warning'
            ) -join "`n"
            $visible = (Write-ReferenceFetchDiagnostics -Output $stdout -ErrorOutput $stderr `
                -Directory $directory 6>&1 | Out-String)
            $visible | Should -Match 'Received 42 bundle bytes'
            $visible | Should -Match 'A real warning'
            $visible | Should -Not -Match 'Path request for|hops away'
            (Get-Content -LiteralPath (Join-Path $directory 'native-fetch-stderr.txt') -Raw) |
                Should -BeExactly $stderr
        }

        It 'hides routine route chatter on failure while retaining errors and complete diagnostics' {
            $directory = Join-Path $TestDrive 'failed-fetch'
            $null = New-Item -ItemType Directory -Path $directory
            $stdout = "Destination $('b' * 32) is now 1 hop away on TcpClientPacketInterface`nFetch failed"
            $stderr = "Path request for $('a' * 32) on TcpClientPacketInterface`nUnable to establish link"
            $visible = (Write-ReferenceFetchDiagnostics -Output $stdout -ErrorOutput $stderr -Directory $directory 6>&1 | Out-String)
            $visible | Should -Not -Match 'Path request for|hop away'
            $visible | Should -Match 'Fetch failed'
            $visible | Should -Match 'Unable to establish link'
            (Get-Content -LiteralPath (Join-Path $directory 'native-fetch-stdout.txt') -Raw) | Should -BeExactly $stdout
            (Get-Content -LiteralPath (Join-Path $directory 'native-fetch-stderr.txt') -Raw) | Should -BeExactly $stderr
        }
    }

    Context 'Reference provisioning and manual hosted tools' {
        BeforeAll {
            . (Join-Path $PSScriptRoot 'Reference.ps1')
            $testsRoot = Join-Path $PSScriptRoot '..\..'
            $receiveScript = Join-Path $testsRoot 'Receive-Reference.ps1'
            $saveScript = Join-Path $testsRoot 'Save-ReferenceSource.ps1'
            $initializeScript = Join-Path $testsRoot 'Initialize-Reference.ps1'
            $fixtureApplication = Join-Path $TestDrive 'hosted-candidate'
            'fixture' | Set-Content -LiteralPath $fixtureApplication
        }

        It 'refuses hosted retrieval under CI before creating directories or contacting the network' {
            $cases = @(
                @{ Name = 'actions'; Environment = @{ GITHUB_ACTIONS = 'true'; CI = $null } }
                @{ Name = 'ci'; Environment = @{ GITHUB_ACTIONS = $null; CI = 'true' } }
                @{ Name = 'ci-numeric'; Environment = @{ GITHUB_ACTIONS = $null; CI = '1' } }
            )
            foreach ($case in $cases) {
                $directory = Join-Path $TestDrive "hosted-$($case.Name)"
                $result = Invoke-TestProcess pwsh @('-NoProfile', '-File', $receiveScript, '-Application', $fixtureApplication,
                    '-Directory', $directory) -Environment $case.Environment
                $result.Code | Should -Not -Be 0
                $errorText = $result.Error -replace '\x1b\[[0-9;]*m', '' -replace '\s+', ' '
                $errorText | Should -Match 'refuses to run under CI'
                $directory | Should -Not -Exist
            }
        }

        It 'does not treat a false CI variable as automated and keeps the manual tool''s fresh-directory guard' {
            $directory = Join-Path $TestDrive 'hosted-existing'
            $null = New-Item -ItemType Directory -Path $directory
            $result = Invoke-TestProcess pwsh @('-NoProfile', '-File', $receiveScript, '-Application', $fixtureApplication,
                '-Directory', $directory) -Environment @{ GITHUB_ACTIONS = $null; CI = 'false' }
            $result.Code | Should -Not -Be 0
            $errorText = $result.Error -replace '\x1b\[[0-9;]*m', '' -replace '\s+', ' '
            $errorText | Should -Not -Match 'refuses to run under CI'
            $errorText | Should -Match 'Fetch directory must be fresh'
            @(Get-ChildItem -LiteralPath $directory -Force).Count | Should -Be 0
        }

        It 'rejects a missing persistent client identity before creating the manual fetch directory' {
            $directory = Join-Path $TestDrive 'hosted-missing-identity'
            $result = Invoke-TestProcess pwsh @('-NoProfile', '-File', $receiveScript, '-Application', $fixtureApplication,
                '-Directory', $directory, '-ClientIdentity', (Join-Path $TestDrive 'absent-identity')) `
                -Environment @{ GITHUB_ACTIONS = $null; CI = $null }
            $result.Code | Should -Not -Be 0
            $result.Error | Should -Match 'ClientIdentity must be an existing identity file'
            $directory | Should -Not -Exist
        }

        It 'presents the supplied persistent identity as the client link identity' {
            $identity = Join-Path $TestDrive 'persistent-identity'
            [IO.File]::WriteAllBytes($identity, [byte[]](1..64))
            $directory = Join-Path $TestDrive 'identity-copy'
            $null = New-Item -ItemType Directory -Path $directory
            # git rejects the rngit subcommand, so the fetch fails after the identity is placed.
            $git = (Get-Command git -CommandType Application | Select-Object -First 1).Source
            $script = ". '$((Join-Path $testsRoot 'Pester\Support\TestProcess.ps1').Replace("'", "''"))'; " +
                ". '$((Join-Path $testsRoot 'Compatibility\Support\Reference.ps1').Replace("'", "''"))'; " +
                "Invoke-ReferenceGitFetch -Url 'rns://00000000000000000000000000000000/g/r.git' -Repository '$($directory.Replace("'", "''"))' " +
                "-Directory '$($directory.Replace("'", "''"))' -Configuration 'x' -Application '$($git.Replace("'", "''"))' " +
                "-ClientIdentity '$($identity.Replace("'", "''"))' -TimeoutSeconds 30"
            $result = Invoke-TestProcess pwsh @('-NoProfile', '-Command', $script)
            $result.Code | Should -Not -Be 0
            $result.Error | Should -Match 'Native rngit fetch failed'
            $copied = Join-Path $directory 'config\client_identity'
            $copied | Should -Exist
            (Get-FileHash -LiteralPath $copied).Hash | Should -BeExactly (Get-FileHash -LiteralPath $identity).Hash
        }

        It 'rejects a reused source directory and a source lacking the pin without writing provenance' {
            $existing = Join-Path $TestDrive 'source-existing'
            $null = New-Item -ItemType Directory -Path $existing
            $reused = Invoke-TestProcess pwsh @('-NoProfile', '-File', $saveScript, '-Directory', $existing)
            $reused.Code | Should -Not -Be 0
            $reused.Error | Should -Match 'must be fresh'
            @(Get-ChildItem -LiteralPath $existing -Force).Count | Should -Be 0
            $empty = Join-Path $TestDrive 'empty-source.git'
            (Invoke-TestProcess git @('init', '--bare', $empty)).Code | Should -Be 0
            $directory = Join-Path $TestDrive 'source-without-pin'
            $missing = Invoke-TestProcess pwsh @('-NoProfile', '-File', $saveScript, '-Directory', $directory, '-Url', $empty)
            $missing.Code | Should -Not -Be 0
            $missing.Error | Should -Match 'Git failed'
            (Join-Path $directory 'reference-provenance.json') | Should -Not -Exist
            (Join-Path $directory 'reference.bundle') | Should -Not -Exist
        }

        It 'validates mirror provenance against the canonical pin, tree and bundle digest before cloning' {
            $source = Join-Path $TestDrive 'initialize-source'
            $null = New-Item -ItemType Directory -Path $source
            $bundle = Join-Path $source 'reference.bundle'
            'not a bundle' | Set-Content -LiteralPath $bundle
            $valid = [ordered]@{
                source = 'github-mirror'; pin = Get-CompatibilityReferenceRevision; pinTree = Get-CompatibilityReferenceTree
                bundleSha256 = (Get-FileHash -LiteralPath $bundle -Algorithm SHA256).Hash
                publisherAuthenticated = $false; hostedNodeContacted = $false
            }
            $invalid = @(
                @{ Name = 'tree'; Field = 'pinTree'; Value = '0' * 40 }
                @{ Name = 'digest'; Field = 'bundleSha256'; Value = 'F' * 64 }
                @{ Name = 'pin'; Field = 'pin'; Value = '1' * 40 }
            )
            foreach ($case in $invalid) {
                $provenance = [ordered]@{} + $valid
                $provenance[$case.Field] = $case.Value
                $path = Join-Path $source "$($case.Name).json"
                $provenance | ConvertTo-Json | Set-Content -LiteralPath $path
                $directory = Join-Path $TestDrive "initialize-$($case.Name)"
                $result = Invoke-TestProcess pwsh @('-NoProfile', '-File', $initializeScript, '-Bundle', $bundle,
                    '-Provenance', $path, '-Directory', $directory)
                $result.Code | Should -Not -Be 0
                $result.Error | Should -Match 'pin, pinned tree or bundle digest is invalid'
                $directory | Should -Not -Exist
            }
            # Mirror provenance carries no network transfer evidence; validation must accept it and reach Git.
            $path = Join-Path $source 'valid.json'
            $valid | ConvertTo-Json | Set-Content -LiteralPath $path
            $directory = Join-Path $TestDrive 'initialize-valid'
            $accepted = Invoke-TestProcess pwsh @('-NoProfile', '-File', $initializeScript, '-Bundle', $bundle,
                '-Provenance', $path, '-Directory', $directory)
            $accepted.Code | Should -Not -Be 0
            $accepted.Error | Should -Not -Match 'is invalid'
            $accepted.Error | Should -Match 'Reference bundle clone failed'
            (Join-Path $directory 'venv') | Should -Not -Exist
        }
    }
    Context 'Compatibility discovery contracts' {
        It 'includes every claim test file in both discovery and execution containers' {
            $metadata = @(Get-CompatibilityDiscovery)
            $expected = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '..\Claims') -Filter '*.Tests.ps1' -File |
                ForEach-Object { "tests/Compatibility/Claims/$($_.Name)" } | Sort-Object)
            $actual = @($metadata.File | Sort-Object -Unique)
            $actual | Should -Be $expected
        }

        It 'rejects a suite with no discovered tests' {
            { Get-CompatibilityTestMetadata @() } | Should -Throw '*No compatibility tests*'
        }

        It 'discovers all real tests and exposes uncovered catalog claims without executing anything' {
            $metadata = @(Get-CompatibilityDiscovery)
            $claims = @(Get-CompatibilityClaims)
            $rows = @(& (Join-Path $PSScriptRoot '..\Get-CompatibilityTests.ps1') -IncludeUncoveredClaims)
            @($rows | Where-Object TestId).Count | Should -Be $metadata.Count
            @($rows | Where-Object { !$_.TestId }).Count | Should -Be @($claims | Where-Object id -NotIn $metadata.ClaimId).Count
            @($rows | Where-Object { $_.PSObject.Properties.Name -contains 'Result' }).Count | Should -Be 0
            @($rows | Where-Object TestId | Select-Object -ExpandProperty TestId -Unique).Count | Should -Be $metadata.Count
        }

        It 'joins quoted claim text and file-line citations without conflating them with test names' {
            $rows = @(& (Join-Path $PSScriptRoot '..\Get-CompatibilityTests.ps1') -IncludeUncoveredClaims)
            $catalog = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\catalog.json') -Raw | ConvertFrom-Json
            foreach ($claim in $catalog.claims) {
                $joined = @($rows | Where-Object ClaimId -EQ $claim.id)
                $joined.Count | Should -BeGreaterThan 0
                foreach ($row in $joined) {
                    $row.Claim | Should -BeExactly $claim.claim
                    $row.Citation | Should -BeExactly "$($claim.citation.path):$($claim.citation.lines)"
                    $row.PSObject.Properties.Name | Should -Contain 'CitationUri'
                    if ($claim.citation.PSObject.Properties['uri']) {
                        $row.CitationUri | Should -BeExactly $claim.citation.uri
                    }
                    else { $row.CitationUri | Should -BeNullOrEmpty }
                    $row.PSObject.Properties.Name | Should -Not -Contain 'UpstreamCitation'
                    $row.PSObject.Properties.Name | Should -Not -Contain 'Citations'
                    $claim.citation | Should -Not -BeOfType ([array])
                    if ($row.TestId) { $row.Name | Should -Not -BeNullOrEmpty }
                    else { $row.Name | Should -BeNullOrEmpty }
                }
            }
        }

        It 'rejects duplicate stable test IDs' {
            $tests = @(Get-CompatibilityDiscovery)
            { Get-CompatibilityTestMetadata @($tests[0].Test, $tests[0].Test) } | Should -Throw '*Duplicate test ID*'
        }

        It 'rejects missing stable test IDs' {
            $test = (Get-CompatibilityDiscovery)[0].Test
            $test.Tag = @('C001')
            { Get-CompatibilityTestMetadata @($test) } | Should -Throw '*requires exactly one stable Tnnn*'
        }

        It 'rejects unknown claim IDs' {
            $test = (Get-CompatibilityDiscovery)[0].Test
            $test.Tag = @('T001', 'C999')
            { Get-CompatibilityTestMetadata @($test) } | Should -Throw '*known Cnnn*'
        }

        It 'verifies quoted claims at their exact source lines and rejects a stale citation' {
            $source = Join-Path $TestDrive 'citation-source'
            $null = New-Item -ItemType Directory -Path $source
            @('Other text', '- Exact upstream claim', 'Another line') |
                Set-Content -LiteralPath (Join-Path $source 'README.md')
            $catalog = Join-Path $source 'catalog.json'
            $claim = @{ id = 'C001'; claim = 'Exact upstream claim'; citation = @{ path = 'README.md'; lines = '2' } }
            @{ claims = @($claim) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $catalog
            { Assert-CompatibilitySourceCitations $source $catalog } | Should -Not -Throw
            $claim.citation.lines = '1'
            @{ claims = @($claim) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $catalog
            { Assert-CompatibilitySourceCitations $source $catalog } | Should -Throw '*not a verbatim excerpt*'
        }

        It 'rejects multiple citation objects instead of selecting an arbitrary source' {
            $catalog = Join-Path $TestDrive 'multiple-citations.json'
            @{ claims = @(@{
                id = 'C001'; claim = 'Exact upstream claim'
                citation = @(@{ path = 'README.md'; lines = '2' }, @{ path = 'README.md'; lines = '3' })
            }) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $catalog
            { Get-CompatibilityClaims $catalog } | Should -Throw '*one file/line citation*'
        }
    }

    Context 'Compatibility runner failure and candidate isolation' {
        It 'records actual Pester failures rather than success when the reference is absent' {
            if (!$harnessApplication) { Set-ItResult -Skipped -Because 'Supply a published native -Application.'; return }
            $directory = Join-Path $harnessWork 'missing-reference'
            $result = Invoke-TestProcess pwsh @('-NoProfile', '-File', $harnessRunner, '-Application', $harnessApplication,
                '-Implementation', 'DotReticulum', '-Python', '', '-Upstream', '', '-OutputDirectory', $directory, '-NoJobSummary')
            $result.Code | Should -Be 1
            $rows = @(Get-Content -LiteralPath (Join-Path $directory 'compatibility.json') -Raw | ConvertFrom-Json)
            $rows.Count | Should -Be @(Get-CompatibilityDiscovery).Count
            @($rows | Where-Object Result -EQ Passed).Count | Should -Be 0
            @($rows | Where-Object Result -EQ Failed).Count | Should -BeGreaterThan 0
            (Join-Path $directory 'DotReticulum.nunit.xml') | Should -Exist
            (Join-Path $directory 'upstream.json') | Should -Not -Exist
        }

        It 'preserves failed retrieval and all dependent Pester results without success-shaped provenance' {
            if (!$harnessApplication) { Set-ItResult -Skipped -Because 'Supply a published native -Application.'; return }
            $directory = Join-Path $harnessWork 'failed-retrieval'
            $reference = Join-Path $harnessWork 'unprovisioned'
            $null = New-Item -ItemType Directory -Path $reference
            $result = Invoke-TestProcess pwsh @('-NoProfile', '-File', $harnessRunner, '-Application', $harnessApplication,
                '-Implementation', 'DotReticulum', '-Python', '', '-Upstream', '', '-ReferenceDirectory', $reference,
                '-OutputDirectory', $directory, '-NoJobSummary') -TimeoutSeconds 300
            $result.Code | Should -Be 1
            $rows = @(Get-Content -LiteralPath (Join-Path $directory 'compatibility.json') -Raw | ConvertFrom-Json)
            $rows.Count | Should -Be @(Get-CompatibilityDiscovery).Count
            ($rows | Where-Object Id -EQ T001).Result | Should -BeExactly Failed
            @($rows | Where-Object Result -EQ Passed).Count | Should -Be 0
            (Join-Path $reference 'reference-provenance.json') | Should -Not -Exist
            (Join-Path $directory 'DotReticulum\retrieval-provenance.json') | Should -Not -Exist
        }

        It 'runs only T001 during the retrieval stage, failing it explicitly for an unprovisioned reference' {
            $application = Join-Path $TestDrive 'retrieval-candidate'
            'fixture' | Set-Content -LiteralPath $application
            $directory = Join-Path $harnessWork 'retrieval-stage'
            $reference = Join-Path $harnessWork 'retrieval-stage-reference'
            $null = New-Item -ItemType Directory -Path $reference
            $result = Invoke-TestProcess pwsh @('-NoProfile', '-File', $harnessRunner, '-Application', $application,
                '-Implementation', 'DotReticulum', '-Python', '', '-Upstream', '', '-ReferenceDirectory', $reference,
                '-OutputDirectory', $directory, '-Stage', 'Retrieval', '-NoJobSummary') -TimeoutSeconds 120
            $result.Code | Should -Be 1
            ($result.Output + $result.Error) | Should -Match 'provisioned reference is missing'
            $rows = @(Get-Content -LiteralPath (Join-Path $directory 'compatibility.json') -Raw | ConvertFrom-Json)
            ($rows | Where-Object Id -EQ T001).Result | Should -BeExactly Failed
            @($rows | Where-Object { $_.Id -ne 'T001' -and $_.Result -ne 'NotRun' }).Count | Should -Be 0
            (Join-Path $directory 'DotReticulum\retrieval-provenance.json') | Should -Not -Exist
        }

        It 'excludes T001 from the remaining stage even when reference prerequisites are missing' {
            if (!$harnessApplication) { Set-ItResult -Skipped -Because 'Supply a published native -Application.'; return }
            $directory = Join-Path $harnessWork 'remaining-stage'
            $result = Invoke-TestProcess pwsh @('-NoProfile', '-File', $harnessRunner, '-Application', $harnessApplication,
                '-Implementation', 'DotReticulum', '-Python', '', '-Upstream', '', '-OutputDirectory', $directory,
                '-Stage', 'Remaining', '-NoJobSummary')
            $result.Code | Should -Be 1
            $rows = @(Get-Content -LiteralPath (Join-Path $directory 'compatibility.json') -Raw | ConvertFrom-Json)
            ($rows | Where-Object Id -EQ T001).Result | Should -BeExactly NotRun
            @($rows | Where-Object { $_.Id -ne 'T001' -and $_.Result -eq 'Failed' }).Count | Should -BeGreaterThan 0
        }

        It 'retains a real case failure and continues unrelated cases for both candidates' {
            if (!$harnessApplication -or !$harnessPython -or !$harnessUpstream) {
                Set-ItResult -Skipped -Because 'Supply -Application, -Python and -Upstream to exercise real candidates.'
                return
            }
            foreach ($candidate in 'DotReticulum', 'Upstream') {
                $directory = Join-Path $harnessWork "case-failure-$candidate"
                $null = New-Item -ItemType Directory -Path (Join-Path $directory 'T002') -Force
                $context = @{
                    Application = $harnessApplication; Python = $harnessPython; Upstream = $harnessUpstream
                    Revision = Get-CompatibilityReferenceRevision
                    Implementation = $candidate; OutputDirectory = $directory
                }
                $configuration = New-CompatibilityConfiguration $context
                $configuration.Run.Container = @(New-PesterContainer -Path (Join-Path $PSScriptRoot '..\Claims\Addressing.Tests.ps1') -Data @{ Context = $context })
                $result = Invoke-Pester -Configuration $configuration
                $path = Join-Path $directory 'results.json'
                Export-CompatibilityResults $result $context.Revision $path
                $rows = @(Get-Content -LiteralPath $path -Raw | ConvertFrom-Json)
                ($rows | Where-Object Id -EQ T002).Result | Should -BeExactly Failed
                ($rows | Where-Object Id -EQ T003).Result | Should -BeExactly Passed
            }
        }

        It 'runs an upstream-only baseline without creating native records' {
            if (!$harnessPython -or !$harnessUpstream) {
                Set-ItResult -Skipped -Because 'Supply the verified -Python and -Upstream reference.'
                return
            }
            $directory = Join-Path $harnessWork 'baseline-only'
            $result = Invoke-TestProcess pwsh @('-NoProfile', '-File', $harnessRunner, '-Implementation', 'Upstream',
                '-Python', $harnessPython, '-Upstream', $harnessUpstream, '-OutputDirectory', $directory, '-NoJobSummary') -TimeoutSeconds 300
            $result.Code | Should -Be 0 -Because "$($result.Error) $($result.Output)"
            (Join-Path $directory 'compatibility.json') | Should -Not -Exist
            $rows = @(Get-Content -LiteralPath (Join-Path $directory 'upstream.json') -Raw | ConvertFrom-Json)
            $expectedSkipped = if ($IsWindows) { 2 } else { 1 }
            @($rows | Where-Object Result -EQ Passed).Count | Should -Be (@(Get-CompatibilityDiscovery).Count - $expectedSkipped)
            ($rows | Where-Object Id -EQ T001).Result | Should -BeExactly Skipped
            ($rows | Where-Object Id -EQ T057).Result | Should -BeExactly $(if ($IsWindows) { 'Skipped' } else { 'Passed' })
            (Join-Path $directory 'Upstream.nunit.xml') | Should -Exist
        }
    }
}
