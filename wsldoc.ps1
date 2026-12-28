<#
.SYNOPSIS
  wsl-doctor: gives WSL's unused disk space and memory back to Windows, and
  cleans up the ":Zone.Identifier" files that copying from Windows leaves.

.EXAMPLE
  .\wsldoc.ps1                         # menu
  .\wsldoc.ps1 scan                    # what could be better (changes nothing)
  .\wsldoc.ps1 fix                     # choose what to change
  .\wsldoc.ps1 fix -Yes                # apply every Recommended fix that does not ask first
  .\wsldoc.ps1 fix -Yes -Only disk-space,Ubuntu-22.04
                                       # compact only Ubuntu-22.04's disk
  .\wsldoc.ps1 undo                    # put settings back
  .\wsldoc.ps1 history                 # what was changed and done
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)][ValidateSet('menu', 'scan', 'fix', 'undo', 'history', 'help', 'compact-vhd')][string]$Command = 'menu',
    [string[]]$Only,
    [switch]$Yes,
    [switch]$IncludeOptional,
    [switch]$All,
    [string]$DataDir,
    [string]$VhdPath,
    [string]$ResultFile
)

$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'src\Platform.ps1')
. (Join-Path $PSScriptRoot 'src\Analysis.ps1')
. (Join-Path $PSScriptRoot 'src\Scan.ps1')
. (Join-Path $PSScriptRoot 'src\Core.ps1')
. (Join-Path $PSScriptRoot 'src\Ui.ps1')
foreach ($checkFile in Get-WsdCheckFiles (Join-Path $PSScriptRoot 'checks')) { . $checkFile }
if ($DataDir) { $script:WsdDataDir = $DataDir }
$script:WsdEntryScript = $PSCommandPath

if ($Command -eq 'help') { Get-Help $PSCommandPath -Detailed; return }

if ($Command -eq 'compact-vhd') {
    # Started by Invoke-WsdCompactVhd in an administrator window, for one disk file.
    $msg = ''
    try {
        if (-not $VhdPath -or -not $VhdPath.EndsWith('.vhdx', [StringComparison]::OrdinalIgnoreCase)) { throw 'compact-vhd needs -VhdPath to a .vhdx file.' }
        $msg = 'ok ' + (Invoke-WsdCompactVhdNow -Path $VhdPath)
    } catch { $msg = $_.Exception.Message }
    if ($ResultFile) { [IO.File]::WriteAllText($ResultFile, $msg) } else { Write-Host $msg }
    return
}

# This tool runs as you, not as administrator: WSL distros and .wslconfig
# belong to your Windows account. Only compacting a disk file needs
# administrator rights, and it asks for them for that one step.
$split = Split-WsdOnly -Only $Only -CheckIds @(Get-WsdChecks | ForEach-Object { $_.Id })
$onlyChecks = @($split.Checks)
$onlyDistros = @($split.Distros)

$logDir = Join-Path (Get-WsdDataDir) 'logs'
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
try { Start-Transcript -Path (Join-Path $logDir ((Get-Date).ToString('yyyyMMdd-HHmmss') + "-$Command.log")) | Out-Null } catch { }

try {
    function Get-FactsOnce {
        if (-not $script:factsCache) {
            Write-Host 'Looking at WSL (each distro is started briefly to look inside)...' -ForegroundColor DarkGray
            $script:factsCache = Get-WsdFacts -Distros $onlyDistros
        }
        return $script:factsCache
    }
    function Show-Scan { $f = Get-FactsOnce; Show-WsdFacts $f; [void](Show-WsdScan -Results (Invoke-WsdChecks -Facts $f -Only $onlyChecks)) }
    switch ($Command) {
        'scan' { Show-Scan; Write-WsdLine ''; Write-WsdLine 'Nothing was changed. Run "fix" to choose what to change.' Cyan }
        'fix' { [void](Invoke-WsdFixCommand -Facts (Get-FactsOnce) -Yes:$Yes -IncludeOptional:$IncludeOptional -Only $onlyChecks) }
        'undo' { [void](Invoke-WsdUndoCommand -All:$All) }
        'history' { Show-WsdHistory }
        'menu' {
            while ($true) {
                Write-WsdLine ''
                Write-WsdLine 'wsl-doctor' Cyan
                Write-WsdLine '  1. Scan: what could be better (changes nothing)'
                Write-WsdLine '  2. Fix: choose what to change'
                Write-WsdLine '  3. Undo: put settings back'
                Write-WsdLine '  4. History'
                Write-WsdLine '  Q. Quit'
                $c = Read-Host 'Choose'
                switch -Regex ($c) {
                    '^\s*1' { Show-Scan }
                    '^\s*2' { [void](Invoke-WsdFixCommand -Facts (Get-FactsOnce) -Only $onlyChecks); $script:factsCache = $null }
                    '^\s*3' { [void](Invoke-WsdUndoCommand); $script:factsCache = $null }
                    '^\s*4' { Show-WsdHistory }
                    '^\s*[qQ]' { return }
                }
            }
        }
    }
} finally {
    try { Stop-Transcript | Out-Null } catch { }
}
