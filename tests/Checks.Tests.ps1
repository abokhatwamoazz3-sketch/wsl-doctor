# Runs every check against the made-up PCs in Profiles.ps1.

function Get-WsdTestResult { param($Facts, [string]$Id); return @(Invoke-WsdChecks -Facts $Facts -Only @($Id))[0].Result }
function Get-WsdCallList { return @($script:Fake.Calls) -join ' | ' }
function Get-WsdB64 { param($Bytes); if ($null -eq $Bytes) { return '' } return [Convert]::ToBase64String([byte[]]$Bytes) }

It 'every check is complete and has a unique id' {
    Assert-Equal 'disk-space,docker-disk,memory-reclaim,reclaim-now,sparse-disk,zone-identifier' ((@(Get-WsdChecks) | ForEach-Object { $_.Id } | Sort-Object) -join ',')
    foreach ($c in Get-WsdChecks) { Assert-True ($c.Why.Length -gt 40) "$($c.Id) needs a real Why" }
    foreach ($c in Get-WsdChecks | Where-Object { $_.Kind -ne 'Advice' }) { Assert-True ($c.Tradeoff.Length -gt 20) "$($c.Id) needs a Tradeoff" }
}

It 'a PC without WSL: nothing applies and wsl.exe is never started' {
    $f = Use-WsdProfile 'no-wsl'
    $applies = @(Invoke-WsdChecks -Facts $f | Where-Object { $_.Result.Status -ne 'NotApplicable' })
    Assert-Equal 0 $applies.Count (($applies | ForEach-Object { $_.Check.Id + ': ' + $_.Result.Summary }) -join '; ')
    Assert-Equal '' (Get-WsdCallList)
    Assert-Equal 0 @($f.Errors).Count
}

It 'a bloated developer PC gets the right advice for each part' {
    $f = Use-WsdProfile 'bloated'
    Assert-Equal 'Debian,Legacy-WSL1,Ubuntu-22.04' ((@($f.Distros) | ForEach-Object { $_.Name }) -join ',') 'Docker Desktop distros are left to the docker check'
    Assert-Equal '2.3.26.0' $f.WslVersion.ToString()
    $disk = Get-WsdTestResult $f 'disk-space'
    Assert-Equal 'Recommended' $disk.Status
    Assert-True ($disk.Summary -match '42\.0 GB') $disk.Summary
    $items = @($disk.Items)
    Assert-Equal 2 $items.Count
    Assert-True (@($items | Where-Object { $_.Key -eq 'Ubuntu-22.04' })[0].Suggested) 'Ubuntu: 42 GB of 60 GB'
    Assert-True (-not @($items | Where-Object { $_.Key -eq 'Debian' })[0].Suggested) 'Debian: 3 GB is not worth a shutdown'
    Assert-Equal 'Optional' (Get-WsdTestResult $f 'sparse-disk').Status
    Assert-Equal 2 @((Get-WsdTestResult $f 'sparse-disk').Items).Count
    Assert-Equal 'Optional' (Get-WsdTestResult $f 'memory-reclaim').Status
    $rn = Get-WsdTestResult $f 'reclaim-now'
    Assert-Equal 'Optional' $rn.Status
    Assert-True ($rn.Summary -match 'VmmemWSL uses 6\.0 GB') $rn.Summary
    $z = Get-WsdTestResult $f 'zone-identifier'
    Assert-Equal 'Optional' $z.Status
    Assert-True ($z.Summary -match '^3 ') $z.Summary
    Assert-Equal 'Advice' (Get-WsdTestResult $f 'docker-disk').Status
}

It 'disks under 5 GB are not started to measure them' {
    $f = Use-WsdProfile 'reclaim-off'
    Assert-True ((Get-WsdCallList) -notmatch 'df ') (Get-WsdCallList)
    Assert-Equal 'Ok' (Get-WsdTestResult $f 'disk-space').Status
}

