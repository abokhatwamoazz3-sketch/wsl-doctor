# Platform.ps1
# Every call that touches Windows, WSL or a file goes through a function in
# this file. Tests replace these functions with fakes (tests/FakePlatform.ps1).
# Keep this file ASCII only: Windows PowerShell 5.1 reads scripts as ANSI.

function Test-WsdAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-WsdNow { return (Get-Date) }

function Get-WsdDataDir {
    if ($script:WsdDataDir) { return $script:WsdDataDir }
    $base = $env:LOCALAPPDATA
    if (-not $base) { $base = [IO.Path]::GetTempPath() }
    return (Join-Path $base 'WslDoctor')
}

function Start-WsdSleep { param([int]$Seconds); Start-Sleep -Seconds $Seconds }

# ---------- wsl.exe ----------

function Get-WsdWslExe {
    # A 32-bit PowerShell sees System32 redirected; Sysnative is the real one.
    $root = $env:SystemRoot
    if (-not $root) { return $null }
    foreach ($p in (Join-Path $root 'Sysnative\wsl.exe'), (Join-Path $root 'System32\wsl.exe')) {
        if ([IO.File]::Exists($p)) { return $p }
    }
    return $null
}

function Test-WsdWslPresent { return [bool](Get-WsdWslExe) }

function Invoke-WsdWsl {
    # Runs wsl.exe with a time limit and returns its exit code and output.
    # wsl.exe writes its own messages in UTF-16 and passes Linux output through
    # as UTF-8, so the bytes are decoded by ConvertFrom-WsdWslOutput.
    param([Parameter(Mandatory)][string[]]$Arguments, [int]$TimeoutSeconds = 60, [byte[]]$InputBytes = $null)
    $exe = Get-WsdWslExe
    if (-not $exe) { throw 'wsl.exe was not found.' }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = ConvertTo-WsdArgString -Arguments $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $p = [Diagnostics.Process]::Start($psi)
    $out = New-Object IO.MemoryStream
    $err = New-Object IO.MemoryStream
    $t1 = $p.StandardOutput.BaseStream.CopyToAsync($out)
    $t2 = $p.StandardError.BaseStream.CopyToAsync($err)
    if ($InputBytes) { $p.StandardInput.BaseStream.Write($InputBytes, 0, $InputBytes.Length) }
    $p.StandardInput.Close()
    $finished = $p.WaitForExit($TimeoutSeconds * 1000)
    if (-not $finished) { try { $p.Kill() } catch { } }
    [void]$t1.Wait(5000)
    [void]$t2.Wait(5000)
    $code = -1
    if ($finished) { $code = $p.ExitCode }
    return [pscustomobject]@{
        ExitCode = $code
        TimedOut = (-not $finished)
        Text     = (ConvertFrom-WsdWslOutput -Bytes $out.ToArray())
        Error    = (ConvertFrom-WsdWslOutput -Bytes $err.ToArray())
    }
}

function Assert-WsdWslOk {
    param([Parameter(Mandatory)]$Result, [Parameter(Mandatory)][string]$What)
    if ($Result.TimedOut) { throw "$What took too long and was stopped." }
    if ($Result.ExitCode -ne 0) {
        $msg = ($Result.Error + ' ' + $Result.Text).Trim()
        throw ("{0} failed (exit code {1}): {2}" -f $What, $Result.ExitCode, $msg)
    }
}

function Get-WsdWslVersionText {
    # "wsl --version" exists only in the Store version of WSL (1.0 and newer).
    $r = Invoke-WsdWsl -Arguments @('--version') -TimeoutSeconds 30
    if ($r.TimedOut -or $r.ExitCode -ne 0) { return $null }
    return $r.Text
}

function Get-WsdRunningText {
    $r = Invoke-WsdWsl -Arguments @('--list', '--running', '--quiet') -TimeoutSeconds 30
    if ($r.TimedOut) { return '' }
    return $r.Text
}

