# Catches problems that would only show up on a real Windows PowerShell 5.1.

$script:AllScripts = @(Get-ChildItem -LiteralPath $root -Recurse -Filter '*.ps1' -File | Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' })

It 'every script parses without errors' {
    foreach ($f in $script:AllScripts) {
        $tokens = $null; $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
        Assert-True ($errors.Count -eq 0) ("{0}: {1}" -f $f.Name, ($errors | Select-Object -First 1))
    }
}

It 'scripts are plain ASCII (Windows PowerShell 5.1 misreads other characters)' {
    foreach ($f in $script:AllScripts + @(Get-ChildItem -LiteralPath $root -Filter '*.bat')) {
        $bytes = [IO.File]::ReadAllBytes($f.FullName)
        $bad = @($bytes | Where-Object { $_ -gt 127 }).Count
        Assert-True ($bad -eq 0) ("{0} has {1} non-ASCII bytes" -f $f.Name, $bad)
    }
}

It 'no syntax that only works in PowerShell 7' {
    $ps7Only = 'TernaryExpressionAst', 'PipelineChainAst'
    foreach ($f in $script:AllScripts) {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
        $hits = $ast.FindAll({
                param($n)
                ($ps7Only -contains $n.GetType().Name) -or
                ($n -is [System.Management.Automation.Language.BinaryExpressionAst] -and [string]$n.Operator -eq 'QuestionQuestion') -or
                ($n -is [System.Management.Automation.Language.AssignmentStatementAst] -and [string]$n.Operator -eq 'QuestionQuestionEquals') -or
                ($n.GetType().Name -eq 'MemberExpressionAst' -and $n.NullConditional)
            }, $true)
        Assert-True (@($hits).Count -eq 0) ("{0}: PowerShell 7-only syntax: {1}" -f $f.Name, (@($hits)[0].Extent.Text))
    }
}

It 'no PowerShell 7-only parameters' {
    $rules = @(
        @{ Command = 'ConvertFrom-Json'; Params = @('AsHashtable', 'Depth', 'NoEnumerate') }
        @{ Command = 'ForEach-Object'; Params = @('Parallel', 'ThrottleLimit') }
        @{ Command = 'Get-Content'; Params = @('AsByteStream') }
        @{ Command = 'Set-Content'; Params = @('AsByteStream') }
    )
    foreach ($f in $script:AllScripts) {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
        foreach ($cmd in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
            $name = $cmd.GetCommandName()
            foreach ($r in $rules) {
                if ($name -ne $r.Command) { continue }
                foreach ($p in $cmd.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] }) {
                    Assert-True ($r.Params -notcontains $p.ParameterName) ("{0}: {1} -{2} needs PowerShell 7" -f $f.Name, $name, $p.ParameterName)
                }
            }
            if ($name -eq 'Join-Path') {
                $positional = @($cmd.CommandElements | Select-Object -Skip 1 | Where-Object { $_ -isnot [System.Management.Automation.Language.CommandParameterAst] })
                Assert-True ($positional.Count -le 2) ("{0}: Join-Path with 3+ parts needs PowerShell 7" -f $f.Name)
            }
        }
    }
}

It 'checks never touch the machine directly (only through src/Platform.ps1)' {
    $forbidden = 'Set-ItemProperty', 'New-ItemProperty', 'Remove-ItemProperty', 'Remove-Item', 'Set-Content', 'Get-Content', 'Add-Content', 'Out-File',
    'Get-CimInstance', 'Get-WmiObject', 'Get-Process', 'Stop-Process', 'Start-Process', 'Get-Item', 'Get-ChildItem', 'reg', 'reg.exe',
    'wsl', 'wsl.exe', 'diskpart', 'diskpart.exe', 'Optimize-VHD', 'Mount-VHD', 'Dismount-VHD', 'fsutil', 'fsutil.exe', 'Invoke-WsdWsl'
    foreach ($f in Get-ChildItem -LiteralPath (Join-Path $root 'checks') -Filter '*.ps1') {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
        foreach ($cmd in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
            $name = $cmd.GetCommandName()
            Assert-True ($forbidden -notcontains $name) ("{0} calls {1}; use a function from src/Platform.ps1 so tests can fake it" -f $f.Name, $name)
        }
    }
}

It 'no assignments to PowerShell automatic variables (IsWindows, Host, Args...)' {
    # PowerShell 7 makes $IsWindows read-only; assigning to it breaks only there.
    $auto = 'iswindows', 'islinux', 'ismacos', 'iscoreclr', 'host', 'input', 'args', 'error', 'psitem', '_', 'this', 'matches', 'pid', 'home', 'true', 'false', 'null'
    foreach ($f in $script:AllScripts) {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
        $hits = $ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                ($auto -contains $n.Left.VariablePath.UserPath.ToLower())
            }, $true)
        Assert-True (@($hits).Count -eq 0) ("{0}: assigns to an automatic variable: {1}" -f $f.Name, (@($hits)[0].Extent.Text))
    }
}
