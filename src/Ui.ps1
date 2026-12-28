# Ui.ps1
# Everything that prints or asks. Kept apart from Core so the engine can be tested.

function Write-WsdLine { param([string]$Text = '', [string]$Color = 'Gray'); Write-Host $Text -ForegroundColor $Color }

function Write-WsdWrapped {
    param([string]$Text, [string]$Indent = '      ', [string]$Color = 'Gray', [int]$Width = 92)
    $line = $Indent
    foreach ($w in ($Text -split '\s+')) {
        if ($line.Length + $w.Length + 1 -gt $Width -and $line.Trim()) { Write-WsdLine $line $Color; $line = $Indent }
        if ($line.Trim()) { $line += ' ' }
        $line += $w
    }
    if ($line.Trim()) { Write-WsdLine $line $Color }
}

function Get-WsdStatusColor {
    param([string]$Status)
    switch ($Status) { 'Problem' { 'Red' } 'Recommended' { 'Yellow' } 'Optional' { 'Cyan' } 'Advice' { 'Magenta' } 'Ok' { 'Green' } 'Error' { 'Red' } default { 'DarkGray' } }
}

function Show-WsdFacts {
    param([Parameter(Mandatory)]$Facts)
    Write-WsdLine ''
    Write-WsdLine ("wsl-doctor {0}" -f $script:WsdVersion) Cyan
    foreach ($n in $Facts.NotFound) { Write-WsdLine ("  No distro named '{0}'; it is left out." -f $n) Yellow }
    $distros = @($Facts.Distros)
    if ($distros.Count -eq 0) {
        if (-not $Facts.NotFound.Count) { Write-WsdLine '  No WSL Linux distros are installed for this Windows user, so there is nothing inside WSL to check.' }
    } else {
        $v = 'an older WSL without "wsl --version"'
        if ($Facts.WslVersion) { $v = 'WSL ' + $Facts.WslVersion.ToString() }
        Write-WsdLine ("  {0}, {1} distro(s):" -f $v, $distros.Count)
        foreach ($d in $distros) {
            $parts = @('WSL ' + $d.Version)
            if ($d.Running) { $parts += 'was running' }
            if ($null -ne $d.OnDisk) {
                $s = 'disk file ' + (Format-WsdSize $d.OnDisk)
                if ($d.Sparse) { $s += ' (sparse)' }
                $parts += $s
            }
            if ($null -ne $d.Used) { $parts += ('files inside ' + (Format-WsdSize $d.Used)) }
            Write-WsdLine ('    {0}: {1}' -f $d.Name, ($parts -join ', '))
        }
    }
    if (@($Facts.Docker).Count) {
        $t = [int64]0
        foreach ($x in $Facts.Docker) { $t += $x.OnDisk }
        Write-WsdLine ('  Docker Desktop disk: {0}' -f (Format-WsdSize $t))
    }
    foreach ($e in $Facts.Errors) { Write-WsdLine ('  Could not read ' + $e) DarkYellow }
}

