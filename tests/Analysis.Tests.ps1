# Tests for the pure functions in src/Analysis.ps1. Non-ASCII text is built
# from character codes so this file stays ASCII.

$script:GB = [int64]1073741824
function ConvertTo-Utf16Bytes { param([string]$Text); return [Text.Encoding]::Unicode.GetBytes($Text) }

It 'reads the WSL version in any language, from UTF-16 bytes as wsl.exe prints them' {
    $zh = 'WSL ' + [char]0x7248 + [char]0x672C + ": 2.0.9.0`r`n" + [char]0x5185 + [char]0x6838 + ": 5.15.133.1-1`r`n"
    foreach ($t in "WSL version: 2.0.9.0`r`nKernel version: 5.15.133.1-1`r`n", "WSL-Version: 2.0.9.0`r`nKernelversion: 5.15.133.1-1`r`n", "Version de WSL : 2.0.9.0`r`n", $zh) {
        $text = ConvertFrom-WsdWslOutput -Bytes (ConvertTo-Utf16Bytes $t)
        Assert-Equal '2.0.9.0' (Get-WsdVersionFromText $text).ToString() $t
    }
    Assert-Equal '1.2.5.0' (Get-WsdVersionFromText 'WSL version: 1.2.5.0').ToString()
    Assert-Equal '2.4.13.0' (Get-WsdVersionFromText 'WSL version: 2.4.13').ToString()
}

It 'the help text of the old built-in WSL has no version' {
    Assert-True ($null -eq (Get-WsdVersionFromText "Usage: wsl.exe [Argument] [Options...] [CommandLine]`r`n  --exec, -e <CommandLine>`r`n")) 'no x.y.z in help text'
    Assert-True ($null -eq (Get-WsdVersionFromText ''))
}

It 'compares versions by numbers, not text (2.10 is newer than 2.9)' {
    Assert-True (Test-WsdAtLeast ([version]'2.10.0.0') '2.9.0')
    Assert-True (Test-WsdAtLeast ([version]'2.0.0.0') '2.0.0')
    Assert-True (-not (Test-WsdAtLeast ([version]'1.2.5.0') '2.0.0'))
    Assert-True (-not (Test-WsdAtLeast $null '2.0.0'))
}

It 'decodes UTF-16 and UTF-8 output' {
    $name = 'Debian-' + [char]0x00E9 + 'quipe'
    Assert-Equal $name (ConvertFrom-WsdWslOutput -Bytes (ConvertTo-Utf16Bytes $name))
    Assert-Equal $name (ConvertFrom-WsdWslOutput -Bytes ((New-Object Text.UTF8Encoding $false).GetBytes($name)))
    Assert-Equal 'abc' (ConvertFrom-WsdWslOutput -Bytes ([byte[]](0xFF, 0xFE, 0x61, 0, 0x62, 0, 0x63, 0)))
    Assert-Equal '' (ConvertFrom-WsdWslOutput -Bytes $null)
}

It 'only registered names count as running distros' {
    $t = ConvertFrom-WsdWslOutput -Bytes (ConvertTo-Utf16Bytes "Ubuntu-22.04`r`nDebian`r`n")
    Assert-Equal 'Debian,Ubuntu-22.04' ((ConvertFrom-WsdRunningList -Text $t -Known @('Debian', 'Ubuntu-22.04', 'Arch') | Sort-Object) -join ',')
    Assert-Equal 0 @(ConvertFrom-WsdRunningList -Text "There are no running distributions.`r`n" -Known @('Ubuntu')).Count
}

It 'reads df -kP output from GNU and BusyBox' {
    $gnu = "Filesystem     1024-blocks      Used Available Capacity Mounted on`n/dev/sdc        1055762868  18874368 983184076       2% /`n"
    Assert-Equal (18874368 * 1024) (ConvertFrom-WsdDf $gnu)
    $busybox = "Filesystem           1024-blocks    Used Available Capacity Mounted on`n/dev/sdd             263174212   2097152 247621108   1% /`n"
    Assert-Equal (2097152 * 1024) (ConvertFrom-WsdDf $busybox)
    Assert-True ($null -eq (ConvertFrom-WsdDf 'df: unrecognized option')) 'unreadable output is null'
}

