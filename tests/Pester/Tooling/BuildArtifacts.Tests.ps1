BeforeAll {
    . (Join-Path $PSScriptRoot '..\Support\TestProcess.ps1')
    $pwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $resolver = Join-Path $PSScriptRoot '..\..\Resolve-TestBuild.ps1'
    $requestWriter = Join-Path $PSScriptRoot '..\..\New-TestRequest.ps1'
    $builtTests = Join-Path $PSScriptRoot '..\..\Invoke-BuiltTests.ps1'

    function gh([string] $Command, [string] $Endpoint) {
        throw "Unexpected unmocked GitHub request: $Command $Endpoint"
    }
}

Describe 'Cross-workflow Build selection' -Tag Tooling {
    BeforeEach {
        $script:savedOutput = $env:GITHUB_OUTPUT
        $script:savedSummary = $env:GITHUB_STEP_SUMMARY
        $script:savedEvent = $env:GITHUB_EVENT_NAME
        $script:savedRef = $env:GITHUB_REF
        $env:GITHUB_OUTPUT = Join-Path $TestDrive ("job-output-$([guid]::NewGuid().ToString('N'))")
        $env:GITHUB_STEP_SUMMARY = $null
        $script:run = @{
            id = 42; run_attempt = 1; path = '.github/workflows/build.yml'
            repository = @{ full_name = 'example/project' }; head_repository = @{ full_name = 'example/project' }
            event = 'push'; head_branch = 'main'; head_sha = 'a' * 40
            status = 'completed'; conclusion = 'success'; html_url = 'https://github.com/example/project/actions/runs/42'
        }

        $script:artifacts = @(
            foreach ($rid in 'linux-x64', 'osx-arm64', 'win-x64') {
                foreach ($kind in 'native', 'managed') { @{ name = "$kind-$rid"; expired = $false } }
            }
        )
        $script:producer = @{
            id = 84; run_attempt = 2; path = '.github/workflows/test-request.yml'
            repository = @{ full_name = 'example/project' }; head_repository = @{ full_name = 'example/project' }
            event = 'workflow_dispatch'; head_branch = 'main'; head_sha = 'c' * 40
            status = 'completed'; conclusion = 'success'
        }
        $script:requestData = @{ build_run_id = '42'; cadence = 'manual'; full_integration = $true; iterations = 2 }
        $script:requestFile = Join-Path $TestDrive 'test-request.json'
        $script:eventFile = Join-Path $TestDrive 'request-event.json'
        @{ workflow_run = @{ id = 84 } } | ConvertTo-Json | Set-Content -LiteralPath $script:eventFile
        $fixture = @{ Run = $script:run; Artifacts = $script:artifacts; Producer = $script:producer
            RequestArtifacts = @(@{ name = 'test-request-2'; expired = $false })
            Parents = @(@{ sha = 'c' * 40 }, @{ sha = 'a' * 40 })
            Jobs = @(foreach ($rid in 'linux-x64', 'osx-arm64', 'win-x64') { @{ name = "Build ($rid)"; conclusion = 'success' } })
            Runs = $null; ArtifactsByRun = @{} }
        $script:fixture = $fixture
        Mock gh ({
            param($Command, $Endpoint)
            $global:LASTEXITCODE = 0
            if ($Command -ne 'api') { throw 'Only API requests are expected.' }
            if ($Endpoint -like '*/runs/84/artifacts?*') { return (@{ artifacts = $fixture.RequestArtifacts } | ConvertTo-Json -Depth 5) }
            if ($Endpoint -like '*/runs/84') { return ($fixture.Producer | ConvertTo-Json -Depth 5) }
            if ($Endpoint -like '*/git/commits/*') { return (@{ parents = $fixture.Parents } | ConvertTo-Json -Depth 5) }
            if ($Endpoint -like '*/jobs?*') { return (@{ jobs = $fixture.Jobs } | ConvertTo-Json -Depth 5) }
            if ($Endpoint -match '/runs/(?<id>[0-9]+)/artifacts\?' -and $fixture.ArtifactsByRun.Contains($Matches.id)) {
                return (@{ artifacts = $fixture.ArtifactsByRun[$Matches.id] } | ConvertTo-Json -Depth 5)
            }
            if ($Endpoint -like '*/artifacts?*') { return (@{ artifacts = $fixture.Artifacts } | ConvertTo-Json -Depth 5) }
            if ($Endpoint -like '*/workflows/build.yml/runs?*') {
                return (@{ workflow_runs = @(if ($fixture.Runs) { $fixture.Runs } else { $fixture.Run }) } | ConvertTo-Json -Depth 5)
            }
            return ($fixture.Run | ConvertTo-Json -Depth 5)
        }.GetNewClosure())
    }

    AfterEach {
        $env:GITHUB_OUTPUT = $script:savedOutput
        $env:GITHUB_STEP_SUMMARY = $script:savedSummary
        $env:GITHUB_EVENT_NAME = $script:savedEvent
        $env:GITHUB_REF = $script:savedRef
    }

    It 'selects and records one complete successful main Build without rebuilding' {
        & $resolver -Repository example/project -EventPath ''
        Get-Content -LiteralPath $env:GITHUB_OUTPUT | Should -Contain 'run-id=42'
        Get-Content -LiteralPath $env:GITHUB_OUTPUT | Should -Contain "commit=$('a' * 40)"
        Get-Content -LiteralPath $env:GITHUB_OUTPUT | Should -Contain 'attested=true'
        Should -Invoke gh -Times 1 -Exactly -ParameterFilter { $Endpoint -eq 'repos/example/project/actions/runs/42' }
    }

    It 'resolves an explicit Build without event data under strict mode' {
        $selection = & {
            Set-StrictMode -Version Latest
            & $resolver -RunId 42 -Repository example/project -EventPath '' -PassThru
        }
        $selection.Commit | Should -BeExactly ('a' * 40)
        $selection.Attested | Should -BeTrue
    }

    It 'rejects <Problem> before exporting a producer' -ForEach @(
        @{ Problem = 'a foreign workflow'; Field = 'path'; Value = '.github/workflows/release.yml' }
        @{ Problem = 'a failed Build'; Field = 'conclusion'; Value = 'failure' }
        @{ Problem = 'an unfinished Build'; Field = 'status'; Value = 'in_progress' }
        @{ Problem = 'a non-main manual Build'; Field = 'head_branch'; Value = 'feature' }
        @{ Problem = 'an invalid source commit'; Field = 'head_sha'; Value = 'invalid' }
    ) {
        $script:run[$Field] = $Value
        { & $resolver -RunId 42 -Repository example/project -EventPath '' } | Should -Throw
    }

    It 'rejects a foreign producing repository even when the Build itself succeeded' {
        $script:run.repository.full_name = 'untrusted/fork'
        { & $resolver -RunId 42 -Repository example/project -EventPath '' } | Should -Throw '*running in this repository*'
    }

    It 'fails missing, expired or duplicate artifact inventory instead of selecting another run' -ForEach @('missing', 'expired', 'duplicate') {
        switch ($_) {
            missing { $script:fixture.Artifacts = $script:fixture.Artifacts[1..5] }
            expired { $script:fixture.Artifacts[0].expired = $true }
            duplicate { $script:fixture.Artifacts += $script:fixture.Artifacts[0] }
        }
        { & $resolver -RunId 42 -Repository example/project -EventPath '' } | Should -Throw '*exactly one unexpired*'
    }

    It 'accepts a Linux/Windows Build and reports macOS as intentionally absent' {
        $script:fixture.Jobs = @($script:fixture.Jobs | Where-Object name -CNE 'Build (osx-arm64)')
        $script:fixture.Artifacts = @($script:fixture.Artifacts | Where-Object name -NotLike '*-osx-arm64')
        $selection = & $resolver -RunId 42 -Repository example/project -EventPath '' -PassThru
        $selection.Rids | Should -Be @('linux-x64', 'win-x64')
        $selection.AbsentRids | Should -Be @('osx-arm64')
        $output = Get-Content -LiteralPath $env:GITHUB_OUTPUT
        $output | Should -Contain 'rids=linux-x64,win-x64'
        $output | Should -Contain 'absent-rids=osx-arm64'
        $platforms = (($output | Where-Object { $_ -like 'platforms=*' }) -replace '^platforms=', '') | ConvertFrom-Json
        @($platforms.include.rid) | Should -Be @('linux-x64', 'win-x64')
    }

    It 'keeps a three-platform Build unchanged' {
        & $resolver -RunId 42 -Repository example/project -EventPath ''
        $output = Get-Content -LiteralPath $env:GITHUB_OUTPUT
        $output | Should -Contain 'rids=linux-x64,win-x64,osx-arm64'
        $output | Should -Contain 'absent-rids='
        $platforms = (($output | Where-Object { $_ -like 'platforms=*' }) -replace '^platforms=', '') | ConvertFrom-Json
        @($platforms.include | ForEach-Object { "$($_.os)/$($_.rid)" }) |
            Should -Be @('ubuntu-latest/linux-x64', 'windows-latest/win-x64', 'macos-latest/osx-arm64')
    }

    It 'rejects <Problem>' -ForEach @(
        @{ Problem = 'an expected platform whose artifacts are missing'; Change = 'artifact'; Expected = '*exactly one unexpired*' }
        @{ Problem = 'artifacts for a platform the Build did not run'; Change = 'job'; Expected = '*osx-arm64*' }
        @{ Problem = 'a failed platform job'; Change = 'failed'; Expected = '*osx-arm64*' }
        @{ Problem = 'a Build without a mandatory platform'; Change = 'linux'; Expected = '*linux-x64*' }
        @{ Problem = 'a required platform absent from the Build'; Change = 'required'; Expected = '*osx-arm64*' }
    ) {
        $parameters = @{ RunId = 42; Repository = 'example/project'; EventPath = '' }
        switch ($Change) {
            artifact { $script:fixture.Artifacts = @($script:fixture.Artifacts | Where-Object name -CNE 'native-osx-arm64') }
            job { $script:fixture.Jobs = @($script:fixture.Jobs | Where-Object name -CNE 'Build (osx-arm64)') }
            failed { ($script:fixture.Jobs | Where-Object name -CEQ 'Build (osx-arm64)').conclusion = 'failure' }
            linux {
                $script:fixture.Jobs = @($script:fixture.Jobs | Where-Object name -CNE 'Build (linux-x64)')
                $script:fixture.Artifacts = @($script:fixture.Artifacts | Where-Object name -NotLike '*-linux-x64')
            }
            required {
                $script:fixture.Jobs = @($script:fixture.Jobs | Where-Object name -CNE 'Build (osx-arm64)')
                $script:fixture.Artifacts = @($script:fixture.Artifacts | Where-Object name -NotLike '*-osx-arm64')
                $parameters.RequireRid = 'osx-arm64'
            }
        }
        { & $resolver @parameters } | Should -Throw $Expected
        Test-Path -LiteralPath $env:GITHUB_OUTPUT | Should -BeFalse
    }

    It 'rejects a weekly-live request whose Build lacks macOS' {
        $script:producer.event = 'schedule'
        $script:requestData.cadence = 'weekly-live'
        $script:requestData.iterations = 1
        $script:requestData | ConvertTo-Json | Set-Content -LiteralPath $script:requestFile
        $script:fixture.Jobs = @($script:fixture.Jobs | Where-Object name -CNE 'Build (osx-arm64)')
        $script:fixture.Artifacts = @($script:fixture.Artifacts | Where-Object name -NotLike '*-osx-arm64')
        { & $resolver -Repository example/project -EventPath $script:eventFile -RequestPath $script:requestFile } |
            Should -Throw '*osx-arm64*'
    }

    It 'pins the triggering run and rejects a conflicting requested run' {
        $eventFile = Join-Path $TestDrive 'event.json'
        @{ workflow_run = @{ id = 42 } } | ConvertTo-Json | Set-Content -LiteralPath $eventFile
        { & $resolver -RunId 43 -Repository example/project -EventPath $eventFile } | Should -Throw '*triggering run*'
        & $resolver -Repository example/project -EventPath $eventFile
        Get-Content -LiteralPath $env:GITHUB_OUTPUT | Should -Contain 'run-id=42'
    }

    It 'allows same-repository PR feedback without treating it as attested main provenance' {
        $script:run.event = 'pull_request'
        $script:run.head_branch = 'feature'
        $eventFile = Join-Path $TestDrive 'pr-event.json'
        @{ workflow_run = @{ id = 42 } } | ConvertTo-Json | Set-Content -LiteralPath $eventFile
        & $resolver -Repository example/project -EventPath $eventFile
        Get-Content -LiteralPath $env:GITHUB_OUTPUT | Should -Contain 'attested=false'
    }

    It 'preserves <Kind> feedback only through read-only workflow_run execution' -ForEach @(
        @{ Kind = 'fork PR'; Event = 'pull_request'; HeadRepository = 'untrusted/fork' }
        @{ Kind = 'feature-branch Build'; Event = 'workflow_dispatch'; HeadRepository = 'example/project' }
    ) {
        $script:run.event = $Event
        $script:run.head_branch = 'feature'
        $script:run.head_repository.full_name = $HeadRepository
        $eventFile = Join-Path $TestDrive 'feedback-event.json'
        @{ workflow_run = @{ id = 42 } } | ConvertTo-Json | Set-Content -LiteralPath $eventFile
        & $resolver -Repository example/project -EventPath $eventFile
        Get-Content -LiteralPath $env:GITHUB_OUTPUT | Should -Contain 'attested=false'
        { & $resolver -RunId 42 -Repository example/project -EventPath '' } | Should -Throw '*main Build*'
    }

    It 'preserves PR merge testing but rejects an unrelated or misreported main checkout' {
        $manifest = Join-Path $TestDrive 'native-manifest.json'
        @{ rid = 'linux-x64'; commit = 'b' * 40 } | ConvertTo-Json | Set-Content -LiteralPath $manifest
        { & $resolver -RunId 42 -Repository example/project -EventPath '' -NativeManifest $manifest } |
            Should -Throw '*Main Build manifest*'
        $script:run.event = 'pull_request'
        $eventFile = Join-Path $TestDrive 'merge-event.json'
        @{ workflow_run = @{ id = 42 } } | ConvertTo-Json | Set-Content -LiteralPath $eventFile
        & $resolver -Repository example/project -EventPath $eventFile -NativeManifest $manifest
        Get-Content -LiteralPath $env:GITHUB_OUTPUT | Should -Contain "commit=$('b' * 40)"
        $script:fixture.Parents[1].sha = 'd' * 40
        { & $resolver -Repository example/project -EventPath $eventFile -NativeManifest $manifest } |
            Should -Throw '*not a merge*'
    }

    It 'validates the request producer and current-attempt inventory before downloading' {
        & $resolver -Repository example/project -EventPath $script:eventFile -RequestProducerOnly
        Get-Content -LiteralPath $env:GITHUB_OUTPUT | Should -Contain 'request-artifact=test-request-2'
        Should -Invoke gh -Times 0 -Exactly -ParameterFilter { $Endpoint -like '*/runs/42*' }
        $script:fixture.RequestArtifacts[0].expired = $true
        { & $resolver -Repository example/project -EventPath $script:eventFile -RequestProducerOnly } |
            Should -Throw '*one unexpired request artifact*'
    }

    It 'rejects <Problem> as a request producer before exposing its artifact' -ForEach @(
        @{ Problem = 'nonmain controls'; Field = 'head_branch'; Value = 'feature' }
        @{ Problem = 'a different workflow'; Field = 'path'; Value = '.github/workflows/build.yml' }
        @{ Problem = 'a PR event'; Field = 'event'; Value = 'pull_request' }
        @{ Problem = 'a failed request'; Field = 'conclusion'; Value = 'failure' }
        @{ Problem = 'unfinished controls'; Field = 'status'; Value = 'in_progress' }
        @{ Problem = 'a mismatched trigger'; Field = 'id'; Value = 85 }
    ) {
        $script:producer[$Field] = $Value
        { & $resolver -Repository example/project -EventPath $script:eventFile -RequestProducerOnly } |
            Should -Throw '*successful main Test request*'
        Test-Path -LiteralPath $env:GITHUB_OUTPUT | Should -BeFalse
    }

    It 'rejects a foreign request <_> even if its branch is called main' -ForEach @('repository', 'head_repository') {
        $script:producer[$_].full_name = 'untrusted/fork'
        { & $resolver -Repository example/project -EventPath $script:eventFile -RequestProducerOnly } |
            Should -Throw '*successful main Test request*'
    }

    It 'resolves exactly the requested main Build and preserves <Cadence> Integration' -ForEach @(
        @{ Cadence = 'manual'; Event = 'workflow_dispatch'; Iterations = 2; Constrained = 'true' }
        @{ Cadence = 'weekly-live'; Event = 'schedule'; Iterations = 1; Constrained = 'false' }
        @{ Cadence = 'weekly-mesh'; Event = 'schedule'; Iterations = 3; Constrained = 'true' }
    ) {
        $script:producer.event = $Event
        $script:requestData.cadence = $Cadence
        $script:requestData.iterations = $Iterations
        $script:requestData | ConvertTo-Json | Set-Content -LiteralPath $script:requestFile
        & $resolver -Repository example/project -EventPath $script:eventFile -RequestPath $script:requestFile
        $output = Get-Content -LiteralPath $env:GITHUB_OUTPUT
        $output | Should -Contain 'run-id=42'
        $output | Should -Contain 'attested=true'
        $output | Should -Contain 'full-integration=true'
        $output | Should -Contain "iterations=$Iterations"
        $output | Should -Contain "constrained-streams=$Constrained"
        if ($Cadence -eq 'weekly-mesh') {
            ($output | Where-Object { $_ -like 'integration-filter=*' }) |
                Should -Match 'MixedMeshRecoveryLiveTests.*LiveMixedTransportTests.*NativeTransportTests.*PublishedPublicStreamsSustain'
        } else { $output | Should -Contain 'integration-filter=Category=Live' }
        Should -Invoke gh -Times 0 -Exactly -ParameterFilter { $Endpoint -like '*/workflows/build.yml/runs?*' }
        { & $resolver -RunId 43 -Repository example/project -EventPath $script:eventFile -RequestPath $script:requestFile } |
            Should -Throw '*differs from the Test request*'
    }

    It 'does not let a trusted request promote <Kind> Build feedback to manual acceptance' -ForEach @(
        @{ Kind = 'a fork PR'; Event = 'pull_request'; HeadRepository = 'untrusted/fork' }
        @{ Kind = 'a feature Build'; Event = 'workflow_dispatch'; HeadRepository = 'example/project' }
    ) {
        $script:run.event = $Event
        $script:run.head_branch = 'feature'
        $script:run.head_repository.full_name = $HeadRepository
        $script:requestData | ConvertTo-Json | Set-Content -LiteralPath $script:requestFile
        { & $resolver -Repository example/project -EventPath $script:eventFile -RequestPath $script:requestFile } |
            Should -Throw '*main Build*'
    }

    It 'rejects malformed request <Problem> without exporting Build or cadence' -ForEach @(
        @{ Problem = 'unknown cadence'; Field = 'cadence'; Value = 'ordinary' }
        @{ Problem = 'schedule on manual producer'; Field = 'cadence'; Value = 'weekly-mesh' }
        @{ Problem = 'fractional repetitions'; Field = 'iterations'; Value = 1.5 }
        @{ Problem = 'string repetitions'; Field = 'iterations'; Value = '3' }
        @{ Problem = 'zero repetitions'; Field = 'iterations'; Value = 0 }
        @{ Problem = 'excessive repetitions'; Field = 'iterations'; Value = 11 }
        @{ Problem = 'nonboolean full flag'; Field = 'full_integration'; Value = 'true' }
        @{ Problem = 'nonstring Build ID'; Field = 'build_run_id'; Value = 42 }
        @{ Problem = 'blank Build ID'; Field = 'build_run_id'; Value = '' }
        @{ Problem = 'extra fields'; Field = 'unexpected'; Value = 'data' }
    ) {
        $script:requestData[$Field] = $Value
        $script:requestData | ConvertTo-Json | Set-Content -LiteralPath $script:requestFile
        { & $resolver -Repository example/project -EventPath $script:eventFile -RequestPath $script:requestFile } | Should -Throw
        Test-Path -LiteralPath $env:GITHUB_OUTPUT | Should -BeFalse
        Should -Invoke gh -Times 0 -Exactly -ParameterFilter { $Endpoint -like '*/runs/42*' }
    }

    It 'rejects inconsistent scheduled <Cadence> requests' -ForEach @(
        @{ Cadence = 'weekly-live'; Full = $true; Iterations = 3 }
        @{ Cadence = 'weekly-mesh'; Full = $true; Iterations = 1 }
        @{ Cadence = 'weekly-live'; Full = $false; Iterations = 1 }
        @{ Cadence = 'manual'; Full = $true; Iterations = 1 }
    ) {
        $script:producer.event = 'schedule'
        $script:requestData.cadence = $Cadence
        $script:requestData.full_integration = $Full
        $script:requestData.iterations = $Iterations
        $script:requestData | ConvertTo-Json | Set-Content -LiteralPath $script:requestFile
        { & $resolver -Repository example/project -EventPath $script:eventFile -RequestPath $script:requestFile } |
            Should -Throw '*cadence does not match*'
    }

    It 'writes a pinned non-executing <Cadence> request from main controls' -ForEach @(
        @{ Cadence = 'weekly-live'; Schedule = '0 6 * * 2'; Iterations = 1; Full = $true }
        @{ Cadence = 'weekly-mesh'; Schedule = '0 6 * * 6'; Iterations = 3; Full = $true }
        @{ Cadence = 'manual'; Schedule = ''; Iterations = 10; Full = $true }
        @{ Cadence = 'manual'; Schedule = ''; Iterations = 1; Full = $false }
    ) {
        $env:GITHUB_REF = 'refs/heads/main'
        $env:GITHUB_EVENT_NAME = if ($Schedule) { 'schedule' } else { 'workflow_dispatch' }
        @{ schedule = $Schedule; inputs = @{ full_integration = $Full.ToString().ToLowerInvariant(); iterations = "$Iterations" } } |
            ConvertTo-Json | Set-Content -LiteralPath $script:eventFile
        $required = @(if ($Cadence -ceq 'weekly-live') { 'osx-arm64' })
        & $requestWriter -Repository example/project -EventPath $script:eventFile -OutputPath $script:requestFile -RequireRid $required
        $request = Get-Content -LiteralPath $script:requestFile -Raw | ConvertFrom-Json
        $request.build_run_id | Should -BeExactly '42'
        $request.cadence | Should -BeExactly $Cadence
        $request.full_integration | Should -Be $Full
        $request.iterations | Should -Be $Iterations
    }

    It 'selects the newest weekly macOS Build for the Tuesday request' {
        $env:GITHUB_REF = 'refs/heads/main'
        $env:GITHUB_EVENT_NAME = 'schedule'
        @{ schedule = '0 6 * * 2' } | ConvertTo-Json | Set-Content -LiteralPath $script:eventFile
        $newer = $script:run.Clone(); $newer.id = 50
        $script:fixture.Runs = @($newer, $script:run)
        $script:fixture.ArtifactsByRun['50'] = @($script:fixture.Artifacts | Where-Object name -NotLike '*-osx-arm64')
        & $requestWriter -Repository example/project -EventPath $script:eventFile -OutputPath $script:requestFile -RequireRid osx-arm64
        (Get-Content -LiteralPath $script:requestFile -Raw | ConvertFrom-Json).build_run_id | Should -BeExactly '42'
    }

    It 'fails the Tuesday request clearly when no retained Build includes macOS' {
        $env:GITHUB_REF = 'refs/heads/main'
        $env:GITHUB_EVENT_NAME = 'schedule'
        @{ schedule = '0 6 * * 2' } | ConvertTo-Json | Set-Content -LiteralPath $script:eventFile
        $script:fixture.Artifacts = @($script:fixture.Artifacts | Where-Object name -NotLike '*-osx-arm64')
        Remove-Item -LiteralPath $script:requestFile -ErrorAction Ignore
        { & $requestWriter -Repository example/project -EventPath $script:eventFile -OutputPath $script:requestFile -RequireRid osx-arm64 } |
            Should -Throw '*No successful main Build within artifact retention contains unexpired osx-arm64*'
        Test-Path -LiteralPath $script:requestFile | Should -BeFalse
    }

    It 'refuses a Tuesday request that does not require macOS' {
        $env:GITHUB_REF = 'refs/heads/main'
        $env:GITHUB_EVENT_NAME = 'schedule'
        @{ schedule = '0 6 * * 2' } | ConvertTo-Json | Set-Content -LiteralPath $script:eventFile
        { & $requestWriter -Repository example/project -EventPath $script:eventFile -OutputPath $script:requestFile } |
            Should -Throw '*osx-arm64*'
        Should -Invoke gh -Times 0 -Exactly
    }

    It 'refuses to write requests from nonmain manual controls' {
        $env:GITHUB_REF = 'refs/heads/feature'
        $env:GITHUB_EVENT_NAME = 'workflow_dispatch'
        { & $requestWriter -Repository example/project -EventPath $script:eventFile -OutputPath $script:requestFile } |
            Should -Throw '*main workflow controls*'
        Should -Invoke gh -Times 0 -Exactly
    }

    It 'rejects malformed manual repetition <_> before selecting a Build' -ForEach @('1.5', '0', '11') {
        $env:GITHUB_REF = 'refs/heads/main'
        $env:GITHUB_EVENT_NAME = 'workflow_dispatch'
        @{ inputs = @{ full_integration = 'true'; iterations = $_ } } |
            ConvertTo-Json | Set-Content -LiteralPath $script:eventFile
        { & $requestWriter -Repository example/project -EventPath $script:eventFile -OutputPath $script:requestFile } |
            Should -Throw '*1-10 integer repetitions*'
        Should -Invoke gh -Times 0 -Exactly
    }

    It 'rejects unknown schedules instead of silently choosing the Tuesday cadence' {
        $env:GITHUB_REF = 'refs/heads/main'
        $env:GITHUB_EVENT_NAME = 'schedule'
        @{ schedule = '0 6 * * 3' } | ConvertTo-Json | Set-Content -LiteralPath $script:eventFile
        { & $requestWriter -Repository example/project -EventPath $script:eventFile -OutputPath $script:requestFile } |
            Should -Throw '*Unknown Test request schedule*'
        Should -Invoke gh -Times 0 -Exactly
    }

    It 'discriminates Test request runs by static workflow path rather than dynamic run name' {
        $workflow = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\..\.github\workflows\test.yml') -Raw
        $discriminator = "github.event.workflow_run.path == '.github/workflows/test-request.yml'"
        $workflow | Should -Not -Match 'workflow_run\.name\s*=='
        $workflow | Should -Match ([regex]::Escape("group: test-`${{ github.event.workflow_run.head_repository.full_name || github.repository }}-`${{ github.event.workflow_run.head_branch }}-`${{ github.event.workflow_run.path }}-`${{ $discriminator && github.event.workflow_run.display_title || format('automatic-{0}', github.event.workflow_run.event) }}"))
        ([regex]::Matches($workflow, [regex]::Escape("if: $discriminator"))).Count | Should -Be 2
        ([regex]::Matches($workflow, [regex]::Escape("REQUEST_PATH: `${{ $discriminator && 'artifacts/request/test-request.json' || '' }}"))).Count | Should -Be 2
    }
}

