# Analysis.ps1
# Pure functions: parsing what wsl.exe and Linux print, editing .wslconfig,
# and the size math. Nothing here touches the machine, so all of it is tested.

$script:WsdGB = [int64]1073741824
$script:WsdInv = [Globalization.CultureInfo]::InvariantCulture

function Format-WsdSize {
    param($Bytes)
    if ($null -eq $Bytes) { return 'unknown' }
    $b = [double]$Bytes
    if ($b -ge $script:WsdGB) { return [string]::Format($script:WsdInv, '{0:0.0} GB', $b / $script:WsdGB) }
    if ($b -ge 1048576) { return [string]::Format($script:WsdInv, '{0:0.0} MB', $b / 1048576) }
    if ($b -ge 1024) { return [string]::Format($script:WsdInv, '{0:0} KB', $b / 1024) }
    return [string]::Format($script:WsdInv, '{0:0} bytes', $b)
}

# ---------- wsl.exe output ----------

function ConvertFrom-WsdWslOutput {
    # wsl.exe prints its own messages as UTF-16 (little endian) and passes Linux
    # output through as UTF-8. UTF-16 text of Latin letters has a 0 byte in
    # every second place, which UTF-8 text never has.
    param([byte[]]$Bytes)
    if (-not $Bytes -or $Bytes.Length -eq 0) { return '' }
    $start = 0
    if ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE) { return [Text.Encoding]::Unicode.GetString($Bytes, 2, $Bytes.Length - 2) }
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { $start = 3 }
    $odd = 0; $pairs = 0
    for ($i = 1; $i -lt $Bytes.Length; $i += 2) { $pairs++; if ($Bytes[$i] -eq 0) { $odd++ } }
    if ($start -eq 0 -and $pairs -gt 0 -and $odd -ge ($pairs * 0.4)) {
        $len = $Bytes.Length - ($Bytes.Length % 2)
        return [Text.Encoding]::Unicode.GetString($Bytes, 0, $len).Replace([string][char]0, '')
    }
    return (New-Object Text.UTF8Encoding $false).GetString($Bytes, $start, $Bytes.Length - $start)
}

function Get-WsdVersionFromText {
    # "wsl --version" prints the WSL version on its first line in every
    # language ("WSL version: 2.0.9.0", "WSL-Version: 2.0.9.0"...), so the first
    # number with at least three parts is it. The words are never read.
    param([string]$Text)
    if (-not $Text) { return $null }
    $m = [regex]::Match($Text, '(?<![\d.])(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?(?![\d.])')
    if (-not $m.Success) { return $null }
    $rev = 0
    if ($m.Groups[4].Success) { $rev = [int]$m.Groups[4].Value }
    return (New-Object Version ([int]$m.Groups[1].Value), ([int]$m.Groups[2].Value), ([int]$m.Groups[3].Value), $rev)
}

function Test-WsdAtLeast {
    param($Version, [Parameter(Mandatory)][string]$Minimum)
    if ($null -eq $Version) { return $false }
    return ([version]$Version -ge [version]$Minimum)
}

function ConvertFrom-WsdRunningList {
    # Only names that are registered count, so a message in any language
    # ("There are no running distributions.") is never taken for a name.
    param([string]$Text, [string[]]$Known)
    $out = @()
    foreach ($line in ($Text -split "`r?`n")) {
        $n = $line.Trim()
        foreach ($k in $Known) { if ($k -eq $n -and $out -notcontains $k) { $out += $k } }
    }
    return $out
}

function ConvertFrom-WsdDf {
    # Reads "df -kP /": the line for / has the used 1 KB blocks in column 3.
    param([string]$Text)
    foreach ($line in ($Text -split "`r?`n")) {
        $parts = @($line.Trim() -split '\s+')
        if ($parts.Count -ge 6 -and $parts[$parts.Count - 1] -eq '/' -and $parts[2] -match '^\d+$') { return ([int64]$parts[2] * 1024) }
    }
    return $null
}