It 'fix -Yes never runs the checks that ask first unless they are named in -Only' {
    $f = Use-WsdProfile 'bloated'
    $results = @(Invoke-WsdChecks -Facts $f)
    Assert-Equal 0 @(Get-WsdAutoSelection -Results $results).Count 'disk-space is Recommended but asks first'
    $opt = @(Get-WsdAutoSelection -Results $results -IncludeOptional | ForEach-Object { $_.Entry.Check.Id } | Sort-Object)
    Assert-Equal 'memory-reclaim,reclaim-now,sparse-disk' ($opt -join ',') 'zone-identifier asks first too'
    $named = @(Get-WsdAutoSelection -Results $results -Only @('disk-space'))
    Assert-Equal 1 $named.Count
    Assert-Equal 'Ubuntu-22.04' (@($named[0].Items) | ForEach-Object { $_.Key }) 'only the suggested distro'
}

It 'compacting trims, shuts WSL down once, compacts and reports what came back' {
    $f = Use-WsdProfile 'bloated'
    $script:Fake.Calls.Clear()
    $plan = @(Get-WsdAutoSelection -Results @(Invoke-WsdChecks -Facts $f -Only 'disk-space') -Only @('disk-space'))
    $n = Invoke-WsdApplyPlan -Facts $f -Plan $plan 6> $null
    Assert-Equal 1 $n
    $path = (Get-WsdFakeDistro 'Ubuntu-22.04').VhdPath
    Assert-Equal ("trim Ubuntu-22.04 | shutdown | compact $path") (Get-WsdCallList)
    $done = @(Read-WsdDone)
    Assert-Equal 1 $done.Count
    Assert-True (($done[0].Result -join ' ') -match 'Ubuntu-22\.04: 60\.0 GB -> 19\.0 GB, 41\.0 GB given back') ($done[0].Result -join ' ')
    Assert-Equal 0 @(Get-WsdOpenJournalEntries).Count 'compacting is one-way, nothing to undo'
}

It 'a sparse disk is trimmed but not compacted, and a failed disk does not stop the others' {
    $f = Use-WsdProfile 'sparse-bloated'
    $script:Fake.Calls.Clear()
    $u = (Get-WsdFakeDistro 'Ubuntu-24.04').VhdPath
    $script:Fake.CompactFails = @($u)
    $r = Get-WsdTestResult $f 'disk-space'
    Assert-Equal 2 @($r.Items | Where-Object { $_.Suggested }).Count
    Assert-True (@($r.Items | Where-Object { $_.Key -eq 'Fedora-Example' })[0].Detail -match 'trim only')
    Assert-True ($r.Summary -match '^About 30\.0 GB .* 1 disk file.*1 sparse disk') $r.Summary
    $out = @(Invoke-WsdApply -Check (Get-WsdCheck 'disk-space') -Facts $f -Selected @($r.Items)).Result
    Assert-Equal ("trim Fedora-Example | trim Ubuntu-24.04 | shutdown | compact $u") (Get-WsdCallList)
    Assert-True (($out -join ' ') -match 'Ubuntu-24\.04: compacting failed') ($out -join ' ')
    Assert-True (($out -join ' ') -match 'Fedora-Example: .* \(sparse disk, trimmed only\)') ($out -join ' ')
}

It 'a disk file still in use after shutdown is skipped, not forced' {
    $f = Use-WsdProfile 'bloated'
    $script:Fake.Locked = @((Get-WsdFakeDistro 'Ubuntu-22.04').VhdPath)
    $r = Get-WsdTestResult $f 'disk-space'
    $out = @((Invoke-WsdApply -Check (Get-WsdCheck 'disk-space') -Facts $f -Selected @($r.Items | Where-Object { $_.Suggested })).Result)
    Assert-True ((Get-WsdCallList) -notmatch 'compact') (Get-WsdCallList)
    Assert-True (($out -join ' ') -match 'still in use') ($out -join ' ')
}

It 'naming a distro in -Only never touches another distro' {
    $f = Use-WsdProfile 'bloated' -Distros @('Debian', 'Nope')
    Assert-Equal 'Debian' ((@($f.Distros) | ForEach-Object { $_.Name }) -join ',')
    Assert-Equal 'Nope' ($f.NotFound -join ',')
    Assert-True ((Get-WsdCallList) -notmatch 'Ubuntu') (Get-WsdCallList)
    $r = Get-WsdTestResult $f 'sparse-disk'
    [void](Invoke-WsdApply -Check (Get-WsdCheck 'sparse-disk') -Facts $f -Selected @($r.Items))
    $rn = Get-WsdTestResult $f 'reclaim-now'
    Assert-Equal 'NotApplicable' $rn.Status 'Ubuntu is the one running, and it was not named'
    Assert-True ((Get-WsdCallList) -notmatch 'Ubuntu') (Get-WsdCallList)
    Assert-True (-not (Get-WsdFakeDistro 'Ubuntu-22.04').Sparse)
}

