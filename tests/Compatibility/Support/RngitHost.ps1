. (Join-Path $PSScriptRoot 'Reference.ps1')

function Start-CompatibilityRngitHost {
    <#
    .SYNOPSIS
    Starts the actual pinned upstream rngit server adapter on an owned loopback TCP port.
    .DESCRIPTION
    Runs tests/Interop/live_rngit_node.py with the verified upstream checkout and waits, within a
    bounded deadline, for its readiness line. Returns the owned process, readiness data, port and
    asynchronous output readers; stop it with Stop-CompatibilityRngitHost.
    #>
    param(
        [Parameter(Mandatory)] [string] $Python,
        [Parameter(Mandatory)] [string] $Upstream,
        [Parameter(Mandatory)] [string] $Configuration,
        [Parameter(Mandatory)] [string] $Repositories,
        [ValidateRange(1, 600)] [int] $ReadinessSeconds = 60
    )
    $probe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $probe.Start()
    $port = $probe.LocalEndpoint.Port
    $probe.Stop()
    $info = [Diagnostics.ProcessStartInfo]::new((Resolve-Path -LiteralPath $Python).Path)
    $info.UseShellExecute = $false
    $info.WorkingDirectory = $Configuration
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
    $info.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $info.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    $stampConfiguration = Join-Path $Configuration 'stamps.ini'
    Get-CompatibilityStampConfiguration | Set-Content -LiteralPath $stampConfiguration -Encoding utf8NoBOM
    foreach ($argument in @('-u', (Join-Path $PSScriptRoot '..\..\Interop\live_rngit_node.py'), '--config', $Configuration,
            '--tcp-server-port', "$port", '--repositories', $Repositories, '--stamp-config', $stampConfiguration)) {
        $info.ArgumentList.Add($argument)
    }
    $reference = (Resolve-Path -LiteralPath $Upstream).Path
    $info.Environment['DOTRETICULUM_UPSTREAM'] = $reference
    $info.Environment['PYTHONPATH'] = $reference
    $info.Environment['PYTHONUNBUFFERED'] = '1'
    $info.Environment['PYTHONIOENCODING'] = 'utf-8'
    $info.Environment['PYTHONUTF8'] = '1'
    $info.Environment['PYTHONDONTWRITEBYTECODE'] = '1'
    foreach ($key in 'GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_OBJECT_DIRECTORY', 'GIT_ALTERNATE_OBJECT_DIRECTORIES',
        'GITHUB_STEP_SUMMARY', 'GITHUB_ENV', 'GITHUB_OUTPUT', 'GITHUB_PATH', 'GITHUB_STATE', 'DOTRETICULUM_LEGACY_REGRESSION') {
        $null = $info.Environment.Remove($key)
    }
    $process = [Diagnostics.Process]::Start($info)
    $hostProcess = [pscustomobject]@{
        Process = $process; Port = $port; Ready = $null; Output = $null
        Error = $process.StandardError.ReadToEndAsync(); Preamble = [Collections.Generic.List[string]]::new()
    }
    try {
        $deadline = [DateTime]::UtcNow.AddSeconds($ReadinessSeconds)
        while ($null -eq $hostProcess.Ready) {
            $remaining = $deadline - [DateTime]::UtcNow
            if ($remaining.TotalMilliseconds -le 0) { throw "Pinned upstream rngit server did not become ready within $ReadinessSeconds seconds." }
            $line = $process.StandardOutput.ReadLineAsync().WaitAsync($remaining).GetAwaiter().GetResult()
            if ($null -eq $line) { throw "Pinned upstream rngit server exited before readiness: $($hostProcess.Error.GetAwaiter().GetResult())" }
            if ($line.StartsWith('@@')) { $hostProcess.Ready = $line.Substring(2) | ConvertFrom-Json }
            elseif ($hostProcess.Preamble.Count -lt 1000) { $hostProcess.Preamble.Add($line) }
        }
        $hostProcess.Output = $process.StandardOutput.ReadToEndAsync()
    }
    catch {
        Stop-CompatibilityRngitHost $hostProcess
        throw
    }
    $hostProcess
}