function Get-WsdRegisteredDistros {
    # Read from the registry, not "wsl -l": the registry looks the same on every
    # Windows language. Microsoft's disk-space page locates ext4.vhdx this way.
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    if (-not (Test-Path -LiteralPath $key)) { return @() }
    $out = @()
    foreach ($k in Get-ChildItem -LiteralPath $key) {
        $name = $k.GetValue('DistributionName')
        if (-not $name) { continue }
        $base = [string]$k.GetValue('BasePath')
        if ($base.StartsWith('\\?\')) { $base = $base.Substring(4) }
        $vhd = $k.GetValue('VhdFileName')
        if (-not $vhd) { $vhd = 'ext4.vhdx' }
        $ver = $k.GetValue('Version')
        if ($null -eq $ver) { $ver = 1 }
        $out += [pscustomobject]@{ Name = [string]$name; BasePath = $base; VhdPath = (Join-Path $base $vhd); Version = [int]$ver }
    }
    return $out
}

function Get-WsdUsedText {
    param([Parameter(Mandatory)][string]$Distro)
    # POSIX df output works on GNU coreutils and on BusyBox (Alpine).
    $r = Invoke-WsdWsl -Arguments @('--distribution', $Distro, '--exec', 'df', '-kP', '/') -TimeoutSeconds 90
    Assert-WsdWslOk -Result $r -What "Reading disk use in $Distro"
    return $r.Text
}

function Get-WsdZoneText {
    # Lists "<size><TAB><path under home>" for every *:Zone.Identifier file in
    # the default user's home. -xdev keeps it on the distro's own disk, so
    # /mnt/c and other mounts are never searched; find does not follow links.
    param([Parameter(Mandatory)][string]$Distro)
    $r = Invoke-WsdWsl -Arguments @('--distribution', $Distro, '--cd', '~', '--exec', 'find', '.', '-xdev', '-type', 'f', '-name', '*:Zone.Identifier', '-printf', '%s\t%P\n') -TimeoutSeconds 180
    if ($r.TimedOut) { throw "Searching $Distro took too long and was stopped." }
    # find returns 1 when some folders cannot be read; the rest is still valid.
    if ($r.ExitCode -ne 0 -and -not $r.Text.Trim()) { Assert-WsdWslOk -Result $r -What "Searching $Distro" }
    return $r.Text
}

function Remove-WsdZoneFiles {
    # Deletes exactly the listed files (paths under the default user's home),
    # passed on stdin separated by NUL bytes so no name is ever split or expanded.
    param([Parameter(Mandatory)][string]$Distro, [Parameter(Mandatory)][string[]]$Paths)
    $list = (($Paths | ForEach-Object { './' + $_ }) -join [char]0) + [char]0
    $bytes = (New-Object Text.UTF8Encoding $false).GetBytes($list)
    $r = Invoke-WsdWsl -Arguments @('--distribution', $Distro, '--cd', '~', '--exec', 'xargs', '-0', '-r', 'rm', '-f', '--') -TimeoutSeconds 180 -InputBytes $bytes
    Assert-WsdWslOk -Result $r -What "Deleting files in $Distro"
}

function Invoke-WsdTrim {
    # Tells the virtual disk which blocks are free, so compacting can drop them.
    param([Parameter(Mandatory)][string]$Distro)
    $r = Invoke-WsdWsl -Arguments @('--distribution', $Distro, '--user', 'root', '--exec', 'fstrim', '-v', '/') -TimeoutSeconds 600
    Assert-WsdWslOk -Result $r -What "fstrim in $Distro"
    return $r.Text.Trim()
}

function Clear-WsdPageCache {
    # Drops the Linux file cache; all WSL 2 distros share one kernel, so one call is enough.
    param([Parameter(Mandatory)][string]$Distro)
    $r = Invoke-WsdWsl -Arguments @('--distribution', $Distro, '--user', 'root', '--exec', 'sh', '-c', 'sync; echo 1 > /proc/sys/vm/drop_caches') -TimeoutSeconds 60
    Assert-WsdWslOk -Result $r -What "Dropping the cache in $Distro"
}

function Stop-WsdWsl {
    # "Immediately terminates all running distributions and the WSL 2 lightweight utility virtual machine."
    $r = Invoke-WsdWsl -Arguments @('--shutdown') -TimeoutSeconds 120
    Assert-WsdWslOk -Result $r -What 'wsl --shutdown'
}

function Set-WsdSparse {
    # wsl --manage <distro> --set-sparse <true|false> (WSL 2.0.0 and newer).
    param([Parameter(Mandatory)][string]$Distro, [Parameter(Mandatory)][bool]$Value)
    $t = Invoke-WsdWsl -Arguments @('--terminate', $Distro) -TimeoutSeconds 60
    $word = 'false'
    if ($Value) { $word = 'true' }
    $r = Invoke-WsdWsl -Arguments @('--manage', $Distro, '--set-sparse', $word) -TimeoutSeconds 600
    Assert-WsdWslOk -Result $r -What "Setting sparse=$word on $Distro"
}

# ---------- Files ----------

$script:WsdNativeLoaded = $false
function Get-WsdOnDiskSize {
    # The space a file really takes: smaller than its length when it is sparse.
    param([Parameter(Mandatory)][string]$Path)
    if (-not $script:WsdNativeLoaded) {
        Add-Type -Namespace WsdNative -Name Files -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern uint GetCompressedFileSizeW(string lpFileName, out uint lpFileSizeHigh);
'@
        $script:WsdNativeLoaded = $true
    }
    $high = [uint32]0
    $low = [WsdNative.Files]::GetCompressedFileSizeW($Path, [ref]$high)
    if ($low -eq [uint32]::MaxValue -and [Runtime.InteropServices.Marshal]::GetLastWin32Error() -ne 0) { return $null }
    return ([int64]$high -shl 32) + [int64]$low
}

function Get-WsdFileInfo {
    param([Parameter(Mandatory)][string]$Path)
    $f = New-Object IO.FileInfo $Path
    if (-not $f.Exists) { return $null }
    $onDisk = $null
    try { $onDisk = Get-WsdOnDiskSize -Path $Path } catch { }
    if ($null -eq $onDisk) { $onDisk = [int64]$f.Length }
    return [pscustomobject]@{
        Path   = $Path
        Length = [int64]$f.Length
        OnDisk = [int64]$onDisk
        Sparse = (($f.Attributes -band [IO.FileAttributes]::SparseFile) -ne 0)
    }
}

function Wait-WsdFileUnlocked {
    # After wsl --shutdown the disk file can stay open for a few seconds.
    param([Parameter(Mandatory)][string]$Path, [int]$Seconds = 60)
    for ($i = 0; $i -lt $Seconds; $i++) {
        try {
            $s = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
            $s.Close()
            return $true
        } catch { Start-Sleep -Seconds 1 }
    }
    return $false
}

function Read-WsdFileBytes {
    param([Parameter(Mandatory)][string]$Path)
    if (-not [IO.File]::Exists($Path)) { return $null }
    return [IO.File]::ReadAllBytes($Path)
}

function Write-WsdFileBytes {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][byte[]]$Bytes)
    [IO.File]::WriteAllBytes($Path, $Bytes)
}

