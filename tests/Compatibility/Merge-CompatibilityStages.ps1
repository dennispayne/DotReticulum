#Requires -Version 7.0

<#
.SYNOPSIS
Combines separately executed retrieval and remaining Compatibility cases.
.DESCRIPTION
Preserves actual Pester outcomes from each stage. The retrieval report must
contain T001 and execute nothing else; the remaining-stage report must not execute
T001. Remaining results are kept regardless of T001's outcome, because they depend
only on the provisioned reference. Either report may be missing (its cases then stay
visibly NotRun), but at least one is required, and both must describe the same
discovered tests and reference revision.
.PARAMETER Retrieval
Optional JSON report from the retrieval stage.
.PARAMETER Remaining
Optional JSON report from the remaining stage.
.PARAMETER Output
Destination for the combined JSON report.
.EXAMPLE
.\Merge-CompatibilityStages.ps1 -Retrieval retrieval.json -Remaining remaining.json -Output combined.json
#>
[CmdletBinding()]
param(
    [string] $Retrieval,
    [string] $Remaining,
    [Parameter(Mandatory)] [string] $Output
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Support\Reference.ps1')
$pin = Get-CompatibilityReferenceRevision

function Read-Stage([string] $Path) {
    $rows = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable -NoEnumerate
    if ($rows -isnot [array] -or !$rows.Count) { throw "Stage report must be a nonempty array: $Path" }
    $tests = [ordered]@{}
    foreach ($row in $rows) {
        if ($row -isnot [System.Collections.IDictionary]) { throw "Malformed stage record: $Path" }
        foreach ($field in 'Id', 'ClaimId', 'Name', 'Result', 'File', 'Line', 'Revision') {
            if (!$row.Contains($field)) { throw "Missing $field in stage report: $Path" }
        }
        if ($row.Id -isnot [string] -or $row.Id -cnotmatch '^T[0-9]{3,}$' -or $tests.Contains($row.Id)) {
            throw "Invalid or duplicate test ID in stage report: $Path"
        }
        if ($row.Revision -cne $pin -or $row.Result -cnotin 'Passed', 'Failed', 'Skipped', 'NotRun', 'Inconclusive') {
            throw "Invalid revision or outcome for $($row.Id) in stage report: $Path"
        }
        $tests[$row.Id] = $row
    }
    return ,$tests
}

if (!$Retrieval -and !$Remaining) { throw 'At least one stage report is required.' }
$results = if (!$Retrieval) {
    $other = Read-Stage $Remaining
    if (!$other.Contains('T001') -or $other['T001'].Result -cne 'NotRun') { throw 'The remaining stage unexpectedly executed T001.' }
    @($other.Values)
}
else {
    $retrieved = Read-Stage $Retrieval
    if (!$retrieved.Contains('T001')) { throw 'The retrieval stage is missing T001.' }
    foreach ($id in $retrieved.Keys) {
        if ($id -ne 'T001' -and $retrieved[$id].Result -cne 'NotRun') {
            throw "The retrieval stage unexpectedly executed $id."
        }
    }
    if ($Remaining) {
        $other = Read-Stage $Remaining
        if ($other.Count -ne $retrieved.Count) { throw 'Stage reports have different test inventories.' }
        foreach ($id in $retrieved.Keys) {
            if (!$other.Contains($id)) { throw "Remaining stage is missing $id." }
            foreach ($field in 'ClaimId', 'Name', 'File', 'Line', 'Revision') {
                if ($retrieved[$id][$field] -cne $other[$id][$field]) {
                    throw "Stage reports disagree on $field for $id."
                }
            }
        }
        if ($other['T001'].Result -cne 'NotRun') { throw 'The remaining stage unexpectedly executed T001.' }
        @($retrieved.Keys | ForEach-Object { if ($_ -eq 'T001') { $retrieved[$_] } else { $other[$_] } })
    }
    else { @($retrieved.Values) }
}
ConvertTo-Json -InputObject $results -Depth 5 | Set-Content -LiteralPath $Output -Encoding utf8