function Show-WsdScan {
    param([Parameter(Mandatory)][object[]]$Results)
    $n = 0
    $numbered = @()
    foreach ($r in $Results) {
        $s = $r.Result.Status
        if ($s -eq 'NotApplicable') { continue }
        Write-WsdLine ''
        $tag = $s.ToUpper()
        if ($s -eq 'Problem') { $tag = 'FOUND' }
        if ($s -eq 'Recommended' -or $s -eq 'Optional') {
            $n++
            $numbered += $r
            Write-WsdLine ("{0,2}. [{1}] {2}" -f $n, $tag, $r.Check.Name) (Get-WsdStatusColor $s)
        } else {
            Write-WsdLine ("    [{0}] {1}" -f $tag, $r.Check.Name) (Get-WsdStatusColor $s)
        }
        Write-WsdWrapped $r.Result.Summary
        foreach ($d in $r.Result.Details) {
            $c = 'DarkGray'
            if ($d -like 'To do:*') { $c = 'Gray' }
            Write-WsdWrapped ('- ' + $d) '      ' $c
        }
        if ($s -eq 'Recommended' -or $s -eq 'Optional') {
            Write-WsdWrapped ('Why: ' + $r.Check.Why) '      ' 'DarkGray'
            if ($r.Check.Tradeoff) { Write-WsdWrapped ('You give up: ' + $r.Check.Tradeoff) '      ' 'DarkGray' }
            if ($r.Check.AskFirst) { Write-WsdWrapped ('Asks before it runs; "fix -Yes" skips it unless you add -Only ' + $r.Check.Id + '.') '      ' 'DarkGray' }
            foreach ($i in $r.Result.Items) {
                $mark = ' '
                if ($i.Suggested) { $mark = '*' }
                $extra = ''
                if ($i.Detail) { $extra = '  (' + $i.Detail + ')' }
                Write-WsdLine ("        {0} {1}{2}" -f $mark, $i.Label, $extra) DarkGray
            }
        }
    }
    $na = @($Results | Where-Object { $_.Result.Status -eq 'NotApplicable' }).Count
    if ($na) { Write-WsdLine ''; Write-WsdLine ("    {0} check(s) do not apply here." -f $na) DarkGray }
    return $numbered
}

function ConvertFrom-WsdNumberList {
    # "1,3 5-7" -> 1,3,5,6,7
    param([string]$Text, [int]$Max)
    $out = @()
    foreach ($part in ($Text -split '[,\s]+')) {
        if ($part -match '^(\d+)-(\d+)$') { $a = [int]$Matches[1]; $b = [int]$Matches[2]; for ($i = $a; $i -le $b; $i++) { $out += $i } }
        elseif ($part -match '^\d+$') { $out += [int]$part }
    }
    return @($out | Where-Object { $_ -ge 1 -and $_ -le $Max } | Select-Object -Unique)
}

function Get-WsdAutoSelection {
    # What "fix -Yes" applies: Recommended fixes (plus Optional with
    # -IncludeOptional), each with its suggested items. A check marked
    # AskFirst runs only when its id is named in -Only.
    param([Parameter(Mandatory)][object[]]$Results, [switch]$IncludeOptional, [string[]]$Only)
    $out = @()
    foreach ($r in $Results) {
        if ($r.Check.Kind -eq 'Advice') { continue }
        if ($r.Check.AskFirst -and -not ($Only -and $Only -contains $r.Check.Id)) { continue }
        $ok = $r.Result.Status -eq 'Recommended' -or ($IncludeOptional -and $r.Result.Status -eq 'Optional')
        if (-not $ok) { continue }
        $items = @($r.Result.Items | Where-Object { $_.Suggested })
        if ($r.Result.Items.Count -gt 0 -and $items.Count -eq 0) { continue }
        $out += [pscustomobject]@{ Entry = $r; Items = $items }
    }
    return $out
}

function Read-WsdItemChoice {
    param([Parameter(Mandatory)]$Entry)
    $items = @($Entry.Result.Items)
    if ($items.Count -eq 0) { return @() }
    Write-WsdLine ("  {0}:" -f $Entry.Check.Name) Cyan
    for ($i = 0; $i -lt $items.Count; $i++) {
        $mark = ' '
        if ($items[$i].Suggested) { $mark = '*' }
        $extra = ''
        if ($items[$i].Detail) { $extra = '  (' + $items[$i].Detail + ')' }
        Write-WsdLine ("    {0,2}. {1} {2}{3}" -f ($i + 1), $mark, $items[$i].Label, $extra)
    }
    $a = Read-Host '  Which ones? Enter for the ones marked *, numbers like 1,3, A for all, N for none'
    if (-not $a.Trim()) { return @($items | Where-Object { $_.Suggested }) }
    if ($a -match '^\s*[aA]') { return $items }
    if ($a -match '^\s*[nN]') { return @() }
    return @(ConvertFrom-WsdNumberList -Text $a -Max $items.Count | ForEach-Object { $items[$_ - 1] })
}

