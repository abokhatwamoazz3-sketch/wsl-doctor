# FakePlatform.ps1
# Replaces every function in src/Platform.ps1 with a fake that reads and
# writes $script:Fake, so the checks can be tested on any OS without WSL.

$script:FakeGB = [int64]1073741824

function New-WsdFakeDistro {
    param([string]$Name, [int]$Version = 2, [double]$OnDiskGB = 10, [double]$UsedGB = 5, [switch]$Running, [switch]$Sparse, [object[]]$Zone = @(), [string]$Guid = '')
    $path = $null
    $base = 'C:\Users\example\AppData\Local\Packages\Example.' + $Name + '\LocalState'
    if ($Version -ge 2) {
        if (-not $Guid) { $Guid = '{0}' -f ([guid]::NewGuid().ToString()) }
        $base = 'C:\Users\example\AppData\Local\wsl\{' + $Guid + '}'
        $path = $base + '\ext4.vhdx'
    }
    return [pscustomobject]@{
        Name = $Name; Version = $Version; VhdPath = $path; BasePath = $base
        OnDisk = [int64]($OnDiskGB * $script:FakeGB); Used = [int64]($UsedGB * $script:FakeGB); Sparse = [bool]$Sparse; Running = [bool]$Running
        Zone = New-Object System.Collections.ArrayList (, @($Zone)); UsedFails = $false; ExtraFindLines = ''
    }
}

function Reset-WsdFake {
    param([hashtable]$Options = @{})
    $script:Fake = @{
        Admin = $false
        WslPresent = $true
        VersionText = "WSL version: 2.3.26.0`r`nKernel version: 5.15.167.4-1`r`nWSLg version: 1.0.65`r`nWindows version: 10.0.22631.4602`r`n"
        Distros = @()
        Docker = @()
        ConfigPath = 'C:\Users\example\.wslconfig'
        Config = $null
        TotalMemory = 16 * $script:FakeGB
        Vmmem = 6 * $script:FakeGB
        Locked = @()
        CompactFails = @()
        Calls = New-Object System.Collections.ArrayList
    }
    foreach ($k in $Options.Keys) { $script:Fake[$k] = $Options[$k] }
}

function Get-WsdFakeDistro { param([string]$Name); return @($script:Fake.Distros | Where-Object { $_.Name -eq $Name })[0] }
function Add-WsdFakeCall { param([string]$Text); [void]$script:Fake.Calls.Add($Text) }

function Test-WsdAdmin { return [bool]$script:Fake.Admin }
function Get-WsdNow { return (Get-Date) }
function Start-WsdSleep { param([int]$Seconds); }
function Get-WsdWslExe { return 'C:\Windows\System32\wsl.exe' }
function Test-WsdWslPresent { return [bool]$script:Fake.WslPresent }
function Invoke-WsdWsl { param([string[]]$Arguments, [int]$TimeoutSeconds, [byte[]]$InputBytes); throw 'The tests must never start wsl.exe.' }

function Get-WsdRegisteredDistros {
    return @($script:Fake.Distros | ForEach-Object { [pscustomobject]@{ Name = $_.Name; BasePath = $_.BasePath; VhdPath = $_.VhdPath; Version = $_.Version } })
}
function Get-WsdWslVersionText { Add-WsdFakeCall 'version'; return $script:Fake.VersionText }
function Get-WsdRunningText {
    Add-WsdFakeCall 'list running'
    $names = @($script:Fake.Distros | Where-Object { $_.Running } | ForEach-Object { $_.Name })
    if ($names.Count -eq 0) { return "There are no running distributions.`r`n" }
    return (($names -join "`r`n") + "`r`n")
}

function Get-WsdUsedText {
    param([string]$Distro)
    Add-WsdFakeCall "df $Distro"
    $d = Get-WsdFakeDistro $Distro
    if ($d.UsedFails) { throw 'The distro did not start.' }
    $kb = [int64]($d.Used / 1024)
    return ("Filesystem     1024-blocks      Used Available Capacity Mounted on`n/dev/sdc        1055762868 {0} 990000000       5% /`n" -f $kb)
}

function Get-WsdZoneText {
    param([string]$Distro)
    Add-WsdFakeCall "find $Distro"
    $d = Get-WsdFakeDistro $Distro
    $lines = @($d.Zone | ForEach-Object { '{0}{1}{2}' -f $_.Size, "`t", $_.Path })
    return (($lines -join "`n") + "`n" + $d.ExtraFindLines)
}

function Remove-WsdZoneFiles {
    param([string]$Distro, [string[]]$Paths)
    Add-WsdFakeCall ("rm {0}: {1}" -f $Distro, ($Paths -join '|'))
    $d = Get-WsdFakeDistro $Distro
    foreach ($z in @($d.Zone)) { if ($Paths -contains $z.Path) { $d.Zone.Remove($z) } }
}

function Invoke-WsdTrim { param([string]$Distro); Add-WsdFakeCall "trim $Distro"; return '/: 1 GiB trimmed' }
function Clear-WsdPageCache { param([string]$Distro); Add-WsdFakeCall "dropcache $Distro"; $script:Fake.Vmmem = 2 * $script:FakeGB }
function Stop-WsdWsl { Add-WsdFakeCall 'shutdown'; foreach ($d in $script:Fake.Distros) { $d.Running = $false } }

function Set-WsdSparse {
    param([string]$Distro, [bool]$Value)
    Add-WsdFakeCall ("sparse {0} {1}" -f $Distro, $Value.ToString().ToLower())
    (Get-WsdFakeDistro $Distro).Sparse = $Value
}

function Get-WsdFileInfo {
    param([string]$Path)
    foreach ($d in $script:Fake.Distros) {
        if ($d.VhdPath -and $d.VhdPath -eq $Path) { return [pscustomobject]@{ Path = $Path; Length = [int64]($d.OnDisk * 2); OnDisk = $d.OnDisk; Sparse = $d.Sparse } }
    }
    return $null
}

function Wait-WsdFileUnlocked { param([string]$Path, [int]$Seconds); return ($script:Fake.Locked -notcontains $Path) }

function Read-WsdFileBytes {
    param([string]$Path)
    if ($Path -ne $script:Fake.ConfigPath -or $null -eq $script:Fake.Config) { return $null }
    return [byte[]]$script:Fake.Config
}
function Write-WsdFileBytes { param([string]$Path, [byte[]]$Bytes); Add-WsdFakeCall "write $Path"; $script:Fake.Config = [byte[]]$Bytes }
function Remove-WsdFile { param([string]$Path); Add-WsdFakeCall "delete $Path"; $script:Fake.Config = $null }
function Get-WsdWslConfigPath { return $script:Fake.ConfigPath }
function Get-WsdDockerDisks { return @($script:Fake.Docker) }
function Get-WsdTotalMemory { return $script:Fake.TotalMemory }
function Get-WsdVmmemBytes { return $script:Fake.Vmmem }
function Test-WsdHyperVModule { return $false }
function Get-WsdOnDiskSize { param([string]$Path); return $null }

function Invoke-WsdCompactVhdNow { param([string]$Path); throw 'Not used in tests.' }
function Invoke-WsdCompactVhd {
    param([string]$Path)
    Add-WsdFakeCall "compact $Path"
    if ($script:Fake.CompactFails -contains $Path) { throw 'The disk is attached somewhere else.' }
    foreach ($d in $script:Fake.Distros) { if ($d.VhdPath -eq $Path) { $d.OnDisk = $d.Used + $script:FakeGB } }
    return 'diskpart'
}
