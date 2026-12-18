. (Join-Path $PSScriptRoot '..\..\Pester\Support\TestProcess.ps1')

function Get-CompatibilityReferenceConstant([string] $Name, [string] $Pattern = '[a-f0-9]{40}') {
    $source = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\Interop\reference_environment.py') -Raw
    $match = [regex]::Match($source, "(?m)^$Name\s*=\s*`"($Pattern)`"")
    if (!$match.Success) { throw "The canonical Python reference constant $Name was not found." }
    $match.Groups[1].Value
}

function Get-CompatibilityReferenceRevision { Get-CompatibilityReferenceConstant 'PINNED_RNS_SHA' }

function Get-CompatibilityReferenceTree { Get-CompatibilityReferenceConstant 'PINNED_RNS_TREE' }

function Get-ReferencePin([switch] $LegacyRegression) {
    $prefix = if ($LegacyRegression) { 'RNS_1_5_7' } else { 'PINNED_RNS' }
    @{
        Revision = Get-CompatibilityReferenceConstant "${prefix}_SHA"
        Tree = Get-CompatibilityReferenceConstant "${prefix}_TREE"
        Version = Get-CompatibilityReferenceConstant "${prefix}_VERSION" '\d+\.\d+\.\d+'
    }
}

function Get-CompatibilityStampConfiguration {
    # Keep real stamp generation and enforcement active with bounded work on loopback.
    @'
[stamps]
destination_cost = 8
destination_value = 8
pr_cost = 8
pr_value = 8
lr_cost = 8
max_workers = 2
'@
}

function Add-CompatibilityStampConfiguration([string] $Directory) {
    Add-Content -LiteralPath (Join-Path $Directory 'config') -Value "`n$(Get-CompatibilityStampConfiguration)" -Encoding utf8
}

# Comparison mirror used only to provision the already chosen pin; never a pin source.
function Get-CompatibilityReferenceMirror { 'https://github.com/markqvist/Reticulum.git' }

function Test-ReferenceAutomatedEnvironment {
    $ci = "$env:CI".Trim()
    return $env:GITHUB_ACTIONS -eq 'true' -or ($ci -and $ci -notin @('0', 'false', 'no', 'off'))
}

function Assert-ReferenceManualExecution([string] $Tool) {
    if (Test-ReferenceAutomatedEnvironment) {
        throw "$Tool contacts the hosted upstream Reticulum node and public gateways, and is a manual, human-initiated tool only. " +
            'It refuses to run under CI (GITHUB_ACTIONS=true or a truthy CI variable); automated runs provision the pin from the ' +
            'GitHub comparison mirror with Save-ReferenceSource.ps1 and exercise a local pinned upstream rngit server instead.'
    }
}

function Invoke-ReferenceGitFetch {
    <#
    .SYNOPSIS
    Fetches over Reticulum into an existing seeded bare repository with a candidate Git client.
    .DESCRIPTION
    Uses either the native rngit fetch command or the actual pinned upstream Python Git helper.
    Writes the Reticulum client configuration and bounded diagnostics into Directory and returns the
    received bundle bytes. For the Python helper, Seed is the existing local history placed on the
    advertised default branch before the fetch, so only missing objects are requested.
    ClientIdentity, when supplied, is copied in as the client's persistent link identity.
    #>
    param(
        [Parameter(Mandatory)] [string] $Url,
        [Parameter(Mandatory)] [string] $Repository,
        [Parameter(Mandatory)] [string] $Directory,
        [Parameter(Mandatory)] [string] $Configuration,
        [Parameter(Mandatory, ParameterSetName = 'Native')] [string] $Application,
        [Parameter(Mandatory, ParameterSetName = 'Python')] [string] $Python,
        [Parameter(Mandatory, ParameterSetName = 'Python')] [string] $Upstream,
        [Parameter(Mandatory, ParameterSetName = 'Python')] [string] $Revision,
        [Parameter(Mandatory, ParameterSetName = 'Python')] [string] $Seed,
        [string] $ClientIdentity,
        [ValidateRange(1, 3600)] [int] $TimeoutSeconds = 900
    )
    $invokeGit = {
        param([string[]] $Arguments)
        $result = Invoke-TestProcess git $Arguments -TimeoutSeconds $TimeoutSeconds
        if ($result.Code -ne 0) { throw "Git failed: $($result.Error)" }
        $result.Output.Trim()
    }
    $config = Join-Path $Directory 'config'
    $null = New-Item -ItemType Directory -Path $config -Force
    $Configuration | Set-Content -LiteralPath (Join-Path $config 'config') -Encoding utf8NoBOM
    # Both clients identify on the link with client_identity in their rngit configuration directory.
    $identityDirectory = if ($Application) { $config } else { Join-Path $Directory 'rngit' }
    if ($ClientIdentity) {
        $null = New-Item -ItemType Directory -Path $identityDirectory -Force
        Copy-Item -LiteralPath (Resolve-Path -LiteralPath $ClientIdentity -ErrorAction Stop).Path `
            -Destination (Join-Path $identityDirectory 'client_identity')
    }
    if ($Application) {
        $executable = $Application
        $prefix = @()
        if ([IO.Path]::GetExtension($Application) -eq '.dll') { $executable = 'dotnet'; $prefix = @($Application) }
        $fetch = Invoke-TestProcess $executable ($prefix + @('rngit', 'fetch', $Url, $Repository,
            '--config', $config, '--timeout', "$TimeoutSeconds", '--single-branch')) -TimeoutSeconds ($TimeoutSeconds + 30)
        $bundleMatch = [regex]::Match($fetch.Output, 'Received (\d+) bundle bytes over Reticulum')
        Write-ReferenceFetchDiagnostics -Output $fetch.Output -ErrorOutput $fetch.Error -Directory $Directory
        if ($fetch.Code -ne 0) { throw "Native rngit fetch failed with exit $($fetch.Code)." }
        if (!$bundleMatch.Success) { throw 'Native rngit did not report received bundle bytes.' }
        return [long] $bundleMatch.Groups[1].Value
    }
    $info = [Diagnostics.ProcessStartInfo]::new((Resolve-Path -LiteralPath $Python).Path)
    $info.UseShellExecute = $false
    $info.WorkingDirectory = $Repository
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $observations = Join-Path $Directory 'bundle-observations.jsonl'
    foreach ($argument in @('-u', (Join-Path $PSScriptRoot '..\..\Interop\reference_git_remote.py'),
            '--revision', $Revision, '--url', $Url, '--observations', $observations)) {
        $info.ArgumentList.Add($argument)
    }
    $reference = (Resolve-Path -LiteralPath $Upstream).Path
    $info.Environment['DOTRETICULUM_UPSTREAM'] = $reference
    $info.Environment['PYTHONPATH'] = $reference
    $info.Environment['PYTHONIOENCODING'] = 'utf-8'
    foreach ($key in 'GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_OBJECT_DIRECTORY', 'GIT_ALTERNATE_OBJECT_DIRECTORIES',
        'GITHUB_STEP_SUMMARY', 'GITHUB_ENV', 'GITHUB_OUTPUT', 'GITHUB_PATH', 'GITHUB_STATE') {
        $null = $info.Environment.Remove($key)
    }
    # Git sets GIT_DIR for remote helpers; the helper's own git subprocesses depend on it.
    $info.Environment['GIT_DIR'] = (Resolve-Path -LiteralPath $Repository).Path
    $info.Environment['RNS_CONFIG'] = $config
    $info.Environment['RNGIT_CONFIG'] = Join-Path $Directory 'rngit'
    $process = [Diagnostics.Process]::Start($info)
    $errorTask = $process.StandardError.ReadToEndAsync()
    try {
        $process.StandardInput.WriteLine('list')
        $process.StandardInput.Flush()
        $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
        $headRef = $null
        $remoteRefs = @{}
        $advertisement = [Collections.Generic.List[string]]::new()
        $listed = $false
        for ($count = 0; $count -lt 10000; $count++) {
            $remaining = $deadline - [DateTime]::UtcNow
            if ($remaining.TotalSeconds -le 0) { throw 'Upstream Git helper timed out listing refs.' }
            $line = $process.StandardOutput.ReadLineAsync().WaitAsync($remaining).GetAwaiter().GetResult()
            if ($null -eq $line) { throw "Upstream Git helper exited before listing refs: $($errorTask.GetAwaiter().GetResult())" }
            if ($line -eq '') { $listed = $true; break }
            $advertisement.Add($line)
            if ($line -match '^@(refs/heads/\S+) HEAD$') { $headRef = $Matches[1] }
            elseif ($line -match '^([0-9a-f]{40}) (refs/heads/\S+)$') { $remoteRefs[$Matches[2]] = $Matches[1] }
        }
        $advertisement | Set-Content -LiteralPath (Join-Path $Directory 'advertised-refs.txt') -Encoding utf8
        if (!$listed -or !$headRef -or !$remoteRefs.ContainsKey($headRef)) { throw 'Upstream Git helper did not advertise a valid default branch.' }
        $remoteHead = $remoteRefs[$headRef]
        $null = & $invokeGit @('--git-dir', $Repository, 'update-ref', $headRef, $Seed)
        $process.StandardInput.WriteLine("fetch $remoteHead $headRef")
        $process.StandardInput.WriteLine('')
        $process.StandardInput.Close()
        $outputTask = $process.StandardOutput.ReadToEndAsync()
        $remaining = [Math]::Max(1, ($deadline - [DateTime]::UtcNow).TotalMilliseconds)
        if (!$process.WaitForExit([int] $remaining)) { throw 'Upstream Git helper timed out fetching objects.' }
        if ($process.ExitCode -ne 0) { throw "Upstream Git helper failed: $($errorTask.GetAwaiter().GetResult())" }
        $outputTask.GetAwaiter().GetResult() | Set-Content -LiteralPath (Join-Path $Directory 'helper-stdout.txt') -Encoding utf8
        $null = & $invokeGit @('--git-dir', $Repository, 'update-ref', $headRef, $remoteHead)
        $null = & $invokeGit @('--git-dir', $Repository, 'symbolic-ref', 'HEAD', $headRef)
    }
    finally {
        if (!$process.HasExited) { $process.Kill($true); $null = $process.WaitForExit(5000) }
        $errorTask.GetAwaiter().GetResult() | Set-Content -LiteralPath (Join-Path $Directory 'helper-stderr.txt') -Encoding utf8
        $process.Dispose()
    }
    if (!(Test-Path -LiteralPath $observations)) { return [long] 0 }
    return [long] ((Get-Content -LiteralPath $observations | ForEach-Object {
        ($_ | ConvertFrom-Json).bundle_bytes
    } | Measure-Object -Sum).Sum)
}

function Write-ReferenceFetchDiagnostics {
    param(
        [AllowEmptyString()] [string] $Output,
        [AllowEmptyString()] [string] $ErrorOutput,
        [Parameter(Mandatory)] [string] $Directory
    )
    $Output | Set-Content -LiteralPath (Join-Path $Directory 'native-fetch-stdout.txt') -Encoding utf8 -NoNewline
    $ErrorOutput | Set-Content -LiteralPath (Join-Path $Directory 'native-fetch-stderr.txt') -Encoding utf8 -NoNewline
    foreach ($text in $Output, $ErrorOutput) {
        $lines = @($text -split '\r?\n' | Where-Object {
            $_ -and
                $_ -cnotmatch '^Path request for [0-9a-f]{32} on .+$' -and
                $_ -cnotmatch '^Destination [0-9a-f]{32} is now [0-9]+ hops? away on .+$'
        })
        if ($lines.Count) { Write-Host ($lines -join "`n") }
    }
}

function New-ReferenceGatewayConfiguration {
    param(
        [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string[]] $Gateway,
        [ValidateRange(1, 65535)] [int] $Port = 4242
    )
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($hostName in $Gateway) {
        if ($hostName -notmatch '^[a-zA-Z0-9.-]+$') {
            throw 'Gateway must be a DNS hostname or IPv4 address.'
        }
        if (!$seen.Add($hostName)) { throw 'Reference gateways must be distinct.' }
    }
    $lines = @('[reticulum]', 'share_instance = no', 'enable_transport = no', '[interfaces]')
    for ($index = 0; $index -lt $Gateway.Count; $index++) {
        $lines += "  [[CI gateway $($index + 1)]]", '    type = TCPClientInterface',
            '    enabled = yes', "    target_host = $($Gateway[$index])", "    target_port = $Port"
    }
    [pscustomobject]@{
        Configuration = ($lines -join "`n") + "`n"
        Gateways = @($Gateway | ForEach-Object { [pscustomobject]@{ host = $_; port = $Port } })
    }
}
