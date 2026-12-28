# Core.ps1
# The check registry, the undo journal and the engine that applies fixes.
# Checks live in checks\*.ps1; facts are gathered in src\Scan.ps1.

$script:WsdVersion = '0.1.0'
$script:WsdChecks = [ordered]@{}
$script:WsdStatusOrder = @{ Problem = 0; Recommended = 1; Optional = 2; Advice = 3; Ok = 4; NotApplicable = 5; Error = 6 }

# ---------- Check registration ----------

function Register-WsdCheck {
    param([Parameter(Mandatory)][hashtable]$Definition)
    $d = $Definition
    foreach ($k in 'Id', 'Name', 'Impact', 'Why', 'Test') {
        if (-not $d.ContainsKey($k) -or $null -eq $d[$k] -or $d[$k] -eq '') { throw "Check '$($d.Id)' is missing '$k'." }
    }
    if ($d.Id -notmatch '^[a-z0-9]+(-[a-z0-9]+)*$') { throw "Check id '$($d.Id)' must be lower-case words joined by dashes." }
    if ($script:WsdChecks.Contains($d.Id)) { throw "Two checks use the id '$($d.Id)'." }
    if ('Big', 'Medium', 'Small' -notcontains $d.Impact) { throw "Check '$($d.Id)': Impact must be Big, Medium or Small." }
    if (-not $d.ContainsKey('Kind')) { $d.Kind = 'Change' }
    if ('Change', 'OneWay', 'Advice' -notcontains $d.Kind) { throw "Check '$($d.Id)': Kind must be Change, OneWay or Advice." }
    if ($d.Kind -eq 'Change' -and (-not $d.Apply -or -not $d.Undo)) { throw "Check '$($d.Id)' is a Change, so it needs Apply and Undo." }
    if ($d.Kind -eq 'OneWay' -and -not $d.Apply) { throw "Check '$($d.Id)' is OneWay, so it needs Apply." }
    if (-not $d.ContainsKey('Tradeoff')) { $d.Tradeoff = '' }
    $script:WsdChecks[$d.Id] = $d
}

function Get-WsdChecks { return @($script:WsdChecks.Values) }
function Get-WsdCheck { param([string]$Id); return $script:WsdChecks[$Id] }

function Get-WsdCheckFiles {
    param([Parameter(Mandatory)][string]$Folder)
    return @(Get-ChildItem -LiteralPath $Folder -Filter '*.ps1' | Sort-Object Name |
            Where-Object { -not $_.Name.StartsWith('_') } | ForEach-Object { $_.FullName })
}

function New-WsdResult {
    param(
        [Parameter(Mandatory)][ValidateSet('Problem', 'Recommended', 'Optional', 'Ok', 'NotApplicable', 'Advice')][string]$Status,
        [Parameter(Mandatory)][string]$Summary,
        [string[]]$Details = @(),
        [object[]]$Items = @()
    )
    return [pscustomobject]@{ Status = $Status; Summary = $Summary; Details = @($Details); Items = @($Items) }
}

function New-WsdItem {
    # One choice inside a list fix (one device, one task, one app).
    param([Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][string]$Label, [string]$Detail = '', [bool]$Suggested = $true, $Data = $null)
    return [pscustomobject]@{ Key = $Key; Label = $Label; Detail = $Detail; Suggested = $Suggested; Data = $Data }
}

# ---------- Running checks ----------

function Invoke-WsdChecks {
    param([Parameter(Mandatory)]$Facts, [string[]]$Only)
    $results = @()
    foreach ($c in Get-WsdChecks) {
        if ($Only -and $Only -notcontains $c.Id) { continue }
        try {
            $r = & $c.Test $Facts
            if (-not $r) { $r = New-WsdResult -Status NotApplicable -Summary 'No result.' }
        } catch {
            $r = [pscustomobject]@{ Status = 'Error'; Summary = "Check failed: $($_.Exception.Message)"; Details = @(); Items = @() }
        }
        $results += [pscustomobject]@{ Check = $c; Result = $r }
    }
    # The id is the last key, so the order is the same on every PowerShell.
    return @($results | Sort-Object { $script:WsdStatusOrder[$_.Result.Status] }, { @{ Big = 0; Medium = 1; Small = 2 }[$_.Check.Impact] }, { $_.Check.Id })
}

# ---------- Journal ----------