function Confirm-WsdAskFirst {
    # One plain question before a step that stops WSL or deletes files.
    param([Parameter(Mandatory)]$Entry)
    Write-WsdLine ''
    Write-WsdLine ('  {0}' -f $Entry.Check.Name) Yellow
    if ($Entry.Check.Tradeoff) { Write-WsdWrapped $Entry.Check.Tradeoff '    ' 'Yellow' }
    $a = Read-Host '  Go ahead? Y = yes, anything else = skip'
    return ($a -match '^\s*[yY]')
}

function Invoke-WsdApplyPlan {
    param([Parameter(Mandatory)]$Facts, [Parameter(Mandatory)][object[]]$Plan)
    $applied = 0
    $config = $false
    foreach ($p in $Plan) {
        $c = $p.Entry.Check
        if ($p.Entry.Result.Items.Count -gt 0 -and @($p.Items).Count -eq 0) { continue }
        try {
            $entry = Invoke-WsdApply -Check $c -Facts $Facts -Selected @($p.Items)
            if ($entry) {
                $applied++
                Write-WsdLine ("  done   {0}" -f $c.Name) Green
                if ($entry.OneWay) { foreach ($line in @($entry.Result)) { if ($line) { Write-WsdWrapped ([string]$line) '         ' 'Gray' } } }
                if ($c.ChangesConfig) { $config = $true }
            }
            else { Write-WsdLine ("  skip   {0} (nothing to change)" -f $c.Name) DarkGray }
        } catch {
            Write-WsdLine ("  failed {0}: {1}" -f $c.Name, $_.Exception.Message) Red
        }
    }
    Write-WsdLine ''
    if ($applied -gt 0) {
        if ($config) { Write-WsdLine '.wslconfig changes take effect the next time WSL starts (after "wsl --shutdown" or a restart).' DarkGray }
        Write-WsdLine 'Settings can be put back with: undo. Deleted files and compacted disks are one-way.' DarkGray
    }
    return $applied
}

function Invoke-WsdFixCommand {
    param([Parameter(Mandatory)]$Facts, [switch]$Yes, [switch]$IncludeOptional, [string[]]$Only)
    $results = @(Invoke-WsdChecks -Facts $Facts -Only $Only)
    if ($Yes) {
        $plan = @(Get-WsdAutoSelection -Results $results -IncludeOptional:$IncludeOptional -Only $Only)
        foreach ($n in $Facts.NotFound) { Write-WsdLine ("  No distro named '{0}'; nothing was done to it." -f $n) Yellow }
        $skipped = 0
        foreach ($r in $results) {
            $wanted = $r.Result.Status -eq 'Recommended' -or ($IncludeOptional -and $r.Result.Status -eq 'Optional')
            if ($wanted -and $r.Check.AskFirst -and -not ($Only -and $Only -contains $r.Check.Id)) {
                Write-WsdLine ('  asks first, skipped: {0}. To run it: fix -Yes -Only {1}' -f $r.Check.Name, $r.Check.Id) DarkGray
                $skipped++
            }
        }
        if ($plan.Count -eq 0) {
            if ($skipped) { Write-WsdLine 'Nothing else recommended to change.' Green } else { Write-WsdLine 'Nothing recommended to change.' Green }
            return 0
        }
        return Invoke-WsdApplyPlan -Facts $Facts -Plan $plan
    }
    Show-WsdFacts $Facts
    $numbered = @(Show-WsdScan -Results $results)
    $changeable = @($numbered | Where-Object { $_.Check.Kind -ne 'Advice' })
    if ($changeable.Count -eq 0) { Write-WsdLine ''; Write-WsdLine 'Nothing to change. Any advice above is for you to follow by hand.' Green; return 0 }
    Write-WsdLine ''
    $a = Read-Host 'Which fixes? R = all Recommended, A = all, numbers like 1,3, Enter = none'
    $chosen = @()
    if ($a -match '^\s*[rR]') { $chosen = @($numbered | Where-Object { $_.Result.Status -eq 'Recommended' }) }
    elseif ($a -match '^\s*[aA]') { $chosen = $numbered }
    elseif ($a.Trim()) { $chosen = @(ConvertFrom-WsdNumberList -Text $a -Max $numbered.Count | ForEach-Object { $numbered[$_ - 1] }) }
    $chosen = @($chosen | Where-Object { $_.Check.Kind -ne 'Advice' })
    if ($chosen.Count -eq 0) { Write-WsdLine 'Nothing changed.'; return 0 }
    $plan = @()
    foreach ($c in $chosen) {
        $items = @()
        if ($c.Result.Items.Count -gt 0) { $items = @(Read-WsdItemChoice -Entry $c); if ($items.Count -eq 0) { continue } }
        if ($c.Check.AskFirst -and -not (Confirm-WsdAskFirst -Entry $c)) { Write-WsdLine ('  skipped {0}' -f $c.Check.Name) DarkGray; continue }
        $plan += [pscustomobject]@{ Entry = $c; Items = $items }
    }
    if ($plan.Count -eq 0) { Write-WsdLine 'Nothing changed.'; return 0 }
    return Invoke-WsdApplyPlan -Facts $Facts -Plan $plan
}