Describe 'Coverage badge Test provenance' -Tag Tooling {
    BeforeAll {
        $workflow = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\..\.github\workflows\coverage-badges.yml') -Raw
        $match = [regex]::Match($workflow, '(?ms)^        run: \|\r?\n(?<body>(?:^          .*\r?\n|^\r?\n)*)')
        if (!$match.Success) { throw 'Coverage badge workflow has no executable publication step.' }
        $badgeStep = [scriptblock]::Create(($match.Groups['body'].Value -replace '(?m)^          ', ''))
    }

    BeforeEach {
        $savedRepository = $env:GITHUB_REPOSITORY
        $savedTestRun = $env:TEST_RUN_ID
        $env:GITHUB_REPOSITORY = 'example/project'
        $env:TEST_RUN_ID = '84'
        $script:badgeRun = @{
            id = 84; path = '.github/workflows/test.yml'; conclusion = 'success'
            event = 'workflow_run'; head_branch = 'main'
            repository = @{ full_name = 'example/project' }; head_repository = @{ full_name = 'example/project' }
            display_title = "Test / Build / $('a' * 40)"
        }
        $script:badgeBuild = @{
            id = 42; head_sha = 'a' * 40; head_branch = 'main'; event = 'push'
            head_repository = @{ full_name = 'example/project' }
        }
        Mock gh {
            param($Command, $Endpoint)
            $global:LASTEXITCODE = 0
            if ($Command -ne 'api') { throw 'Unexpected badge command.' }
            if ($Endpoint -like '*/workflows/build.yml/runs?*') {
                return (@{ workflow_runs = @($script:badgeBuild) } | ConvertTo-Json -Depth 5)
            }
            if ($Endpoint -like '*/artifacts?*') { return (@{ artifacts = @() } | ConvertTo-Json) }
            return ($script:badgeRun | ConvertTo-Json -Depth 5)
        }
    }

    AfterEach {
        $env:GITHUB_REPOSITORY = $savedRepository
        $env:TEST_RUN_ID = $savedTestRun
    }

    It 'accepts successful legacy and exact-producer titles while retaining the artifact requirement' -ForEach @(
        @{ Suffix = '' }
        @{ Suffix = ' / 42' }
    ) {
        $script:badgeRun.display_title += $Suffix
        { & $badgeStep } | Should -Throw '*no available consolidated coverage artifact*'
    }

    It 'rejects <Problem> before downloading evidence' -ForEach @(
        @{ Problem = 'producer mismatch'; Title = "Test / Build / $('a' * 40) / 43"; Event = 'push'; Conclusion = 'success'; Error = '*successful trusted main Build*' }
        @{ Problem = 'PR Build'; Title = "Test / Build / $('a' * 40) / 42"; Event = 'pull_request'; Conclusion = 'success'; Error = '*successful trusted main Build*' }
        @{ Problem = 'failed Test'; Title = "Test / Build / $('a' * 40) / 42"; Event = 'push'; Conclusion = 'failure'; Error = '*successful automatic main Test*' }
    ) {
        $script:badgeRun.display_title = $Title
        $script:badgeRun.conclusion = $Conclusion
        $script:badgeBuild.event = $Event
        { & $badgeStep } | Should -Throw $Error
    }
}