function Remove-WsdFile { param([Parameter(Mandatory)][string]$Path); if ([IO.File]::Exists($Path)) { [IO.File]::Delete($Path) } }

function Get-WsdWslConfigPath {
    # .wslconfig lives in %UserProfile% and does not exist until someone makes it.
    $home2 = $env:USERPROFILE
    if (-not $home2) { $home2 = [Environment]::GetFolderPath('UserProfile') }
    return (Join-Path $home2 '.wslconfig')
}

function Get-WsdDockerDisks {
    # Docker Desktop keeps its images, containers and volumes in its own .vhdx.
    $base = $env:LOCALAPPDATA
    if (-not $base) { return @() }
    $out = @()
    foreach ($rel in 'Docker\wsl\disk\docker_data.vhdx', 'Docker\wsl\data\ext4.vhdx', 'Docker\wsl\main\ext4.vhdx') {
        $i = Get-WsdFileInfo -Path (Join-Path $base $rel)
        if ($i) { $out += $i }
    }
    return $out
}

# ---------- Memory ----------

function Get-WsdTotalMemory {
    try { return [int64](Get-CimInstance -ClassName Win32_ComputerSystem).TotalPhysicalMemory } catch { return $null }
}

function Get-WsdVmmemBytes {
    # The WSL 2 virtual machine shows up as VmmemWSL (or vmmem on older Windows).
    foreach ($n in 'vmmemWSL', 'vmmem') {
        $p = @(Get-Process -Name $n -ErrorAction SilentlyContinue)
        if ($p.Count) {
            $sum = [int64]0
            foreach ($x in $p) { $sum += [int64]$x.WorkingSet64 }
            if ($sum -gt 0) { return $sum }
        }
    }
    return $null
}