function Invoke-WsdUndoCommand {
    param([switch]$All)
    $open = @(Get-WsdOpenJournalEntries)
    if ($open.Count -eq 0) { Write-WsdLine 'There is nothing to undo.' Green; return 0 }
    $pick = $open
    if (-not $All) {
        for ($i = 0; $i -lt $open.Count; $i++) {
            Write-WsdLine ("  {0,2}. {1}  ({2})" -f ($i + 1), $open[$i].Label, ((ConvertFrom-WsdJournalTime $open[$i].Time).ToString('yyyy-MM-dd HH:mm')))
        }
        $a = Read-Host 'Undo which? A = all, numbers like 1,2, Enter = none'
        if ($a -match '^\s*[aA]') { $pick = $open }
        elseif ($a.Trim()) { $pick = @(ConvertFrom-WsdNumberList -Text $a -Max $open.Count | ForEach-Object { $open[$_ - 1] }) }
        else { return 0 }
    }
    $n = 0
    foreach ($e in $pick) {
        try { Invoke-WsdUndoEntry -Entry $e; $n++; Write-WsdLine ("  undone {0}" -f $e.Label) Green }
        catch { Write-WsdLine ("  failed {0}: {1}" -f $e.Label, $_.Exception.Message) Red }
    }
    return $n
}

function Show-WsdHistory {
    $entries = @(Read-WsdJournal | Sort-Object Time)
    Write-WsdLine ''
    Write-WsdLine 'Settings changed (can be undone)' Cyan
    if ($entries.Count -eq 0) { Write-WsdLine '  None yet.' DarkGray }
    foreach ($e in $entries) {
        $state = 'active'
        if ($e.Undone) { $state = 'undone' }
        Write-WsdLine ('  {0}  {1}  ({2})' -f (ConvertFrom-WsdJournalTime $e.Time).ToString('yyyy-MM-dd HH:mm'), $e.Label, $state)
    }
    $done = @(Read-WsdDone | Sort-Object Time)
    Write-WsdLine ''
    Write-WsdLine 'One-way actions (disks compacted, files deleted, memory given back)' Cyan
    if ($done.Count -eq 0) { Write-WsdLine '  None yet.' DarkGray }
    foreach ($d in $done) {
        Write-WsdLine ('  {0}  {1}' -f (ConvertFrom-WsdJournalTime $d.Time).ToString('yyyy-MM-dd HH:mm'), $d.Label)
        foreach ($line in @($d.Result)) { if ($line) { Write-WsdLine ('      ' + $line) DarkGray } }
    }
}
