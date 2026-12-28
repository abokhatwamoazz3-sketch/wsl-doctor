# Profiles.ps1
# Made-up PCs for the tests. Every distro name, path, GUID and file here is invented.

function New-WsdZone { param([string]$Path, [int64]$Size = 26); return [pscustomobject]@{ Path = $Path; Size = $Size } }

function New-WsdConfigBytes {
    # .wslconfig contents as bytes, optionally with a UTF-8 byte order mark.
    param([string]$Text, [switch]$Bom)
    $b = (New-Object Text.UTF8Encoding $false).GetBytes($Text)
    if ($Bom) { $b = [byte[]](@(0xEF, 0xBB, 0xBF) + @($b)) }
    return [byte[]]$b
}

function Use-WsdProfile {
    param([Parameter(Mandatory)][string]$Name, [string[]]$Distros = @())
    switch ($Name) {
        'no-wsl' { Reset-WsdFake @{ WslPresent = $false; Vmmem = $null } }
        'bloated' {
            # A busy developer PC: one big disk with most of it empty, a small
            # one, an old WSL 1 distro, Docker Desktop and copied-in junk files.
            Reset-WsdFake @{
                Distros = @(
                    (New-WsdFakeDistro 'Ubuntu-22.04' -OnDiskGB 60 -UsedGB 18 -Running -Guid '11111111-2222-3333-4444-555555555555' -Zone @(
                            (New-WsdZone 'Downloads/report.pdf:Zone.Identifier' 26),
                            (New-WsdZone 'projects/site/logo final.png:Zone.Identifier' 120),
                            (New-WsdZone 'notes.txt:Zone.Identifier' 26))),
                    (New-WsdFakeDistro 'Debian' -OnDiskGB 9 -UsedGB 6 -Guid 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'),
                    (New-WsdFakeDistro 'Legacy-WSL1' -Version 1),
                    (New-WsdFakeDistro 'docker-desktop' -OnDiskGB 1 -UsedGB 1 -Guid '99999999-8888-7777-6666-555555555555'))
                Docker = @([pscustomobject]@{ Path = 'C:\Users\example\AppData\Local\Docker\wsl\disk\docker_data.vhdx'; Length = 42 * $script:FakeGB; OnDisk = 42 * $script:FakeGB; Sparse = $false })
            }
        }
        'tidy' {
            Reset-WsdFake @{
                Distros = @((New-WsdFakeDistro 'Ubuntu' -OnDiskGB 20 -UsedGB 17 -Sparse -Guid '22222222-3333-4444-5555-666666666666'))
                Config = (New-WsdConfigBytes "[wsl2]`r`nmemory=8GB`r`n`r`n[experimental]`r`nautoMemoryReclaim=gradual`r`n")
                Vmmem = $null
            }
        }
        'sparse-bloated' {
            Reset-WsdFake @{
                Distros = @(
                    (New-WsdFakeDistro 'Fedora-Example' -OnDiskGB 30 -UsedGB 10 -Sparse -Guid '33333333-4444-5555-6666-777777777777'),
                    (New-WsdFakeDistro 'Ubuntu-24.04' -OnDiskGB 50 -UsedGB 20 -Guid '44444444-5555-6666-7777-888888888888'))
            }
        }
        'old-wsl' {
            # The WSL that comes with Windows: no "wsl --version", no sparse disks.
            Reset-WsdFake @{ VersionText = $null; Distros = @((New-WsdFakeDistro 'Ubuntu' -OnDiskGB 12 -UsedGB 10 -Guid '55555555-6666-7777-8888-999999999999')) }
        }
        'reclaim-off' {
            Reset-WsdFake @{
                Distros = @((New-WsdFakeDistro 'Ubuntu-22.04' -OnDiskGB 4 -UsedGB 3.5 -Running -Guid '66666666-7777-8888-9999-000000000000'))
                Config = (New-WsdConfigBytes "# my settings`r`n[wsl2]`r`nprocessors=4`r`n`r`n[experimental]`r`n  autoMemoryReclaim = disabled  # was too slow`r`nsparseVhd=true`r`n" -Bom)
            }
        }
        default { throw "No profile named $Name" }
    }
    return (Get-WsdFacts -Distros $Distros)
}
