# microsoft/WSL#4699: the ext4.vhdx disk file grows but never gives space back to Windows.
Register-WsdCheck @{
    Id       = 'disk-space'
    Name     = 'Give unused space in WSL disk files back to Windows'
    Impact   = 'Big'
    Kind     = 'OneWay'
    AskFirst = $true
    Why      = 'Each WSL 2 distro keeps its files in one virtual disk file (ext4.vhdx) on C:. It grows when files are added inside Linux, but does not shrink when they are deleted. Trimming the free blocks and compacting the file gives that space back.'
    Tradeoff = 'It runs "wsl --shutdown" first, which stops every running distro and Docker Desktop, so save your work in Linux. Compacting asks for administrator rights. Compacting has been reported to damage a disk in rare cases; if a distro holds work you cannot lose, back it up first with "wsl --export".'
    Test     = {
        param($Facts)
        $disks = @(Get-WsdWsl2Distros $Facts)
        if ($disks.Count -eq 0) { return New-WsdResult -Status NotApplicable -Summary 'No WSL 2 distro with a disk file.' }
        $items = @(); $details = @(); $back = [int64]0; $compactable = 0; $sparseWorth = 0
        foreach ($d in $disks) {
            if ($null -eq $d.Used) {
                if ($d.OnDisk -lt 5 * $script:WsdGB) { $details += ('{0}: disk file {1}, too small to be worth compacting.' -f $d.Name, (Format-WsdSize $d.OnDisk)) }
                else { $details += ('{0}: could not measure the files inside ({1}).' -f $d.Name, $d.UsedError) }
                continue
            }
            $g = Get-WsdGap -OnDisk $d.OnDisk -Used $d.Used
            $worth = Test-WsdGapWorthIt -OnDisk $d.OnDisk -Used $d.Used
            if ($worth -and -not $d.Sparse) { $back += $g.Bytes; $compactable++ }
            if ($worth -and $d.Sparse) { $sparseWorth++ }
            $how = 'trim and compact'
            if ($d.Sparse) { $how = 'sparse disk: trim only, Windows does not compact sparse disks' }
            $label = '{0}: disk file {1}, files inside {2}, about {3} ({4}%) could come back' -f $d.Name, (Format-WsdSize $d.OnDisk), (Format-WsdSize $d.Used), (Format-WsdSize $g.Bytes), $g.Percent
            $items += New-WsdItem -Key $d.Name -Label $label -Detail $how -Suggested $worth -Data $d.Name
        }
        if ($items.Count -eq 0) { return New-WsdResult -Status Ok -Summary 'Nothing to compact.' -Details $details }
        if ($compactable + $sparseWorth -gt 0) {
            $details += 'The estimate is the disk file minus the files inside; the file keeps some space for itself, so the real gain is a little smaller.'
            $parts = @()
            if ($compactable) { $parts += ('About {0} could come back to Windows by compacting {1} disk file(s).' -f (Format-WsdSize $back), $compactable) }
            if ($sparseWorth) { $parts += ('{0} sparse disk file(s) hold unused space too; they can only be trimmed, which may or may not make them smaller.' -f $sparseWorth) }
            return New-WsdResult -Status Recommended -Summary ($parts -join ' ') -Details $details -Items $items
        }
        return New-WsdResult -Status Ok -Summary 'The disk files are close to the size of the files inside (less than 5 GB or 30% to gain).' -Details $details
    }
    Apply    = {
        param($Facts, $Selected)
        $names = @($Selected | ForEach-Object { $_.Data })
        $targets = @(Get-WsdWsl2Distros $Facts | Where-Object { $names -contains $_.Name })
        if ($targets.Count -eq 0) { return @('No distro was chosen.') }
        $out = @()
        foreach ($d in $targets) {
            try { [void](Invoke-WsdTrim -Distro $d.Name) }
            catch { $out += ('{0}: fstrim did not run ({1}); compacting still helps with blocks Linux already freed.' -f $d.Name, $_.Exception.Message) }
        }
        Stop-WsdWsl
        $total = [int64]0
        foreach ($d in $targets) {
            if (-not (Wait-WsdFileUnlocked -Path $d.VhdPath -Seconds 60)) { $out += ('{0}: the disk file was still in use after a minute, so it was not compacted.' -f $d.Name); continue }
            $before = (Get-WsdFileInfo -Path $d.VhdPath).OnDisk
            $note = ''
            if ($d.Sparse) { $note = ' (sparse disk, trimmed only)' }
            else {
                try { $how = Invoke-WsdCompactVhd -Path $d.VhdPath; $note = " (compacted with $how)" }
                catch { $out += ('{0}: compacting failed: {1}' -f $d.Name, $_.Exception.Message); continue }
            }
            $after = (Get-WsdFileInfo -Path $d.VhdPath).OnDisk
            $gain = [int64]($before - $after)
            if ($gain -lt 0) { $gain = [int64]0 }
            $total += $gain
            $out += ('{0}: {1} -> {2}, {3} given back{4}.' -f $d.Name, (Format-WsdSize $before), (Format-WsdSize $after), (Format-WsdSize $gain), $note)
        }
        $out += ('In total {0} given back to Windows.' -f (Format-WsdSize $total))
        return $out
    }
}