function Stop-CompatibilityRngitHost {
    <#
    .SYNOPSIS
    Stops an owned rngit host and optionally saves bounded output tails into Directory.
    #>
    param([Parameter(Mandatory)] [AllowNull()] [object] $HostProcess, [string] $Directory)
    if ($null -eq $HostProcess) { return }
    $process = $HostProcess.Process
    try {
        if (!$process.HasExited) {
            try { $process.StandardInput.WriteLine('quit'); $process.StandardInput.Close() } catch [IO.IOException] { $null = $_ }
            if (!$process.WaitForExit(5000)) {
                $process.Kill($true)
                if (!$process.WaitForExit(5000)) { throw "Owned rngit host process $($process.Id) did not terminate." }
            }
        }
        if ($Directory) {
            $limit = 262144
            $output = (@($HostProcess.Preamble) -join "`n") + "`n"
            if ($HostProcess.Output -and $HostProcess.Output.Wait(5000)) { $output += $HostProcess.Output.GetAwaiter().GetResult() }
            $errorOutput = if ($HostProcess.Error.Wait(5000)) { $HostProcess.Error.GetAwaiter().GetResult() } else { '' }
            foreach ($entry in @(@('host-stdout.txt', $output), @('host-stderr.txt', $errorOutput))) {
                $text = [string] $entry[1]
                if ($text.Length -gt $limit) { $text = "[truncated to last $limit characters]`n" + $text.Substring($text.Length - $limit) }
                $text | Set-Content -LiteralPath (Join-Path $Directory $entry[0]) -Encoding utf8NoBOM -NoNewline
            }
        }
    }
    finally { $process.Dispose() }
}

