# microsoft/WSL#7456: "<name>:Zone.Identifier" files appear next to files copied from Windows.
Register-WsdCheck @{
    Id       = 'zone-identifier'
    Name     = 'Delete ":Zone.Identifier" junk files in Linux home folders'
    Impact   = 'Small'
    Kind     = 'OneWay'
    AskFirst = $true
    Why      = 'Windows marks downloaded files with a hidden "Zone.Identifier" note (the Mark of the Web). When such a file is copied into Linux through \\wsl.localhost or \\wsl$, Linux has nowhere to keep that note, so it becomes a separate file named "<name>:Zone.Identifier". They are only clutter.'
    Tradeoff = 'Only files whose names end in exactly ":Zone.Identifier" are deleted, and only the ones listed. They cannot be brought back, but they hold nothing but the download source.'
    Test     = {
        param($Facts)
        $scanned = @($Facts.Distros | Where-Object { $null -ne $_.ZoneFiles } | Sort-Object Name)
        $failed = @($Facts.Distros | Where-Object { $_.ZoneError } | ForEach-Object { '{0}: could not search ({1})' -f $_.Name, $_.ZoneError })
        if ($scanned.Count -eq 0) {
            if ($failed.Count) { return New-WsdResult -Status Advice -Summary 'No distro could be searched.' -Details $failed }
            return New-WsdResult -Status NotApplicable -Summary 'No distro to search.'
        }
        $items = @(); $count = 0; $size = [int64]0; $examples = @()
        foreach ($d in $scanned) {
            $files = @($d.ZoneFiles)
            if ($files.Count -eq 0) { continue }
            $s = [int64]0
            foreach ($z in $files) { $s += $z.Size }
            $count += $files.Count; $size += $s
            $items += New-WsdItem -Key $d.Name -Label ('{0}: {1} file(s), {2}' -f $d.Name, $files.Count, (Format-WsdSize $s)) -Data ([pscustomobject]@{ Distro = $d.Name; Paths = @($files | ForEach-Object { $_.Path }) })
            foreach ($z in ($files | Select-Object -First 3)) { $examples += ('{0}: ~/{1}' -f $d.Name, $z.Path) }
        }
        if ($count -eq 0) { return New-WsdResult -Status Ok -Summary 'No ":Zone.Identifier" files in the Linux home folders.' -Details $failed }
        $details = @($examples) + $failed
        $details += 'To stop new ones: copy files inside Linux from /mnt/c (cp /mnt/c/Users/...), or run Unblock-File on the Windows file before copying it in.'
        return New-WsdResult -Status Optional -Summary ('{0} ":Zone.Identifier" file(s) ({1}) in the Linux home folders.' -f $count, (Format-WsdSize $size)) -Details $details -Items $items
    }
    Apply    = {
        param($Facts, $Selected)
        $out = @()
        foreach ($s in $Selected) {
            # Checked again here, so nothing but a listed Zone.Identifier name is ever passed on.
            $paths = @($s.Data.Paths | Where-Object { (Test-WsdZoneName $_) -and -not $_.StartsWith('/') -and (($_ -split '/') -notcontains '..') })
            if ($paths.Count -eq 0) { continue }
            Remove-WsdZoneFiles -Distro $s.Data.Distro -Paths $paths
            $left = @(ConvertFrom-WsdFindOutput -Text (Get-WsdZoneText -Distro $s.Data.Distro) | Where-Object { $paths -contains $_.Path }).Count
            $out += ('{0}: deleted {1} file(s){2}.' -f $s.Data.Distro, ($paths.Count - $left), $(if ($left) { ", $left could not be deleted" } else { '' }))
        }
        if ($out.Count -eq 0) { return @('Nothing was chosen.') }
        return $out
    }
}
