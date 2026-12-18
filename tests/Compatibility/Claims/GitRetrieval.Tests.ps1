param([hashtable] $Context)

# Bounded acceptance: the candidate Git client (native rngit fetch for DotReticulum; the actual
# pinned upstream Git helper for the Upstream baseline) retrieves initially missing pinned objects
# over Reticulum from an actual pinned upstream rngit server that this harness runs on loopback.
# This is seeded incremental retrieval only. It is not public-network or hosted-node retrieval,
# a fresh clone, push/hosting, or publisher authentication; the hosted upstream node and public
# gateways are never contacted.
BeforeAll {
    . (Join-Path $PSScriptRoot '..\Support\Candidate.ps1')
    . (Join-Path $PSScriptRoot '..\Support\RngitHost.ps1')
}

Describe 'Git over Reticulum retrieval from a pinned upstream rngit host' {
    It 'retrieves initially missing pinned objects from a local pinned upstream rngit server using the candidate client' -Tag 'T001', 'C001' {
        if (!$Context.ReferenceDirectory) {
            Set-ItResult -Skipped -Because 'No provisioned reference was requested; supply -ProvisionReference or a provisioned -ReferenceDirectory.'
            return
        }
        $bundle = Join-Path $Context.ReferenceDirectory 'reference.bundle'
        $provenance = Join-Path $Context.ReferenceDirectory 'reference-provenance.json'
        foreach ($required in $bundle, $provenance) {
            if (!(Test-Path -LiteralPath $required -PathType Leaf)) { throw "The provisioned reference is missing $required." }
        }
        $canonical = Get-Content -LiteralPath $provenance -Raw | ConvertFrom-Json
        $pinnedTree = Get-CompatibilityReferenceTree
        $canonical.pin | Should -BeExactly $Context.Revision
        $canonical.pinTree | Should -BeExactly $pinnedTree
        $canonical.bundleSha256 | Should -BeExactly (Get-FileHash -LiteralPath $bundle -Algorithm SHA256).Hash
        Initialize-CompatibilityCandidate $Context
        Assert-CompatibilityStampSupport $Context
        $directory = New-CompatibilityCaseDirectory $Context 'T001'
        $result = Invoke-CompatibilityLocalRngitRetrieval -Context $Context -Directory $directory

        $result.Ready.pin | Should -BeExactly $Context.Revision
        [IO.Path]::GetFullPath($result.Ready.source) |
            Should -BeExactly ([IO.Path]::GetFullPath((Join-Path $Context.Upstream (Join-Path 'RNS' '__init__.py'))))
        $result.Ready.dest | Should -Match '^[0-9a-f]{32}$'
        $result.PinInitiallyMissing | Should -BeTrue
        $result.FetchFailure | Should -BeNullOrEmpty
        $result.NetworkBundleBytes | Should -BeGreaterThan 0
        $result.IntegrityCode | Should -Be 0 -Because $result.IntegrityError
        $result.Commit | Should -BeExactly $Context.Revision
        $result.Head | Should -BeExactly $Context.Revision
        $result.Tree | Should -BeExactly $pinnedTree
        $result.Tree | Should -BeExactly $canonical.pinTree
        $applicationSha256 = if ($Context.Implementation -eq 'DotReticulum') {
            (Get-FileHash -LiteralPath $Context.Application -Algorithm SHA256).Hash
        }
        [ordered]@{
            candidate = $Context.Implementation
            source = 'local-pinned-upstream-rngit'
            url = $result.Url
            hostDestination = $result.Ready.dest
            hostSource = $result.Ready.source
            loopbackHost = '127.0.0.1'
            loopbackPort = $result.Port
            hostedNodeContacted = $false
            seed = $result.Parent
            seedSource = 'Canonical reference bundle; only history through the parent of the pin'
            pin = $Context.Revision
            pinTree = $result.Tree
            pinInitiallyMissing = $result.PinInitiallyMissing
            head = $result.Head
            networkBundleBytes = $result.NetworkBundleBytes
            referenceSource = $canonical.source
            referenceBundleSha256 = $canonical.bundleSha256
            publisherAuthenticated = $false
            applicationSha256 = $applicationSha256
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Context.OutputDirectory 'retrieval-provenance.json') -Encoding utf8
    }
}