function ConvertTo-WsdArgString {
    # Builds a Windows command line that splits back into exactly these
    # arguments (the rules of CommandLineToArgvW, which wsl.exe follows).
    param([string[]]$Arguments)
    $parts = @()
    foreach ($a in $Arguments) {
        if ($null -eq $a) { $a = '' }
        if ($a -ne '' -and $a -notmatch '[\s"]') { $parts += $a; continue }
        $sb = New-Object Text.StringBuilder
        [void]$sb.Append('"')
        $slashes = 0
        foreach ($ch in $a.ToCharArray()) {
            if ($ch -eq '\') { $slashes++; continue }
            if ($ch -eq '"') { [void]$sb.Append([char]'\', 2 * $slashes + 1); [void]$sb.Append('"'); $slashes = 0; continue }
            if ($slashes) { [void]$sb.Append([char]'\', $slashes); $slashes = 0 }
            [void]$sb.Append($ch)
        }
        if ($slashes) { [void]$sb.Append([char]'\', 2 * $slashes) }
        [void]$sb.Append('"')
        $parts += $sb.ToString()
    }
    return ($parts -join ' ')
}

# ---------- Disk space ----------

function Get-WsdGap {
    # How much the disk file is bigger than the files inside it.
    param([int64]$OnDisk, [int64]$Used)
    $gap = $OnDisk - $Used
    if ($gap -lt 0) { $gap = [int64]0 }
    $pct = 0
    if ($OnDisk -gt 0) { $pct = [math]::Round(100.0 * $gap / $OnDisk) }
    return [pscustomobject]@{ Bytes = [int64]$gap; Percent = [int]$pct }
}

function Test-WsdGapWorthIt {
    # Worth a shutdown and a compact when at least 5 GB and at least 30% would come back.
    param([int64]$OnDisk, [int64]$Used)
    $g = Get-WsdGap -OnDisk $OnDisk -Used $Used
    return ($g.Bytes -ge 5 * $script:WsdGB -and $g.Bytes -ge 0.3 * $OnDisk)
}

function Get-WsdDiskpartScript {
    param([Parameter(Mandatory)][string]$Path)
    return @(('select vdisk file="{0}"' -f $Path), 'attach vdisk readonly', 'compact vdisk', 'detach vdisk', 'exit')
}

# ---------- Zone.Identifier files ----------

function Test-WsdZoneName {
    # Only names that end in exactly ":Zone.Identifier" (same case).
    param([string]$Path)
    if (-not $Path) { return $false }
    $name = ($Path -split '/')[-1]
    return ($name.EndsWith(':Zone.Identifier', [StringComparison]::Ordinal) -and $name.Length -gt ':Zone.Identifier'.Length)
}

function ConvertFrom-WsdFindOutput {
    # Reads "<size><TAB><path>" lines. Paths must be relative, without "..",
    # and end in ":Zone.Identifier"; anything else is dropped.
    param([string]$Text)
    $out = @()
    foreach ($line in ($Text -split "`n")) {
        $l = $line.TrimEnd("`r")
        $tab = $l.IndexOf("`t")
        if ($tab -lt 1) { continue }
        $size = $l.Substring(0, $tab)
        $path = $l.Substring($tab + 1)
        if ($size -notmatch '^\d+$') { continue }
        if ($path.StartsWith('/') -or ($path -split '/') -contains '..' -or $path.Contains([string][char]0)) { continue }
        if (-not (Test-WsdZoneName $path)) { continue }
        $out += [pscustomobject]@{ Path = $path; Size = [int64]$size }
    }
    return @($out | Sort-Object Path)
}

# ---------- .wslconfig ----------

function Get-WsdTextEncoding {
    # Keeps the file's own encoding and byte order mark when it is written back.
    param([byte[]]$Bytes)
    if ($Bytes -and $Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE) { return [pscustomobject]@{ Encoding = (New-Object Text.UnicodeEncoding $false, $false); Preamble = [byte[]](0xFF, 0xFE) } }
    if ($Bytes -and $Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { return [pscustomobject]@{ Encoding = (New-Object Text.UTF8Encoding $false); Preamble = [byte[]](0xEF, 0xBB, 0xBF) } }
    return [pscustomobject]@{ Encoding = (New-Object Text.UTF8Encoding $false); Preamble = [byte[]]@() }
}

function ConvertFrom-WsdConfigBytes {
    param([byte[]]$Bytes)
    if (-not $Bytes) { return '' }
    $e = Get-WsdTextEncoding -Bytes $Bytes
    $n = $e.Preamble.Length
    return $e.Encoding.GetString($Bytes, $n, $Bytes.Length - $n)
}

function ConvertTo-WsdConfigBytes {
    param([string]$Text, [byte[]]$Original)
    $e = Get-WsdTextEncoding -Bytes $Original
    return [byte[]](@($e.Preamble) + @($e.Encoding.GetBytes($Text)))
}

function Split-WsdLines {
    # Each line with its own line ending, so the file can be put back exactly.
    param([string]$Text)
    $out = New-Object System.Collections.ArrayList
    if (-not $Text) { return , $out }
    foreach ($m in [regex]::Matches($Text, '([^\r\n]*)(\r\n|\n|\r)|([^\r\n]+)$')) {
        if ($m.Groups[3].Success) { [void]$out.Add([pscustomobject]@{ Line = $m.Groups[3].Value; End = '' }) }
        else { [void]$out.Add([pscustomobject]@{ Line = $m.Groups[1].Value; End = $m.Groups[2].Value }) }
    }
    return , $out
}

function Get-WsdIniEntries {
    # Every "key = value" line with its section. Lines starting with # or ; are comments.
    param([string]$Text)
    $section = ''
    $i = 0
    $out = @()
    foreach ($l in (Split-WsdLines $Text)) {
        $t = $l.Line.Trim()
        if ($t -match '^\[\s*([^\]]+?)\s*\]') { $section = $Matches[1].ToLowerInvariant() }
        elseif ($t -and -not $t.StartsWith('#') -and -not $t.StartsWith(';') -and $t -match '^([^=]+?)\s*=\s*(.*)$') {
            $v = $Matches[2]
            $v = ($v -replace '\s+[#;].*$', '').Trim()
            if ($v.Length -ge 2 -and $v.StartsWith('"') -and $v.EndsWith('"')) { $v = $v.Substring(1, $v.Length - 2) }
            $out += [pscustomobject]@{ Index = $i; Section = $section; Key = $Matches[1].Trim().ToLowerInvariant(); Value = $v }
        }
        $i++
    }
    return $out
}

function Get-WsdIniValue {
    # The last value wins, as when a setting is written twice.
    param([string]$Text, [Parameter(Mandatory)][string]$Section, [Parameter(Mandatory)][string]$Key)
    $hit = @(Get-WsdIniEntries $Text | Where-Object { $_.Section -eq $Section.ToLowerInvariant() -and $_.Key -eq $Key.ToLowerInvariant() })
    if ($hit.Count -eq 0) { return $null }
    return $hit[-1].Value
}

function Set-WsdIniValue {
    # Sets one key and changes nothing else: other lines, comments, spacing and
    # line endings stay byte for byte. Adds the section at the end if missing.
    param([string]$Text, [Parameter(Mandatory)][string]$Section, [Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][string]$Value)
    if ($null -eq $Text) { $Text = '' }
    $lines = Split-WsdLines $Text
    $nl = "`r`n"
    if ($Text.Contains("`n") -and -not $Text.Contains("`r`n")) { $nl = "`n" }
    $sec = $Section.ToLowerInvariant()
    $hits = @(Get-WsdIniEntries $Text | Where-Object { $_.Section -eq $sec -and $_.Key -eq $Key.ToLowerInvariant() })
    if ($hits.Count) {
        foreach ($h in $hits) {
            $old = $lines[$h.Index]
            $indent = ([regex]::Match($old.Line, '^\s*')).Value
            $lines[$h.Index] = [pscustomobject]@{ Line = ('{0}{1}={2}' -f $indent, $Key, $Value); End = $old.End }
        }
    } else {
        # Find the last line of the last [section] with this name.
        $current = ''; $insertAfter = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $t = $lines[$i].Line.Trim()
            if ($t -match '^\[\s*([^\]]+?)\s*\]') { $current = $Matches[1].ToLowerInvariant(); if ($current -eq $sec) { $insertAfter = $i } }
            elseif ($current -eq $sec -and $t -and -not $t.StartsWith('#') -and -not $t.StartsWith(';')) { $insertAfter = $i }
        }
        $new = [pscustomobject]@{ Line = ('{0}={1}' -f $Key, $Value); End = $nl }
        if ($insertAfter -ge 0) {
            if (-not $lines[$insertAfter].End) { $lines[$insertAfter].End = $nl }
            $lines.Insert($insertAfter + 1, $new)
            if ($insertAfter + 2 -eq $lines.Count -and -not $Text.EndsWith("`n") -and -not $Text.EndsWith("`r")) { $new.End = '' }
        } else {
            if ($lines.Count -gt 0) {
                $last = $lines[$lines.Count - 1]
                if (-not $last.End) { $last.End = $nl }
                if ($last.Line.Trim()) { [void]$lines.Add([pscustomobject]@{ Line = ''; End = $nl }) }
            }
            [void]$lines.Add([pscustomobject]@{ Line = ('[{0}]' -f $Section); End = $nl })
            [void]$lines.Add($new)
        }
    }
    return (($lines | ForEach-Object { $_.Line + $_.End }) -join '')
}

# ---------- -Only ----------

function Split-WsdOnly {
    # -Only takes check ids and distro names, mixed, with commas or as a list.
    param([string[]]$Only, [string[]]$CheckIds)
    $checks = @(); $distros = @()
    foreach ($o in $Only) {
        foreach ($p in ([string]$o -split ',')) {
            $n = $p.Trim()
            if (-not $n) { continue }
            if ($CheckIds -contains $n) { if ($checks -notcontains $n) { $checks += $n } }
            elseif ($distros -notcontains $n) { $distros += $n }
        }
    }
    return [pscustomobject]@{ Checks = $checks; Distros = $distros }
}
