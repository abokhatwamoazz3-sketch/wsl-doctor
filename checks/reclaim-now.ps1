# The one-off version of memory-reclaim: give the cached memory back right now.
Register-WsdCheck @{
    Id       = 'reclaim-now'
    Name     = 'Give WSL''s cached memory back now'
    Impact   = 'Small'
    Kind     = 'OneWay'
    Why      = 'Runs "sync; echo 1 > /proc/sys/vm/drop_caches" as root inside WSL. Linux drops its file cache, and the freed memory can go back to Windows. Every WSL 2 distro shares one Linux kernel, so this is done once.'
    Tradeoff = 'Nothing is lost. Linux reads those files from disk again the next time, so the first run of a big build may be slower.'
    Test     = {
        param($Facts)
        $running = @(Get-WsdWsl2Distros $Facts | Where-Object { $_.Running })
        if ($running.Count -eq 0) { return New-WsdResult -Status NotApplicable -Summary 'No WSL 2 distro was running, so there is no memory to give back now.' }
        $s = 'WSL is running'
        if ($Facts.VmmemBytes) { $s = 'VmmemWSL uses {0}' -f (Format-WsdSize $Facts.VmmemBytes) }
        return New-WsdResult -Status Optional -Summary ('{0}. Part of that is likely Linux''s file cache, which can be given back now.' -f $s)
    }
    Apply    = {
        param($Facts, $Selected)
        $d = @(Get-WsdWsl2Distros $Facts | Where-Object { $_.Running })[0]
        if (-not $d) { return @('No WSL 2 distro is running.') }
        $before = Get-WsdVmmemBytes
        Clear-WsdPageCache -Distro $d.Name
        Start-WsdSleep -Seconds 5
        $after = Get-WsdVmmemBytes
        if ($null -ne $before -and $null -ne $after) { return @(('VmmemWSL: {0} -> {1}.' -f (Format-WsdSize $before), (Format-WsdSize $after))) }
        return @(('Dropped the file cache in {0}.' -f $d.Name))
    }
}