function Get-WsdJournalPath { return (Join-Path (Get-WsdDataDir) 'journal.json') }

function Read-WsdJournal {
    $p = Get-WsdJournalPath
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    $raw = Get-Content -LiteralPath $p -Raw
    if (-not $raw -or -not $raw.Trim()) { return @() }
    # Windows PowerShell 5.1 returns a JSON array as one object; foreach unrolls it.
    $parsed = ConvertFrom-Json $raw
    foreach ($x in $parsed) { $x }
}

function Write-WsdJournal {
    param([object[]]$Entries)
    $dir = Get-WsdDataDir
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $json = ConvertTo-Json -InputObject @($Entries) -Depth 8
    Set-Content -LiteralPath (Get-WsdJournalPath) -Value $json -Encoding UTF8
}

function Add-WsdJournalEntry {
    param([Parameter(Mandatory)][string]$CheckId, [Parameter(Mandatory)][string]$Label, $UndoData)
    $entries = @(Read-WsdJournal)
    $entry = [pscustomobject]@{
        Id = [guid]::NewGuid().ToString('N').Substring(0, 8)
        Time = (Get-WsdNow).ToString('s')
        CheckId = $CheckId
        Label = $Label
        UndoData = $UndoData
        Undone = $false
    }
    Write-WsdJournal -Entries ($entries + $entry)
    return $entry
}

function ConvertFrom-WsdJournalTime {
    # Times are stored as local time in the sortable 'yyyy-MM-ddTHH:mm:ss' form.
    # PowerShell 7 turns them back into dates when it reads the JSON; 5.1 keeps text.
    param([Parameter(Mandatory)]$Text)
    if ($Text -is [datetime]) { return $Text }
    return [datetime]::ParseExact([string]$Text, 's', [Globalization.CultureInfo]::InvariantCulture)
}

# ---------- One-way history ----------

function Get-WsdDonePath { return (Join-Path (Get-WsdDataDir) 'done.json') }

function Read-WsdDone {
    $p = Get-WsdDonePath
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    $raw = Get-Content -LiteralPath $p -Raw
    if (-not $raw -or -not $raw.Trim()) { return @() }
    foreach ($x in (ConvertFrom-Json $raw)) { $x }
}

function Add-WsdDoneEntry {
    param([Parameter(Mandatory)][string]$Label, [object[]]$Result = @())
    $dir = Get-WsdDataDir
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $entry = [pscustomobject]@{ Time = (Get-WsdNow).ToString('s'); Label = $Label; Result = @($Result | ForEach-Object { [string]$_ }) }
    $all = @(Read-WsdDone) + $entry
    Set-Content -LiteralPath (Get-WsdDonePath) -Value (ConvertTo-Json -InputObject @($all) -Depth 5) -Encoding UTF8
}

# ---------- Apply and undo ----------

function Invoke-WsdApply {
    # Applies one check with the chosen items. Returns the journal entry, or $null.
    param([Parameter(Mandatory)]$Check, [Parameter(Mandatory)]$Facts, [object[]]$Selected = @())
    if ($Check.Kind -eq 'Advice') { return $null }
    $undo = & $Check.Apply $Facts @($Selected)
    if ($Check.Kind -eq 'OneWay') {
        # One-way actions cannot be undone, but they are kept in the history.
        Add-WsdDoneEntry -Label $Check.Name -Result @($undo)
        return [pscustomobject]@{ CheckId = $Check.Id; OneWay = $true; Result = @($undo) }
    }
    if ($null -eq $undo) { return $null }
    return Add-WsdJournalEntry -CheckId $Check.Id -Label $Check.Name -UndoData $undo
}

function Invoke-WsdUndoEntry {
    param([Parameter(Mandatory)]$Entry)
    $check = Get-WsdCheck -Id $Entry.CheckId
    if (-not $check) { throw "This version does not know the fix '$($Entry.CheckId)', so it cannot undo it." }
    & $check.Undo $Entry.UndoData
    $entries = @(Read-WsdJournal)
    foreach ($e in $entries) { if ($e.Id -eq $Entry.Id) { $e.Undone = $true } }
    Write-WsdJournal -Entries $entries
}

function Get-WsdOpenJournalEntries {
    return @(Read-WsdJournal | Where-Object { -not $_.Undone } | Sort-Object Time -Descending)
}

