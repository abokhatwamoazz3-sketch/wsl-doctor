# microsoft/WSL#4166: VmmemWSL keeps memory that Linux no longer uses.
Register-WsdCheck @{
    Id            = 'memory-reclaim'
    Name          = 'Let WSL give unused memory back to Windows'
    Impact        = 'Medium'
    ChangesConfig = $true
    Why           = 'Linux keeps files it has read in memory (the page cache), and VmmemWSL holds that memory even when Windows needs it. With "autoMemoryReclaim=gradual" under [experimental] in .wslconfig, WSL gives cached memory back slowly once the CPU is idle (WSL 2.0.0 and newer).'
    Tradeoff      = 'Files Linux read a while ago are read from disk again the next time. The change takes effect after "wsl --shutdown" or a restart.'
    Test          = {
        param($Facts)
        if (@(Get-WsdWsl2Distros $Facts).Count -eq 0) { return New-WsdResult -Status NotApplicable -Summary 'No WSL 2 distro.' }
        $details = @()
        $limit = Get-WsdIniValue $Facts.WslConfigText 'wsl2' 'memory'
        if ($limit) { $details += ('[wsl2] memory={0} caps how much memory WSL can take.' -f $limit) }
        else {
            $half = ''
            $example = 4
            if ($Facts.TotalMemory) {
                $half = ' (about {0} on this PC)' -f (Format-WsdSize ([int64]($Facts.TotalMemory / 2)))
                $example = [math]::Max(2, [math]::Floor($Facts.TotalMemory / 4 / $script:WsdGB))
            }
            $details += ('No memory cap is set, so WSL may take up to half of the PC''s memory{0}, Microsoft''s default. To cap it lower, put for example "memory={1}GB" under [wsl2] in .wslconfig; too low a cap makes big builds fail.' -f $half, $example)
        }
        if (-not (Test-WsdAtLeast $Facts.WslVersion '2.0.0')) {
            return New-WsdResult -Status Advice -Summary 'This WSL is older than 2.0.0, which cannot give memory back by itself.' -Details (@('To do: update WSL with "wsl --update", then run the scan again.') + $details)
        }
        $v = Get-WsdIniValue $Facts.WslConfigText 'experimental' 'autoMemoryReclaim'
        if ($null -eq $v) {
            return New-WsdResult -Status Optional -Summary 'autoMemoryReclaim is not set in .wslconfig, so WSL uses its default: dropCache in Microsoft''s current documentation, but it was an opt-in setting when it first shipped in WSL 2.0.0. Setting "gradual" makes sure memory is given back on every WSL 2 version.' -Details $details
        }
        if ($v -eq 'disabled') {
            return New-WsdResult -Status Recommended -Summary 'autoMemoryReclaim=disabled in .wslconfig, so VmmemWSL keeps the memory Linux used for its file cache.' -Details $details
        }
        return New-WsdResult -Status Ok -Summary ('autoMemoryReclaim={0}: WSL gives cached memory back when idle.' -f $v) -Details $details
    }
    Apply         = {
        param($Facts, $Selected)
        $path = Get-WsdWslConfigPath
        $old = Read-WsdFileBytes -Path $path
        $text = ConvertFrom-WsdConfigBytes -Bytes $old
        if ((Get-WsdIniValue $text 'experimental' 'autoMemoryReclaim') -eq 'gradual') { return $null }
        $new = ConvertTo-WsdConfigBytes -Text (Set-WsdIniValue -Text $text -Section 'experimental' -Key 'autoMemoryReclaim' -Value 'gradual') -Original $old
        Write-WsdFileBytes -Path $path -Bytes $new
        $orig = ''
        if ($null -ne $old) { $orig = [Convert]::ToBase64String($old) }
        return [pscustomobject]@{ Path = $path; Existed = ($null -ne $old); Original = $orig; Written = [Convert]::ToBase64String($new) }
    }
    Undo          = {
        param($U)
        # Puts the file back byte for byte, but only if nobody edited it since.
        $now = Read-WsdFileBytes -Path $U.Path
        $nowText = ''
        if ($null -ne $now) { $nowText = [Convert]::ToBase64String($now) }
        if ($nowText -ne $U.Written) { throw ('{0} was changed after wsl-doctor edited it, so it was left as it is. Remove the autoMemoryReclaim line under [experimental] by hand if you do not want it.' -f $U.Path) }
        if ($U.Existed) { Write-WsdFileBytes -Path $U.Path -Bytes ([Convert]::FromBase64String($U.Original)) }
        else { Remove-WsdFile -Path $U.Path }
    }
}
