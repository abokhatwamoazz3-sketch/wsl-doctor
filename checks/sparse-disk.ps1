# A sparse disk file gives space back to Windows by itself (WSL 2.0.0 and newer).
Register-WsdCheck @{
    Id       = 'sparse-disk'
    Name     = 'Let WSL disk files shrink by themselves (sparse)'
    Impact   = 'Medium'
    Why      = 'Since WSL 2.0.0, "wsl --manage <distro> --set-sparse true" makes a distro''s disk file sparse, so space freed inside Linux can be given back to Windows without compacting by hand.'
    Tradeoff = 'Microsoft still lists sparse disks under experimental settings, and some people report the file does not always shrink. Each distro is stopped for a moment while it changes. Windows cannot compact a sparse disk. Undo makes the file normal again, which can need as much free space on C: as the file''s full size.'
    Test     = {
        param($Facts)
        $disks = @(Get-WsdWsl2Distros $Facts)
        if ($disks.Count -eq 0) { return New-WsdResult -Status NotApplicable -Summary 'No WSL 2 distro with a disk file.' }
        if (-not (Test-WsdAtLeast $Facts.WslVersion '2.0.0')) {
            $v = 'This WSL is too old to tell its version'
            if ($Facts.WslVersion) { $v = 'This is WSL ' + $Facts.WslVersion.ToString() }
            return New-WsdResult -Status Advice -Summary ('{0}; sparse disks need WSL 2.0.0 or newer.' -f $v) -Details @('To do: update WSL with "wsl --update", then run the scan again.')
        }
        $plain = @($disks | Where-Object { -not $_.Sparse })
        if ($plain.Count -eq 0) { return New-WsdResult -Status Ok -Summary 'Every WSL 2 disk file is already sparse.' }
        $items = @($plain | ForEach-Object { New-WsdItem -Key $_.Name -Label $_.Name -Detail ('disk file ' + (Format-WsdSize $_.OnDisk)) -Data $_.Name })
        $details = @()
        if ((Get-WsdIniValue $Facts.WslConfigText 'experimental' 'sparseVhd') -ne 'true') { $details += 'For distros installed later, "sparseVhd=true" under [experimental] in .wslconfig makes new disks sparse.' }
        return New-WsdResult -Status Optional -Summary ('{0} disk file(s) are not sparse, so they keep space that Linux no longer uses.' -f $plain.Count) -Details $details -Items $items
    }
    Apply    = {
        param($Facts, $Selected)
        $names = @($Selected | ForEach-Object { $_.Data } | Sort-Object)
        if ($names.Count -eq 0) { return $null }
        $done = @()
        foreach ($n in $names) {
            try { Set-WsdSparse -Distro $n -Value $true; $done += $n }
            catch {
                # Keep the ones that worked in the undo journal.
                if ($done.Count -eq 0) { throw }
                Write-WsdLine ('  failed {0}: {1}' -f $n, $_.Exception.Message) Red
            }
        }
        return [pscustomobject]@{ Distros = $done }
    }
    Undo     = {
        param($U)
        foreach ($n in @($U.Distros)) { Set-WsdSparse -Distro $n -Value $false }
    }
}