It 'sparse disks: apply then undo puts each distro back' {
    $f = Use-WsdProfile 'bloated'
    $script:Fake.Calls.Clear()
    $r = Get-WsdTestResult $f 'sparse-disk'
    $e = Invoke-WsdApply -Check (Get-WsdCheck 'sparse-disk') -Facts $f -Selected @($r.Items)
    Assert-True (Get-WsdFakeDistro 'Ubuntu-22.04').Sparse
    Assert-True (Get-WsdFakeDistro 'Debian').Sparse
    Assert-Equal 1 @(Get-WsdOpenJournalEntries).Count
    $u = Invoke-WsdUndoCommand -All 6> $null
    Assert-Equal 1 $u
    Assert-True (-not (Get-WsdFakeDistro 'Ubuntu-22.04').Sparse) 'Ubuntu back to normal'
    Assert-True (-not (Get-WsdFakeDistro 'Debian').Sparse) 'Debian back to normal'
    Assert-Equal 'sparse Debian true | sparse Ubuntu-22.04 true | sparse Debian false | sparse Ubuntu-22.04 false' (Get-WsdCallList)
    Assert-Equal 'Ok' (Get-WsdTestResult (Use-WsdProfile 'tidy') 'sparse-disk').Status
}

It 'an old WSL is told to update instead of getting settings it cannot use' {
    $f = Use-WsdProfile 'old-wsl'
    Assert-True ($null -eq $f.WslVersion)
    Assert-Equal 'Advice' (Get-WsdTestResult $f 'sparse-disk').Status
    Assert-Equal 'Advice' (Get-WsdTestResult $f 'memory-reclaim').Status
    Assert-True (((Get-WsdTestResult $f 'memory-reclaim').Details -join ' ') -match 'wsl --update')
}

It 'memory-reclaim: a new .wslconfig is created, and undo deletes it again' {
    $f = Use-WsdProfile 'bloated'
    $e = Invoke-WsdApply -Check (Get-WsdCheck 'memory-reclaim') -Facts $f
    Assert-Equal "[experimental]`r`nautoMemoryReclaim=gradual`r`n" ([Text.Encoding]::ASCII.GetString($script:Fake.Config))
    Assert-Equal 'Ok' (Get-WsdTestResult (Get-WsdFacts) 'memory-reclaim').Status
    Invoke-WsdUndoEntry -Entry @(Get-WsdOpenJournalEntries)[0]
    Assert-True ($null -eq $script:Fake.Config) 'the file did not exist before, so it is removed'
}

It 'memory-reclaim: an edited .wslconfig changes one line, and undo restores it byte for byte' {
    $f = Use-WsdProfile 'reclaim-off'
    $r = Get-WsdTestResult $f 'memory-reclaim'
    Assert-Equal 'Recommended' $r.Status
    Assert-True (($r.Details -join ' ') -match 'half of the PC') 'no memory cap: explain the default'
    $before = Get-WsdB64 $script:Fake.Config
    $plan = @(Get-WsdAutoSelection -Results @(Invoke-WsdChecks -Facts $f))
    Assert-Equal 'memory-reclaim' (($plan | ForEach-Object { $_.Entry.Check.Id }) -join ',')
    [void](Invoke-WsdApplyPlan -Facts $f -Plan $plan 6> $null)
    $bytes = [byte[]]$script:Fake.Config
    Assert-Equal 239 $bytes[0] 'the byte order mark is kept'
    $text = ConvertFrom-WsdConfigBytes $bytes
    Assert-Equal "# my settings`r`n[wsl2]`r`nprocessors=4`r`n`r`n[experimental]`r`n  autoMemoryReclaim=gradual`r`nsparseVhd=true`r`n" $text
    [void](Invoke-WsdUndoCommand -All 6> $null)
    Assert-Equal $before (Get-WsdB64 $script:Fake.Config)
}

