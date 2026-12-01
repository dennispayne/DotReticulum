BeforeAll {
    $script:releaseChecks = Join-Path $PSScriptRoot '..\..\..\tools\Assert-ReleaseChecks.ps1'
    function gh([string] $Command, [string] $Endpoint) {
        throw "Unexpected GitHub request: $Command $Endpoint"
    }
}

Describe 'Release CI gate' -Tag Tooling {
    BeforeEach {
        $script:savedSummary = $env:GITHUB_STEP_SUMMARY
        $env:GITHUB_STEP_SUMMARY = $null
        $script:commit = 'a' * 40
        $script:build = @{
            id = 42; repository = @{ full_name = 'example/project' }; head_repository = @{ full_name = 'example/project' }
            path = '.github/workflows/build.yml'; head_branch = 'main'; head_sha = $script:commit
            event = 'push'; status = 'completed'; conclusion = 'success'; updated_at = '2026-01-01T10:00:00Z'
            html_url = 'https://github.com/example/project/actions/runs/42'
        }
        $script:analysis = @{
            id = 43; repository = @{ full_name = 'example/project' }; head_repository = @{ full_name = 'example/project' }
            path = '.github/workflows/codeql.yml'; head_branch = 'main'; head_sha = $script:commit
            event = 'workflow_dispatch'; status = 'completed'; conclusion = 'success'
            html_url = 'https://github.com/example/project/actions/runs/43'
        }
        $script:test = @{
            id = 44; repository = @{ full_name = 'example/project' }; head_repository = @{ full_name = 'example/project' }
            path = '.github/workflows/test.yml'; head_branch = 'main'; head_sha = $script:commit
            event = 'workflow_run'; status = 'completed'; conclusion = 'success'; created_at = '2026-01-01T10:00:01Z'
            display_title = "Test / Build / $script:commit / 42"
            html_url = 'https://github.com/example/project/actions/runs/44'
        }
        $script:fixture = @{ Build = @($script:build); Analysis = @($script:analysis); Test = @($script:test); Truncated = $false }
        $fixture = $script:fixture
        Mock gh ({
            param($Command, $Endpoint)
            $global:LASTEXITCODE = 0
            $runs = if ($Endpoint -like '*/build.yml/*') { $fixture.Build }
                elseif ($Endpoint -like '*/codeql.yml/*') { $fixture.Analysis }
                elseif ($Endpoint -like '*/test.yml/*') { $fixture.Test }
                else { throw "Unexpected request: $Endpoint" }
            $count = if ($fixture.Truncated) { 101 } else { @($runs).Count }
            @{ total_count = $count; workflow_runs = @($runs) } | ConvertTo-Json -Depth 6
        }.GetNewClosure())
    }

    AfterEach { $env:GITHUB_STEP_SUMMARY = $script:savedSummary }

    It 'accepts successful exact-commit main CI and its automatic Test' {
        { & $script:releaseChecks -Commit $script:commit -Repository 'example/project' } | Should -Not -Throw
    }

    It 'rejects a <Problem> Build or Static analysis' -ForEach @(
        @{ Problem = 'failed'; Target = 'Build'; Field = 'conclusion'; Value = 'failure' }
        @{ Problem = 'unfinished'; Target = 'Build'; Field = 'status'; Value = 'in_progress' }
        @{ Problem = 'wrong-commit'; Target = 'Build'; Field = 'head_sha'; Value = ('b' * 40) }
        @{ Problem = 'foreign'; Target = 'Build'; Field = 'head_branch'; Value = 'feature' }
        @{ Problem = 'failed analysis'; Target = 'Analysis'; Field = 'conclusion'; Value = 'failure' }
    ) {
        $script:fixture[$Target][0][$Field] = $Value
        { & $script:releaseChecks -Commit $script:commit -Repository 'example/project' } | Should -Throw
    }

    It 'rejects absent, failed, unrelated, or stale Test evidence' -ForEach @(
        @{ Problem = 'absent'; Field = 'display_title'; Value = '' }
        @{ Problem = 'failed'; Field = 'conclusion'; Value = 'failure' }
        @{ Problem = 'different Build'; Field = 'display_title'; Value = "Test / Build / $('a' * 40) / 41" }
        @{ Problem = 'request-only'; Field = 'event'; Value = 'workflow_dispatch' }
        @{ Problem = 'older than the latest Build attempt'; Field = 'created_at'; Value = '2026-01-01T09:59:59Z' }
        @{ Problem = 'invalid timestamp'; Field = 'created_at'; Value = 'invalid' }
    ) {
        $script:test[$Field] = $Value
        { & $script:releaseChecks -Commit $script:commit -Repository 'example/project' } | Should -Throw
    }

    It 'does not fall back to an older passing Build or Test' {
        $script:fixture.Build += ($script:build.Clone())
        $script:fixture.Build[1].id = 50
        $script:fixture.Build[1].conclusion = 'failure'
        { & $script:releaseChecks -Commit $script:commit -Repository 'example/project' } | Should -Throw '*Build run 50*'
        $script:fixture.Build = @($script:build)
        $script:fixture.Test += ($script:test.Clone())
        $script:fixture.Test[1].id = 51
        $script:fixture.Test[1].conclusion = 'failure'
        { & $script:releaseChecks -Commit $script:commit -Repository 'example/project' } | Should -Throw '*Test run 51*'
    }

    It 'rejects a truncated GitHub run inventory' {
        $script:fixture.Truncated = $true
        { & $script:releaseChecks -Commit $script:commit -Repository 'example/project' } | Should -Throw '*Incomplete workflow inventory*'
    }

    It 'makes public release and both registry jobs depend on the CI gate' {
        $workflow = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\..\.github\workflows\release.yml') -Raw
        $workflow | Should -Match '(?m)^    needs: \[verify, nuget-pack, checks\]\r?$'
        $workflow | Should -Match '(?m)^    name: Require successful CI\r?$'
        $workflow | Should -Match '(?s)  publish-nuget:.*?    needs: publish'
        $workflow | Should -Match '(?s)  publish-github-packages:.*?    needs: publish'
    }
}