It 'builds a command line that splits back into the same arguments' {
    Assert-Equal '--distribution Ubuntu --exec df -kP /' (ConvertTo-WsdArgString @('--distribution', 'Ubuntu', '--exec', 'df', '-kP', '/'))
    Assert-Equal '"My Distro" "" "a\"b" "x y\\" C:\a\b %s\t%P\n' (ConvertTo-WsdArgString @('My Distro', '', 'a"b', 'x y\', 'C:\a\b', '%s\t%P\n'))
    Assert-Equal 'sh -c "sync; echo 1 > /proc/sys/vm/drop_caches"' (ConvertTo-WsdArgString @('sh', '-c', 'sync; echo 1 > /proc/sys/vm/drop_caches'))
}

It 'size math: compact only for at least 5 GB and at least 30 percent' {
    Assert-True (Test-WsdGapWorthIt -OnDisk (60 * $script:GB) -Used (18 * $script:GB)) '42 GB, 70%'
    Assert-True (Test-WsdGapWorthIt -OnDisk (15 * $script:GB) -Used (10 * $script:GB)) 'exactly 5 GB, 33%'
    Assert-True (-not (Test-WsdGapWorthIt -OnDisk (15 * $script:GB) -Used (10 * $script:GB + 1))) 'just under 5 GB'
    Assert-True (-not (Test-WsdGapWorthIt -OnDisk (40 * $script:GB) -Used (30 * $script:GB))) '10 GB but only 25%'
    Assert-True (Test-WsdGapWorthIt -OnDisk (50 * $script:GB) -Used (35 * $script:GB)) '15 GB, exactly 30%'
    $g = Get-WsdGap -OnDisk (10 * $script:GB) -Used (12 * $script:GB)
    Assert-Equal 0 $g.Bytes 'more inside than the file (df rounding) is no gap'
    Assert-Equal '42.0 GB' (Format-WsdSize (42 * $script:GB))
    Assert-Equal '1.5 MB' (Format-WsdSize 1572864)
}

It 'only names ending in exactly :Zone.Identifier are taken' {
    Assert-True (Test-WsdZoneName 'a/report.pdf:Zone.Identifier')
    foreach ($bad in 'a/report.pdf:zone.identifier', 'a/report.pdf:Zone.Identifier.bak', 'a/:Zone.Identifier', 'a/Zone.Identifier', 'a/x:Zone.Identifier/b', '') {
        Assert-True (-not (Test-WsdZoneName $bad)) $bad
    }
    $text = "26`tDownloads/a b.pdf:Zone.Identifier`n120`t../etc/x:Zone.Identifier`n5`t/etc/y:Zone.Identifier`n7`tnotes.txt`nabc`tz:Zone.Identifier`n9`tDownloads/c.zip:Zone.Identifier`r`n"
    $r = @(ConvertFrom-WsdFindOutput $text)
    Assert-Equal 2 $r.Count
    Assert-Equal 'Downloads/a b.pdf:Zone.Identifier' $r[0].Path
    Assert-Equal 26 $r[0].Size
    Assert-Equal 'Downloads/c.zip:Zone.Identifier' $r[1].Path
}

It '.wslconfig: reads values with any case, spacing, quotes and comments' {
    $t = "# comment`r`n[WSL2]`r`nMemory = 8GB # half`r`n[experimental]`r`nautoMemoryReclaim=`"gradual`"`r`n;autoMemoryReclaim=disabled`r`n"
    Assert-Equal '8GB' (Get-WsdIniValue $t 'wsl2' 'memory')
    Assert-Equal 'gradual' (Get-WsdIniValue $t 'experimental' 'automemoryreclaim')
    Assert-True ($null -eq (Get-WsdIniValue $t 'experimental' 'sparseVhd'))
    Assert-True ($null -eq (Get-WsdIniValue '' 'wsl2' 'memory'))
}

It '.wslconfig: a new file gets just the one setting' {
    Assert-Equal "[experimental]`r`nautoMemoryReclaim=gradual`r`n" (Set-WsdIniValue -Text '' -Section 'experimental' -Key 'autoMemoryReclaim' -Value 'gradual')
}

It '.wslconfig: other sections, comments and LF line endings stay exactly as they were' {
    $t = "# made by hand`n[wsl2]`nmemory=8GB`nswap=0"
    $r = Set-WsdIniValue -Text $t -Section 'experimental' -Key 'autoMemoryReclaim' -Value 'gradual'
    Assert-Equal "# made by hand`n[wsl2]`nmemory=8GB`nswap=0`n`n[experimental]`nautoMemoryReclaim=gradual`n" $r
    Assert-True $r.StartsWith($t) 'everything before is unchanged'
}

It '.wslconfig: an existing [experimental] section gets the key after its last setting' {
    $t = "[experimental]`r`nsparseVhd=true`r`n`r`n[wsl2]`r`nmemory=4GB`r`n"
    Assert-Equal "[experimental]`r`nsparseVhd=true`r`nautoMemoryReclaim=gradual`r`n`r`n[wsl2]`r`nmemory=4GB`r`n" (Set-WsdIniValue -Text $t -Section 'experimental' -Key 'autoMemoryReclaim' -Value 'gradual')
    $noEnd = "[experimental]`r`nsparseVhd=true"
    Assert-Equal "[experimental]`r`nsparseVhd=true`r`nautoMemoryReclaim=gradual" (Set-WsdIniValue -Text $noEnd -Section 'experimental' -Key 'autoMemoryReclaim' -Value 'gradual')
}

It '.wslconfig: an existing value is replaced on its own line only' {
    $t = "[experimental]`r`n  autoMemoryReclaim = disabled  # slow`r`nsparseVhd=true`r`n"
    Assert-Equal "[experimental]`r`n  autoMemoryReclaim=gradual`r`nsparseVhd=true`r`n" (Set-WsdIniValue -Text $t -Section 'Experimental' -Key 'autoMemoryReclaim' -Value 'gradual')
    $other = "[wsl2]`r`nautoMemoryReclaim=disabled`r`n"
    $r = Set-WsdIniValue -Text $other -Section 'experimental' -Key 'autoMemoryReclaim' -Value 'gradual'
    Assert-True $r.StartsWith($other) 'the same key in another section is left alone'
}

It '.wslconfig: bytes round-trip with a byte order mark and with UTF-16' {
    $utf8 = [byte[]](@(0xEF, 0xBB, 0xBF) + @([Text.Encoding]::ASCII.GetBytes("[wsl2]`r`nmemory=8GB`r`n")))
    $text = ConvertFrom-WsdConfigBytes $utf8
    Assert-Equal "[wsl2]`r`nmemory=8GB`r`n" $text
    Assert-Equal ([Convert]::ToBase64String($utf8)) ([Convert]::ToBase64String((ConvertTo-WsdConfigBytes -Text $text -Original $utf8)))
    $utf16 = [byte[]](@(0xFF, 0xFE) + @([Text.Encoding]::Unicode.GetBytes("[wsl2]`r`n")))
    Assert-Equal ([Convert]::ToBase64String($utf16)) ([Convert]::ToBase64String((ConvertTo-WsdConfigBytes -Text (ConvertFrom-WsdConfigBytes $utf16) -Original $utf16)))
    $new = ConvertTo-WsdConfigBytes -Text 'x' -Original $null
    Assert-Equal 'eA==' ([Convert]::ToBase64String($new)) 'a new file is UTF-8 without a byte order mark'
}

It '-Only splits check ids from distro names' {
    $s = Split-WsdOnly -Only @('disk-space,Ubuntu-22.04', 'zone-identifier', ' Debian ') -CheckIds @('disk-space', 'zone-identifier', 'sparse-disk')
    Assert-Equal 'disk-space,zone-identifier' ($s.Checks -join ',')
    Assert-Equal 'Ubuntu-22.04,Debian' ($s.Distros -join ',')
    $none = Split-WsdOnly -Only @() -CheckIds @('disk-space')
    Assert-Equal 0 @($none.Checks).Count
    Assert-Equal 0 @($none.Distros).Count
}

It 'the diskpart script attaches read-only and detaches again' {
    $s = @(Get-WsdDiskpartScript -Path 'C:\Users\example\AppData\Local\wsl\{11111111-2222-3333-4444-555555555555}\ext4.vhdx')
    Assert-Equal 'select vdisk file="C:\Users\example\AppData\Local\wsl\{11111111-2222-3333-4444-555555555555}\ext4.vhdx"' $s[0]
    Assert-Equal 'attach vdisk readonly|compact vdisk|detach vdisk|exit' (($s | Select-Object -Skip 1) -join '|')
}