# ---------- Compacting a virtual disk ----------

function Test-WsdHyperVModule { return [bool](Get-Command Optimize-VHD -ErrorAction SilentlyContinue) }

function Invoke-WsdCompactVhdNow {
    # Needs administrator rights and the disk must not be in use.
    # Optimize-VHD -Mode Full needs the disk attached read-only; diskpart's
    # "compact vdisk" needs it detached or attached read-only.
    param([Parameter(Mandatory)][string]$Path)
    if (Test-WsdHyperVModule) {
        Mount-VHD -Path $Path -ReadOnly -ErrorAction Stop
        try { Optimize-VHD -Path $Path -Mode Full -ErrorAction Stop }
        finally { Dismount-VHD -Path $Path -ErrorAction SilentlyContinue }
        return 'Optimize-VHD'
    }
    $script = Join-Path ([IO.Path]::GetTempPath()) ('wsl-doctor-' + [guid]::NewGuid().ToString('N') + '.txt')
    Set-Content -LiteralPath $script -Value (Get-WsdDiskpartScript -Path $Path) -Encoding ASCII
    try {
        $out = & diskpart.exe /s $script 2>&1
        if ($LASTEXITCODE -ne 0) {
            # Leave nothing attached if a later step failed.
            Set-Content -LiteralPath $script -Value @(('select vdisk file="{0}"' -f $Path), 'detach vdisk', 'exit') -Encoding ASCII
            & diskpart.exe /s $script 2>&1 | Out-Null
            throw ("diskpart failed: " + (($out | Select-Object -Last 3) -join ' '))
        }
    } finally { Remove-Item -LiteralPath $script -ErrorAction SilentlyContinue }
    return 'diskpart'
}

function Invoke-WsdCompactVhd {
    # Compacts right away when already administrator. Otherwise it starts this
    # tool's "compact-vhd" command in an administrator window for this one file
    # and waits for it; everything else stays in the normal window.
    param([Parameter(Mandatory)][string]$Path)
    if (Test-WsdAdmin) { return (Invoke-WsdCompactVhdNow -Path $Path) }
    if (-not $script:WsdEntryScript) { throw 'Compacting needs administrator rights.' }
    $resultFile = Join-Path ([IO.Path]::GetTempPath()) ('wsl-doctor-' + [guid]::NewGuid().ToString('N') + '.txt')
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $script:WsdEntryScript), 'compact-vhd', '-VhdPath', ('"{0}"' -f $Path), '-ResultFile', ('"{0}"' -f $resultFile))
    try { Start-Process -FilePath 'powershell.exe' -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList $argList | Out-Null }
    catch { throw 'Compacting needs administrator rights, and they were not given.' }
    if (-not [IO.File]::Exists($resultFile)) { throw 'The administrator window closed without a result.' }
    $text = [IO.File]::ReadAllText($resultFile).Trim()
    Remove-Item -LiteralPath $resultFile -ErrorAction SilentlyContinue
    if ($text -like 'ok *') { return $text.Substring(3) }
    throw $text
}