function Invoke-CompatibilityLocalRngitRetrieval {
    <#
    .SYNOPSIS
    Runs the bounded T001 procedure against a locally run pinned upstream rngit server.
    .DESCRIPTION
    Hosts the canonical reference bundle's pin as refs/heads/main of a bare repository served by the
    actual pinned upstream rngit server on loopback, seeds a client repository with history only
    through the pin's parent, then fetches the missing objects over Reticulum with the candidate
    client (native rngit fetch, or the actual pinned upstream Git helper). Repositories,
    configurations and identities live under Directory/work and are removed afterwards; bounded
    logs and the client interface configuration remain in Directory. Returns observations for the
    caller to assert; the hosted upstream node and public gateways are never contacted.
    #>
    param(
        [Parameter(Mandatory)] [hashtable] $Context,
        [Parameter(Mandatory)] [string] $Directory,
        [ValidateRange(1, 3600)] [int] $TimeoutSeconds = 300
    )
    $invokeGit = {
        param([string[]] $Arguments)
        $result = Invoke-TestProcess git $Arguments -TimeoutSeconds $TimeoutSeconds
        if ($result.Code -ne 0) { throw "Git $($Arguments -join ' ') failed: $($result.Error)" }
        $result.Output.Trim()
    }
    $bundle = (Resolve-Path -LiteralPath (Join-Path $Context.ReferenceDirectory 'reference.bundle')).Path
    $pin = $Context.Revision
    $work = Join-Path $Directory 'work'
    $repositories = Join-Path $work 'repositories'
    $hostRepository = Join-Path $repositories 'reticulum.git'
    $clientRepository = Join-Path $work 'client.git'
    $clientDirectory = Join-Path $work 'client'
    $clientLog = Join-Path $clientDirectory 'rngit\client_log'
    $hostConfiguration = Join-Path $work 'host'
    $null = New-Item -ItemType Directory -Path $repositories, $clientDirectory, $hostConfiguration
    $server = $null
    try {
        $null = & $invokeGit @('init', '--bare', '--initial-branch=main', $hostRepository)
        $null = & $invokeGit @('--git-dir', $hostRepository, 'fetch', '--no-tags', $bundle, '+refs/heads/pinned-reference:refs/heads/main')
        $null = & $invokeGit @('--git-dir', $hostRepository, 'symbolic-ref', 'HEAD', 'refs/heads/main')
        $parent = & $invokeGit @('--git-dir', $hostRepository, 'rev-parse', "$pin^1")
        # Seed through a temporary ref: fetching from the bundle itself would unpack the pin's objects.
        $null = & $invokeGit @('--git-dir', $hostRepository, 'update-ref', 'refs/seed/parent', $parent)
        $null = & $invokeGit @('init', '--bare', '--initial-branch=main', $clientRepository)
        $null = & $invokeGit @('--git-dir', $clientRepository, 'fetch', '--no-tags', $hostRepository, 'refs/seed/parent:refs/heads/main')
        $null = & $invokeGit @('--git-dir', $hostRepository, 'update-ref', '-d', 'refs/seed/parent')
        $initial = Invoke-TestProcess git @('--git-dir', $clientRepository, 'cat-file', '-e', "$pin^{commit}")
        if ($Context.Implementation -eq 'Upstream') {
            $null = New-Item -ItemType Directory -Path (Split-Path $clientLog -Parent)
            "[logging]`nloglevel = 7" | Set-Content -LiteralPath (Join-Path $clientDirectory 'rngit\client_config') -Encoding utf8NoBOM
        }
        $server = Start-CompatibilityRngitHost -Python $Context.Python -Upstream $Context.Upstream `
            -Configuration $hostConfiguration -Repositories $repositories
        $configuration = @(
            '[reticulum]', '  share_instance = no', '  enable_transport = no', '[interfaces]',
            '  [[Local pinned upstream rngit host]]', '    type = TCPClientInterface', '    enabled = yes',
            '    target_host = 127.0.0.1', "    target_port = $($server.Port)"
        ) -join "`n"
        if ($Context.Implementation -eq 'Upstream') { $configuration += "`n`n$(Get-CompatibilityStampConfiguration)" }
        $configuration | Set-Content -LiteralPath (Join-Path $Directory 'client-interfaces.txt') -Encoding utf8NoBOM
        $url = "rns://$($server.Ready.dest)/fixtures/reticulum.git"
        $fetch = @{
            Url = $url; Repository = $clientRepository; Directory = $clientDirectory
            Configuration = $configuration + "`n"; TimeoutSeconds = $TimeoutSeconds
        }
        $failure = $null
        $bytes = [long] 0
        try {
            $bytes = if ($Context.Implementation -eq 'Upstream') {
                Invoke-ReferenceGitFetch @fetch -Python $Context.Python -Upstream $Context.Upstream -Revision $pin -Seed $parent
            }
            else { Invoke-ReferenceGitFetch @fetch -Application $Context.Application }
        }
        catch { $failure = $_.Exception.Message }
        $integrity = Invoke-TestProcess git @('--git-dir', $clientRepository, 'fsck', '--full', '--strict') -TimeoutSeconds $TimeoutSeconds
        $commit = Invoke-TestProcess git @('--git-dir', $clientRepository, 'rev-parse', "$pin^{commit}")
        $tree = Invoke-TestProcess git @('--git-dir', $clientRepository, 'rev-parse', "$pin^{tree}")
        $head = Invoke-TestProcess git @('--git-dir', $clientRepository, 'rev-parse', 'refs/heads/main')
        [pscustomobject]@{
            Url = $url; Port = $server.Port; Ready = $server.Ready; Parent = $parent
            PinInitiallyMissing = ($initial.Code -ne 0); NetworkBundleBytes = $bytes; FetchFailure = $failure
            IntegrityCode = $integrity.Code; IntegrityError = "$($integrity.Error) $($integrity.Output)".Trim()
            Commit = if ($commit.Code -eq 0) { $commit.Output.Trim() }
            Tree = if ($tree.Code -eq 0) { $tree.Output.Trim() }
            Head = if ($head.Code -eq 0) { $head.Output.Trim() }
        }
    }
    finally {
        try { Stop-CompatibilityRngitHost $server -Directory $Directory }
        finally {
            foreach ($name in 'native-fetch-stdout.txt', 'native-fetch-stderr.txt', 'advertised-refs.txt',
                'helper-stdout.txt', 'helper-stderr.txt', 'bundle-observations.jsonl') {
                $file = Join-Path $clientDirectory $name
                if (Test-Path -LiteralPath $file) { Copy-Item -LiteralPath $file -Destination (Join-Path $Directory $name) }
            }
            if (Test-Path -LiteralPath $clientLog) {
                Get-Content -LiteralPath $clientLog -Tail 160 |
                    Set-Content -LiteralPath (Join-Path $Directory 'python-client-log.txt')
            }
            if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
        }
    }
}
