# Scan.ps1
# Gathers every fact the checks need, once. Each part is read in its own try,
# so one failure (a distro that will not start, no rights) does not hide the rest.

function Test-WsdDockerDistro {
    # Docker Desktop's own distros are managed by Docker Desktop; see docker-disk.
    param([string]$Name)
    return ($Name -like 'docker-desktop*')
}

function Get-WsdFacts {
    # -Distros limits everything that runs inside Linux to these distros.
    param([string[]]$Distros = @())
    $f = [ordered]@{
        IsAdmin = $false; Now = (Get-WsdNow); WslPresent = $false; WslVersion = $null; WslVersionText = ''
        Distros = @(); NotFound = @(); Docker = @(); WslConfigPath = ''; WslConfigBytes = $null; WslConfigText = ''
        TotalMemory = $null; VmmemBytes = $null; Errors = @()
    }
    try { $f.IsAdmin = [bool](Test-WsdAdmin) } catch { $f.Errors += 'admin: ' + $_.Exception.Message }
    try { $f.WslPresent = [bool](Test-WsdWslPresent) } catch { $f.Errors += 'wsl.exe: ' + $_.Exception.Message }
    $registered = @()
    try { $registered = @(Get-WsdRegisteredDistros | Where-Object { -not (Test-WsdDockerDistro $_.Name) } | Sort-Object Name) } catch { $f.Errors += 'distros: ' + $_.Exception.Message }
    if ($Distros.Count) {
        foreach ($n in $Distros) { if (-not @($registered | Where-Object { $_.Name -eq $n }).Count) { $f.NotFound += $n } }
        $registered = @($registered | Where-Object { $Distros -contains $_.Name })
    }
    try { $f.Docker = @(Get-WsdDockerDisks) } catch { $f.Errors += 'docker: ' + $_.Exception.Message }
    try {
        $f.WslConfigPath = Get-WsdWslConfigPath
        $f.WslConfigBytes = Read-WsdFileBytes -Path $f.WslConfigPath
        $f.WslConfigText = ConvertFrom-WsdConfigBytes -Bytes $f.WslConfigBytes
    } catch { $f.Errors += '.wslconfig: ' + $_.Exception.Message }

    # wsl.exe is only started when there is a distro to look at, so a PC
    # without WSL is never asked to install anything.
    if ($registered.Count -and $f.WslPresent) {
        try { $f.WslVersionText = [string](Get-WsdWslVersionText); $f.WslVersion = Get-WsdVersionFromText $f.WslVersionText } catch { $f.Errors += 'version: ' + $_.Exception.Message }
        $running = @()
        try { $running = @(ConvertFrom-WsdRunningList -Text (Get-WsdRunningText) -Known @($registered | ForEach-Object { $_.Name })) } catch { $f.Errors += 'running: ' + $_.Exception.Message }
        try { $f.TotalMemory = Get-WsdTotalMemory } catch { }
        try { $f.VmmemBytes = Get-WsdVmmemBytes } catch { }
        foreach ($r in $registered) {
            $d = [pscustomobject]@{
                Name = $r.Name; Version = $r.Version; VhdPath = $null; Length = $null; OnDisk = $null; Sparse = $false
                Running = ($running -contains $r.Name); Used = $null; UsedError = ''; ZoneFiles = $null; ZoneError = ''
            }
            if ($r.Version -ge 2) {
                try {
                    $i = Get-WsdFileInfo -Path $r.VhdPath
                    if ($i) { $d.VhdPath = $r.VhdPath; $d.Length = $i.Length; $d.OnDisk = $i.OnDisk; $d.Sparse = [bool]$i.Sparse }
                } catch { $f.Errors += ('{0} disk file: {1}' -f $r.Name, $_.Exception.Message) }
                # Small disks cannot hide 5 GB, so they are not started just to measure.
                if ($null -ne $d.OnDisk -and $d.OnDisk -ge 5 * $script:WsdGB) {
                    try {
                        $d.Used = ConvertFrom-WsdDf -Text (Get-WsdUsedText -Distro $r.Name)
                        if ($null -eq $d.Used) { $d.UsedError = 'df printed nothing that could be read' }
                    } catch { $d.UsedError = $_.Exception.Message }
                }
            }
            try { $d.ZoneFiles = @(ConvertFrom-WsdFindOutput -Text (Get-WsdZoneText -Distro $r.Name)) } catch { $d.ZoneError = $_.Exception.Message }
            $f.Distros += $d
        }
    } elseif ($registered.Count) {
        $f.Errors += 'wsl.exe was not found, although distros are registered.'
    }
    return [pscustomobject]$f
}

function Get-WsdWsl2Distros {
    param($Facts)
    return @($Facts.Distros | Where-Object { $_.Version -ge 2 -and $_.VhdPath } | Sort-Object Name)
}
