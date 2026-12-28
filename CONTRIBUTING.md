# Contributing to wsl-doctor

The goal: **give WSL's space and memory back to Windows without ever losing anything inside Linux.**

## How the code is laid out

```
wsldoc.ps1           entry point: menu and commands (scan, fix, undo, history)
src/Platform.ps1     everything that touches Windows: wsl.exe, the registry, files, diskpart, Optimize-VHD
src/Analysis.ps1     pure functions: parsing wsl.exe and Linux output, editing .wslconfig, size math
src/Scan.ps1         gathers the facts once
src/Core.ps1         check registry, undo journal, history, engine
src/Ui.ps1           output and choosing
checks/*.ps1         one file per check
tests/               runner, fake platform, made-up PCs, tests
```

A check is a `Register-WsdCheck @{ ... }` with `Id`, `Name`, `Impact`, `Why`, `Test`, and for fixes `Kind` (`Change` needs `Apply` and `Undo`, `OneWay` needs `Apply`), `Tradeoff` and `AskFirst` (for anything that stops WSL or deletes files). Checks never call Windows directly; the lint tests enforce it.

## Rules

- Read `wsl.exe` output by numbers and registered names, never by its words: they change with the Windows language.
- `wsl.exe` prints its own messages in UTF-16 and Linux output in UTF-8. Use `Invoke-WsdWsl`, which handles both and has a time limit.
- Never run anything inside a distro the user left out with `-Only`.
- Change `.wslconfig` only through `Set-WsdIniValue` and keep every other byte.
- Link Microsoft's documentation or the WSL issue for anything a check claims.

## Running the tests

```bash
pwsh -File tests/Run-Tests.ps1                     # PowerShell 7 on Windows, macOS or Linux
pwsh -File tests/Run-Tests.ps1 -Filter wslconfig
```

```powershell
powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1    # Windows PowerShell 5.1
```

The tests never start `wsl.exe`: `tests/FakePlatform.ps1` replaces every function in `src/Platform.ps1`, and `tests/Profiles.ps1` holds made-up PCs (invented distro names, paths and GUIDs).

## Style

- Windows PowerShell 5.1 compatible and plain ASCII; the lint tests check this. One-line functions end their `param(...)` with `;`.
- Plain words for anything the user reads; always say what they give up.