It 'memory-reclaim: undo leaves .wslconfig alone if it was edited after the fix' {
    $f = Use-WsdProfile 'reclaim-off'
    [void](Invoke-WsdApply -Check (Get-WsdCheck 'memory-reclaim') -Facts $f)
    $edited = New-WsdConfigBytes "[wsl2]`r`nmemory=4GB`r`n"
    $script:Fake.Config = $edited
    $threw = $false
    try { Invoke-WsdUndoEntry -Entry @(Get-WsdOpenJournalEntries)[0] } catch { $threw = $_.Exception.Message -match 'was changed after' }
    Assert-True $threw 'undo must refuse'
    Assert-Equal (Get-WsdB64 $edited) (Get-WsdB64 $script:Fake.Config)
    Assert-Equal 1 @(Get-WsdOpenJournalEntries).Count 'the entry stays open'
}

It 'memory-reclaim: a tidy setup is left alone and its memory cap is shown' {
    $f = Use-WsdProfile 'tidy'
    $r = Get-WsdTestResult $f 'memory-reclaim'
    Assert-Equal 'Ok' $r.Status
    Assert-True (($r.Details -join ' ') -match 'memory=8GB')
    Assert-True ($null -eq (Invoke-WsdApply -Check (Get-WsdCheck 'memory-reclaim') -Facts $f)) 'nothing to change'
    Assert-Equal 'NotApplicable' (Get-WsdTestResult $f 'reclaim-now').Status
    Assert-Equal 'Ok' (Get-WsdTestResult $f 'zone-identifier').Status
    Assert-Equal 'NotApplicable' (Get-WsdTestResult $f 'docker-disk').Status
}

It 'reclaim-now drops the cache once, as root, in a running distro' {
    $f = Use-WsdProfile 'bloated'
    $script:Fake.Calls.Clear()
    $e = Invoke-WsdApply -Check (Get-WsdCheck 'reclaim-now') -Facts $f
    Assert-Equal 'dropcache Ubuntu-22.04' (Get-WsdCallList)
    Assert-Equal 'VmmemWSL: 6.0 GB -> 2.0 GB.' (@($e.Result) -join '')
}

It 'zone-identifier deletes exactly the listed files and nothing with another name' {
    $f = Use-WsdProfile 'bloated'
    (Get-WsdFakeDistro 'Ubuntu-22.04').ExtraFindLines = "40`tDownloads/keep.pdf:zone.identifier`n41`t../outside:Zone.Identifier`n"
    $f = Get-WsdFacts
    $r = Get-WsdTestResult $f 'zone-identifier'
    Assert-Equal 1 @($r.Items).Count
    $script:Fake.Calls.Clear()
    $e = Invoke-WsdApply -Check (Get-WsdCheck 'zone-identifier') -Facts $f -Selected @($r.Items)
    Assert-Equal 'rm Ubuntu-22.04: Downloads/report.pdf:Zone.Identifier|notes.txt:Zone.Identifier|projects/site/logo final.png:Zone.Identifier | find Ubuntu-22.04' (Get-WsdCallList)
    Assert-Equal 'Ubuntu-22.04: deleted 3 file(s).' (@($e.Result) -join '')
    Assert-Equal 0 @((Get-WsdFakeDistro 'Ubuntu-22.04').Zone).Count
    Assert-Equal 'Ok' (Get-WsdTestResult (Get-WsdFacts) 'zone-identifier').Status
}

It 'the scan output renders for every profile without errors' {
    foreach ($p in 'no-wsl', 'bloated', 'tidy', 'sparse-bloated', 'old-wsl', 'reclaim-off') {
        $f = Use-WsdProfile $p
        Show-WsdFacts $f 6> $null
        [void](Show-WsdScan -Results @(Invoke-WsdChecks -Facts $f) 6> $null)
        Assert-Equal 0 @(Invoke-WsdChecks -Facts $f | Where-Object { $_.Result.Status -eq 'Error' }).Count $p
    }
    Show-WsdHistory 6> $null
}

It 'fix -Yes alone does nothing when only ask-first fixes are recommended' {
    $f = Use-WsdProfile 'bloated'
    $script:Fake.Calls.Clear()
    $n = Invoke-WsdFixCommand -Facts $f -Yes 6> $null
    Assert-Equal 0 $n
    Assert-Equal '' (Get-WsdCallList)
    Assert-True ($null -eq $script:Fake.Config) '.wslconfig untouched'
}