Describe 'Portable managed Build validation' -Tag Tooling {
    It 'rejects a mismatched <Field> before extracting or starting tests' -ForEach @(
        @{ Field = 'commit'; Value = 'b' * 40; Error = 'commit/runtime mismatch' }
        @{ Field = 'rid'; Value = 'linux-x64'; Error = 'commit/runtime mismatch' }
        @{ Field = 'sha256'; Value = '0' * 64; Error = 'digest mismatch' }
    ) {
        $directory = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $directory
        $archive = Join-Path $directory 'managed.tar'
        Set-Content -LiteralPath $archive -Value 'Not a valid archive and must not be extracted.'
        $manifest = @{
            commit = 'a' * 40; rid = 'win-x64'
            sha256 = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
        }
        $manifest[$Field] = $Value
        $manifest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $directory 'managed-manifest.json')
        $results = Join-Path $directory 'results'
        $result = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $builtTests, '-Directory', $directory,
            '-Rid', 'win-x64', '-Commit', ('a' * 40), '-Filter', 'Category=Unit', '-ResultsDirectory', $results)
        $result.Code | Should -Not -Be 0
        $result.Error | Should -Match $Error
        Test-Path -LiteralPath $results | Should -BeFalse
    }
}

Describe 'Release artifact staging' -Tag Tooling {
    BeforeAll {
        $workflowPath = Join-Path $PSScriptRoot '..\..\..\.github\workflows\release.yml'
        $workflow = Get-Content -LiteralPath $workflowPath -Raw
        $pattern = '(?m)^      - name: Stage package and create zip\r?\n        run: \|\r?\n(?<body>(?:^ {10}.*\r?\n)+)'
        $match = [regex]::Match($workflow, $pattern)
        if (!$match.Success) { throw 'Release artifact staging step was not found.' }
        $script:releaseRid = if ($IsWindows) { 'win-x64' } elseif ($IsLinux) { 'linux-x64' } else { 'osx-arm64' }
        $script:releaseStep = [regex]::Replace($match.Groups['body'].Value, '(?m)^ {10}', '').
            Replace('${{ github.ref_type }}', 'tag').
            Replace('${{ matrix.rid }}', $script:releaseRid)
        if ($script:releaseStep.Contains('${{')) { throw 'Release staging contains an unresolved workflow expression.' }
        $script:releasePackaging = Join-Path $PSScriptRoot '..\..\..\tools\Invoke-DotReticulumPackaging.ps1'
        $script:nativeInstaller = Join-Path $PSScriptRoot '..\..\..\tools\New-NativeInstallers.ps1'
        $script:releaseLicense = Join-Path $PSScriptRoot '..\..\..\LICENSE'
    }

    BeforeEach {
        $script:releaseWorkspace = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $tools = Join-Path $script:releaseWorkspace 'tools'
        $native = Join-Path $script:releaseWorkspace 'artifacts\native'
        $null = New-Item -ItemType Directory -Path $tools, $native -Force
        Copy-Item -LiteralPath $script:releasePackaging -Destination $tools
        Copy-Item -LiteralPath $script:releaseLicense -Destination $script:releaseWorkspace
        $script:releaseStepPath = Join-Path $script:releaseWorkspace 'Invoke-ReleaseStep.ps1'
        $script:releaseName = "DotReticulum-1.5.7.42-$script:releaseRid"
        $script:releaseZip = Join-Path $script:releaseWorkspace "artifacts\release\$script:releaseName.zip"
        $script:releaseEnvironment = @{ GITHUB_REF_NAME = 'v1.5.7.42'; GITHUB_SHA = 'a' * 40 }
    }

    It 'creates a versioned archive and checksum when the native exit code is <State>' -ForEach @(
        @{ State = 'unset'; Prefix = '' }
        @{ State = 'stale'; Prefix = '$global:LASTEXITCODE = 17' }
    ) {
        $extension = if ($IsWindows) { '.exe' } else { '' }
        Set-Content -LiteralPath (Join-Path $script:releaseWorkspace "artifacts\native\DotReticulum.Applications$extension") -Value 'test executable'
        Set-Content -LiteralPath $script:releaseStepPath -Value "`$ErrorActionPreference = 'Stop'`n$Prefix`n$script:releaseStep"
        $result = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $script:releaseStepPath) `
            -WorkingDirectory $script:releaseWorkspace -Environment $script:releaseEnvironment
        $result.Code | Should -Be 0 -Because ($result.Output + $result.Error)
        Test-Path -LiteralPath $script:releaseZip | Should -BeTrue
        $hash = (Get-FileHash -LiteralPath $script:releaseZip -Algorithm SHA256).Hash.ToLowerInvariant()
        (Get-Content -LiteralPath "$script:releaseZip.sha256" -Raw).Trim() | Should -BeExactly "$hash  $script:releaseName.zip"
        $checksumBytes = [IO.File]::ReadAllBytes("$script:releaseZip.sha256")
        $checksumBytes[-1] | Should -Be 10
        $checksumBytes | Should -Not -Contain 13
        $archive = [IO.Compression.ZipFile]::OpenRead($script:releaseZip)
        try {
            $names = @($archive.Entries.FullName)
            $names | Should -Contain 'dotreticulum-package.json'
            $names | Should -Contain 'LICENSE'
            $names | Should -Contain "rngit$extension"
        }
        finally { $archive.Dispose() }
    }

    It 'fails explicitly when the packaging script rejects its input' {
        Set-Content -LiteralPath $script:releaseStepPath -Value "`$ErrorActionPreference = 'Stop'`n$script:releaseStep"
        $result = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $script:releaseStepPath) `
            -WorkingDirectory $script:releaseWorkspace -Environment $script:releaseEnvironment
        $result.Code | Should -Not -Be 0
        $result.Error | Should -Match 'Published native application'
        Test-Path -LiteralPath $script:releaseZip | Should -BeFalse
    }

    It 'validates staged packages without installing and rejects corrupt or mismatched input' {
        $extension = if ($IsWindows) { '.exe' } else { '' }
        Set-Content -LiteralPath (Join-Path $script:releaseWorkspace "artifacts\native\DotReticulum.Applications$extension") -Value 'test executable'
        $package = Join-Path $script:releaseWorkspace 'package'
        $staged = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $script:releasePackaging, '-Action', 'Package',
            '-Rid', $script:releaseRid, '-PublishDirectory', (Join-Path $script:releaseWorkspace 'artifacts\native'),
            '-OutputDirectory', $package)
        $staged.Code | Should -Be 0 -Because $staged.Error
        $valid = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $script:releasePackaging, '-Action', 'Validate',
            '-Rid', $script:releaseRid, '-PackageDirectory', $package)
        $valid.Code | Should -Be 0 -Because $valid.Error
        $otherRid = if ($script:releaseRid -eq 'win-x64') { 'linux-x64' } else { 'win-x64' }
        $mismatch = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $script:releasePackaging, '-Action', 'Validate',
            '-Rid', $otherRid, '-PackageDirectory', $package)
        $mismatch.Code | Should -Not -Be 0
        $mismatch.Error | Should -Match 'does not match'
        Add-Content -LiteralPath (Join-Path $package "rnid$extension") -Value 'corrupt'
        $corrupt = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $script:releasePackaging, '-Action', 'Validate',
            '-Rid', $script:releaseRid, '-PackageDirectory', $package)
        $corrupt.Code | Should -Not -Be 0
        $corrupt.Error | Should -Match 'integrity validation'
    }

    It 'rejects malformed installer versions before creating an output directory' {
        $output = Join-Path $script:releaseWorkspace 'installer-output'
        $result = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $script:nativeInstaller, '-Rid', $script:releaseRid,
            '-PackageDirectory', $script:releaseWorkspace, '-Version', '1.5.7', '-OutputDirectory', $output)
        $result.Code | Should -Not -Be 0
        $result.Error | Should -Match 'Invalid four-part application version'
        Test-Path -LiteralPath $output | Should -BeFalse
    }

    It 'rejects a corrupt staged package before creating installers' {
        $extension = if ($IsWindows) { '.exe' } else { '' }
        Set-Content -LiteralPath (Join-Path $script:releaseWorkspace "artifacts\native\DotReticulum.Applications$extension") -Value 'test executable'
        $package = Join-Path $script:releaseWorkspace 'package'
        $staged = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $script:releasePackaging, '-Action', 'Package',
            '-Rid', $script:releaseRid, '-PublishDirectory', (Join-Path $script:releaseWorkspace 'artifacts\native'),
            '-OutputDirectory', $package)
        $staged.Code | Should -Be 0 -Because $staged.Error
        Add-Content -LiteralPath (Join-Path $package "rnid$extension") -Value 'corrupt'
        $output = Join-Path $script:releaseWorkspace 'installer-output'
        $result = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $script:nativeInstaller, '-Rid', $script:releaseRid,
            '-PackageDirectory', $package, '-Version', '1.5.7.42', '-OutputDirectory', $output)
        $result.Code | Should -Not -Be 0
        $result.Error | Should -Match 'integrity validation'
        Test-Path -LiteralPath $output | Should -BeFalse
    }

    It 'runs tooling without a default application and honors an explicit application' {
        $runnerDirectory = Join-Path $script:releaseWorkspace 'runner'
        $fixtureDirectory = Join-Path $runnerDirectory 'Pester\Tooling'
        $null = New-Item -ItemType Directory -Path $fixtureDirectory -Force
        $runner = Join-Path $runnerDirectory 'Invoke-PesterTests.ps1'
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\..\Invoke-PesterTests.ps1') -Destination $runner
        @'
BeforeAll {
    if ($Application) { $null = Resolve-Path -LiteralPath $Application }
}
Describe 'Tooling fixture' {
    It 'uses the selected application' {
        [string]$Application | Should -BeExactly $env:EXPECTED_TOOLING_APPLICATION
    }
}
'@ | Set-Content -LiteralPath (Join-Path $fixtureDirectory 'Coverage.Tests.ps1')
        foreach ($name in 'StaticAnalysis', 'BuildArtifacts') {
            "Describe '$name fixture' { It 'runs' { `$true | Should -BeTrue } }" |
                Set-Content -LiteralPath (Join-Path $fixtureDirectory "$name.Tests.ps1")
        }
        $withoutApplication = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $runner, '-ToolingOnly') `
            -Environment @{ EXPECTED_TOOLING_APPLICATION = '' }
        $withoutApplication.Code | Should -Be 0 -Because ($withoutApplication.Output + $withoutApplication.Error)
        $application = Join-Path $runnerDirectory 'candidate'
        Set-Content -LiteralPath $application -Value 'explicit application'
        $withApplication = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $runner, '-ToolingOnly', '-Application', $application) `
            -Environment @{ EXPECTED_TOOLING_APPLICATION = $application }
        $withApplication.Code | Should -Be 0 -Because ($withApplication.Output + $withApplication.Error)
    }

    It 'runs only the installer container when requested' {
        $runnerDirectory = Join-Path $script:releaseWorkspace 'installer-runner'
        $fixtureDirectory = Join-Path $runnerDirectory 'Pester\Tooling'
        $null = New-Item -ItemType Directory -Path $fixtureDirectory -Force
        $runner = Join-Path $runnerDirectory 'Invoke-PesterTests.ps1'
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\..\Invoke-PesterTests.ps1') -Destination $runner
        foreach ($name in 'Coverage', 'StaticAnalysis', 'BuildArtifacts') {
            "Describe '$name fixture' { It 'must not run' { throw 'Unexpected tooling test.' } }" |
                Set-Content -LiteralPath (Join-Path $fixtureDirectory "$name.Tests.ps1")
        }
        @'
param([string] $InstallerDirectory, [string] $StagedPackageDirectory, [string] $Version, [string] $Basename, [bool] $SystemTest)
Describe 'Installer fixture' {
    It 'receives the installer inputs' {
        $InstallerDirectory | Should -BeExactly $env:EXPECTED_INSTALLER_DIRECTORY
        $StagedPackageDirectory | Should -BeExactly $env:EXPECTED_INSTALLER_DIRECTORY
        $Version | Should -BeExactly '1.5.7.42'
        $Basename | Should -BeExactly 'package'
        $SystemTest | Should -BeFalse
    }
}
'@ | Set-Content -LiteralPath (Join-Path $fixtureDirectory 'NativeInstallers.Tests.ps1')
        $result = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $runner, '-ToolingOnly', '-InstallerOnly',
            '-InstallerDirectory', $runnerDirectory, '-StagedPackageDirectory', $runnerDirectory,
            '-InstallerVersion', '1.5.7.42', '-InstallerBasename', 'package') `
            -Environment @{ EXPECTED_INSTALLER_DIRECTORY = $runnerDirectory }
        $result.Code | Should -Be 0 -Because ($result.Output + $result.Error)
    }

    It 'refuses system installation tests without <MissingGuard>' -ForEach @(
        @{ MissingGuard = 'GitHub Actions'; Actions = 'false'; Runner = 'github-hosted'; OptIn = '1' }
        @{ MissingGuard = 'a GitHub-hosted runner'; Actions = 'true'; Runner = 'self-hosted'; OptIn = '1' }
        @{ MissingGuard = 'explicit opt-in'; Actions = 'true'; Runner = 'github-hosted'; OptIn = '0' }
    ) {
        $runner = Join-Path $PSScriptRoot '..\..\Invoke-PesterTests.ps1'
        $result = Invoke-TestProcess $pwsh @('-NoProfile', '-File', $runner, '-ToolingOnly', '-InstallerOnly',
            '-InstallerDirectory', $script:releaseWorkspace, '-StagedPackageDirectory', $script:releaseWorkspace,
            '-InstallerVersion', '1.5.7.42', '-InstallerBasename', 'package', '-InstallerSystemTest') `
            -Environment @{ GITHUB_ACTIONS = $Actions; RUNNER_ENVIRONMENT = $Runner; DOTRETICULUM_DISPOSABLE_INSTALL_TEST = $OptIn }
        $result.Code | Should -Not -Be 0
        $result.Error | Should -Match '(?s)disposable.*GitHub-hosted runner'
    }
}

