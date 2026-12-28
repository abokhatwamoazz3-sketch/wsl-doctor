# Run-Tests.ps1
# Runs every test with no extra modules, on Windows PowerShell 5.1 or PowerShell 7
# (Windows, macOS or Linux). Usage:  powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
param([string]$Filter = '')

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

. (Join-Path $root 'src/Platform.ps1')
. (Join-Path $root 'src/Analysis.ps1')
. (Join-Path $root 'src/Scan.ps1')
. (Join-Path $root 'src/Core.ps1')
. (Join-Path $root 'src/Ui.ps1')
. (Join-Path $PSScriptRoot 'FakePlatform.ps1')
. (Join-Path $PSScriptRoot 'Profiles.ps1')
foreach ($checkFile in Get-WsdCheckFiles (Join-Path $root 'checks')) { . $checkFile }

$script:Passed = 0
$script:Failed = @()
$script:TestDataDir = Join-Path ([IO.Path]::GetTempPath()) ('wsd-tests-' + [guid]::NewGuid().ToString('N'))
$script:WsdDataDir = $script:TestDataDir

function It {
    param([string]$Name, [scriptblock]$Body)
    if ($Filter -and $Name -notlike "*$Filter*") { return }
    try {
        if (Test-Path -LiteralPath $script:TestDataDir) { Remove-Item -LiteralPath $script:TestDataDir -Recurse -Force }
        & $Body
        $script:Passed++
        Write-Host "  ok   $Name" -ForegroundColor Green
    } catch {
        $script:Failed += $Name
        Write-Host "  FAIL $Name" -ForegroundColor Red
        Write-Host ("       {0}" -f $_.Exception.Message) -ForegroundColor Red
        Write-Host ("       {0}" -f $_.InvocationInfo.PositionMessage) -ForegroundColor DarkRed
    }
}
function Assert-True { param($Condition, [string]$Message = 'Expected true'); if (-not $Condition) { throw $Message } }
function Assert-Equal {
    param($Expected, $Actual, [string]$Message = '')
    $e = [string]$Expected; $a = [string]$Actual
    if ($e -ceq $a) { return }
    throw ("Expected <{0}> but got <{1}>. {2}" -f $e, $a, $Message)
}

foreach ($testFile in Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.Tests.ps1' | Sort-Object Name) {
    Write-Host $testFile.Name -ForegroundColor Cyan
    . $testFile.FullName
}

if (Test-Path -LiteralPath $script:TestDataDir) { Remove-Item -LiteralPath $script:TestDataDir -Recurse -Force }
Write-Host ''
Write-Host ("{0} passed, {1} failed" -f $script:Passed, $script:Failed.Count) -ForegroundColor $(if ($script:Failed.Count) { 'Red' } else { 'Green' })
if ($script:Failed.Count) { exit 1 }
exit 0
