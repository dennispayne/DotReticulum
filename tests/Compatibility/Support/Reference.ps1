function Get-CompatibilityReferenceRevision {
    $source = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\Interop\reference_environment.py') -Raw
    $match = [regex]::Match($source, '(?m)^PINNED_RNS_SHA\s*=\s*"([a-f0-9]{40})"')
    if (!$match.Success) { throw 'The canonical Python reference pin was not found.' }
    $match.Groups[1].Value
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