Describe 'Release NuGet publication' -Tag Tooling {
    BeforeAll {
        $workflow = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\..\.github\workflows\release.yml') -Raw
        $packJob = [regex]::Match($workflow, '(?ms)^  nuget-pack:\r?\n.*?(?=^  publish:)').Value
        $nugetJob = [regex]::Match($workflow, '(?ms)^  publish-nuget:\r?\n.*?(?=^  publish-github-packages:)').Value
        $githubJob = [regex]::Match($workflow, '(?ms)^  publish-github-packages:\r?\n.*\z').Value
        $packageProps = [xml](Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\..\src\Directory.Build.props') -Raw)
        $match = [regex]::Match($githubJob, '(?m)^        run: \|\r?\n(?<body>(?:^ {10}.*\r?\n)+)')
        if (!$match.Success) { throw 'GitHub Packages push step was not found.' }
        $githubPush = [scriptblock]::Create([regex]::Replace($match.Groups['body'].Value, '(?m)^ {10}', ''))
        $script:realDotnet = (Get-Command dotnet -CommandType Application | Select-Object -First 1).Source
        function dotnet { throw 'Unexpected unmocked dotnet invocation.' }
    }

    BeforeEach {
        $savedToken = $env:GITHUB_PACKAGES_TOKEN
        $savedRepository = $env:GITHUB_REPOSITORY
        $savedOwner = $env:GITHUB_REPOSITORY_OWNER
        $env:GITHUB_PACKAGES_TOKEN = 'test-token'
        $env:GITHUB_REPOSITORY = 'dennispayne/DotReticulum'
        $env:GITHUB_REPOSITORY_OWNER = 'dennispayne'
        $script:pushes = @()
        $script:sourceCalls = @()
        $script:sourceConfig = $null
        $script:workspace = Join-Path (Join-Path $PSScriptRoot '..\..\..\artifacts') "nuget-publication-test-$([guid]::NewGuid().ToString('N'))"
        $null = New-Item -ItemType Directory -Path (Join-Path $script:workspace 'nuget') -Force
        Push-Location $script:workspace
        Mock Get-ChildItem {
            @([pscustomobject]@{ FullName = 'nuget/DotReticulum.Core.1.5.7.42.nupkg'; Name = 'DotReticulum.Core.1.5.7.42.nupkg' },
              [pscustomobject]@{ FullName = 'nuget/DotReticulum.Crypto.1.5.7.42.nupkg'; Name = 'DotReticulum.Crypto.1.5.7.42.nupkg' })
        }
        Mock dotnet {
            if ($args[1] -eq 'add') {
                $script:sourceCalls += ,@($args)
                & $script:realDotnet @args
            } else {
                $script:pushes += ,@($args)
                $configPath = $args[[array]::IndexOf($args, '--configfile') + 1]
                $script:sourceConfig = [xml][IO.File]::ReadAllText($configPath)
                Write-Output 'Successful output containing test-token'
                $global:LASTEXITCODE = 0
            }
        }
    }

    AfterEach {
        $env:GITHUB_PACKAGES_TOKEN = $savedToken
        $env:GITHUB_REPOSITORY = $savedRepository
        $env:GITHUB_REPOSITORY_OWNER = $savedOwner
        Pop-Location
        Remove-Item -LiteralPath $script:workspace -Recurse -Force
    }

    It 'keeps both feeds tag-only, independent, and scoped to their required permissions' {
        foreach ($job in $nugetJob, $githubJob) {
            $job | Should -Match "needs: publish"
            $job | Should -Match "if: github.ref_type == 'tag'"
            $job | Should -Match 'name: nuget-packages'
        }
        $nugetJob | Should -Match 'id-token: write'
        $nugetJob | Should -Not -Match 'packages: write'
        $nugetJob | Should -Match 'https://api.nuget.org/v3/index.json --skip-duplicate'
        $packJob | Should -Match "Tag .* does not match package version"
        $packJob | Should -Match "'Crypto', 'Core', 'Transport', 'Interfaces', 'Applications'"
        $packageProps.Project.PropertyGroup.RepositoryUrl | Should -BeExactly 'https://github.com/dennispayne/DotReticulum'
        $githubJob | Should -Match 'packages: write'
        $githubJob | Should -Not -Match '(id-token|contents): write'
        $githubJob | Should -Match 'GITHUB_PACKAGES_TOKEN: \$\{\{ github.token \}\}'
    }

    It 'pushes each downloaded package to the owner feed without symbols or token output' {
        $output = @(& $githubPush)
        $output | Should -BeNullOrEmpty
        $script:sourceCalls.Count | Should -Be 1
        $sourceCall = $script:sourceCalls[0]
        $sourceCall | Should -Contain 'https://nuget.pkg.github.com/dennispayne/index.json'
        $sourceCall | Should -Contain '--store-password-in-clear-text'
        $sourceCall | Should -Contain 'test-token'
        $configPath = $sourceCall[[array]::IndexOf($sourceCall, '--configfile') + 1]
        $script:sourceConfig.configuration.packageSources.add.value | Should -BeExactly 'https://nuget.pkg.github.com/dennispayne/index.json'
        $script:sourceConfig.configuration.packageSourceCredentials.github.add |
            Where-Object { $_.key -eq 'Username' } |
            ForEach-Object value | Should -BeExactly 'dennispayne'
        $script:sourceConfig.configuration.packageSourceCredentials.github.add |
            Where-Object { $_.key -eq 'ClearTextPassword' } |
            ForEach-Object value | Should -BeExactly 'test-token'
        $script:pushes.Count | Should -Be 2
        foreach ($push in $script:pushes) {
            $push | Should -Contain '--skip-duplicate'
            $push | Should -Contain '--no-symbols'
            $push | Should -Contain 'github'
            $push | Should -Contain $configPath
            $push | Should -Contain 'test-token'
        }
        [IO.File]::Exists($configPath) | Should -BeFalse
        $script:pushes[0] | Should -Contain 'nuget/DotReticulum.Core.1.5.7.42.nupkg'
        $script:pushes[1] | Should -Contain 'nuget/DotReticulum.Crypto.1.5.7.42.nupkg'
    }

    It 'rejects a missing token, mismatched namespace, and empty packages' {
        $env:GITHUB_PACKAGES_TOKEN = ''
        { & $githubPush } | Should -Throw '*token is unavailable*'
        $env:GITHUB_PACKAGES_TOKEN = 'test-token'
        $env:GITHUB_REPOSITORY_OWNER = 'other'
        { & $githubPush } | Should -Throw '*must match the package RepositoryUrl*'
        $env:GITHUB_REPOSITORY_OWNER = 'dennispayne'
        Mock Get-ChildItem { @() }
        { & $githubPush } | Should -Throw '*No NuGet packages*'
        Should -Invoke dotnet -Times 0
    }

    It 'removes the owned config and stops on a failed <Stage> without exposing the token' -ForEach @(
        @{ Stage = 'source configuration'; FailCommand = 'add'; Error = 'source configuration failed' }
        @{ Stage = 'push'; FailCommand = 'push'; Error = 'GitHub Packages push failed' }
    ) {
        Mock dotnet {
            $script:failedConfig = $args[[array]::IndexOf($args, '--configfile') + 1]
            if ($args[1] -eq $FailCommand) {
                Write-Output 'HTTP 403 denied for test-token'
                Write-Error 'Registry detail: test-token invalid' -ErrorAction Continue
                $global:LASTEXITCODE = 1
            }
            else { & $script:realDotnet @args }
        }
        $message = try { & $githubPush; '' } catch { $_.Exception.Message }
        $message | Should -Match $Error
        $message | Should -Not -Match 'test-token'
        $message | Should -Match 'HTTP 403 denied for \[REDACTED\]'
        $message | Should -Match 'Registry detail: \[REDACTED\] invalid'
        [IO.File]::Exists($script:failedConfig) | Should -BeFalse
        Should -Invoke dotnet -Times $(if ($FailCommand -eq 'add') { 1 } else { 2 }) -Exactly
    }
}
