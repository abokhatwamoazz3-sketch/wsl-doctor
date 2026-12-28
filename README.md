# wsl-doctor

Give WSL's unused disk space and memory back to Windows, and clean up the `:Zone.Identifier` files that copying from Windows leaves in Linux.

It fixes three of the most up-voted open complaints about WSL:

| Complaint | What wsl-doctor does |
|---|---|
| [microsoft/WSL#4699](https://github.com/microsoft/WSL/issues/4699): the `ext4.vhdx` disk file grows but never shrinks | Measures the gap between the disk file and the files inside each distro, then (when you agree) trims, shuts WSL down and compacts the file. Or makes the disk sparse so it can shrink by itself. |
| [microsoft/WSL#4166](https://github.com/microsoft/WSL/issues/4166): `VmmemWSL` keeps memory Linux no longer uses | Sets `autoMemoryReclaim=gradual` in `.wslconfig` (undoable, every other line kept as it was), explains the `memory=` cap, and can drop Linux's file cache right now. |
| [microsoft/WSL#7456](https://github.com/microsoft/WSL/issues/7456): `file:Zone.Identifier` files appear inside WSL | Lists them in each distro's home folder and deletes exactly those, after you confirm. |

Windows 10 and 11. Runs on the Windows PowerShell that is already on every Windows PC, so there is nothing to install.

> Status: version 0.1. Everything that decides what to do (version parsing, `.wslconfig` editing, the size math, which files count) is tested; the parts that call `wsl.exe`, `diskpart` and `Optimize-VHD` are tested with fakes and have not had many runs on real PCs yet. Please [report what you see](../../issues/new?template=bug_report.md).

## Quick start

1. Download the ZIP (green **Code** button > **Download ZIP**) and extract it.
2. Double-click **Start.bat**. It runs as you, not as administrator, because WSL distros belong to your Windows account. Only compacting a disk asks for administrator rights, for that one step.
3. Choose **1. Scan** (changes nothing), then **2. Fix**.

From a PowerShell window:

```powershell
powershell -ExecutionPolicy Bypass -File .\wsldoc.ps1 scan                       # what could be better
powershell -ExecutionPolicy Bypass -File .\wsldoc.ps1 fix                        # choose what to change
powershell -ExecutionPolicy Bypass -File .\wsldoc.ps1 fix -Yes                   # every Recommended fix that does not ask first
powershell -ExecutionPolicy Bypass -File .\wsldoc.ps1 fix -Yes -Only disk-space,Ubuntu-22.04
powershell -ExecutionPolicy Bypass -File .\wsldoc.ps1 undo                       # put settings back
powershell -ExecutionPolicy Bypass -File .\wsldoc.ps1 history                    # what was changed and done
```

`-Only` takes check ids and distro names. When it names a distro, no other distro is started, measured or changed. (`wsl --shutdown` still stops every distro; that is how WSL works.)

## Example

This is the scan of the made-up PC in [tests/Profiles.ps1](tests/Profiles.ps1) (profile `bloated`), printed by the real code:

```
wsl-doctor 0.1.0
  WSL 2.3.26.0, 3 distro(s):
    Debian: WSL 2, disk file 9.0 GB, files inside 6.0 GB
    Legacy-WSL1: WSL 1
    Ubuntu-22.04: WSL 2, was running, disk file 60.0 GB, files inside 18.0 GB
  Docker Desktop disk: 42.0 GB

 1. [RECOMMENDED] Give unused space in WSL disk files back to Windows
      About 42.0 GB could come back to Windows by compacting 1 disk file(s).
      - The estimate is the disk file minus the files inside; the file keeps some space for
      itself, so the real gain is a little smaller.
      Why: Each WSL 2 distro keeps its files in one virtual disk file (ext4.vhdx) on C:. It
      grows when files are added inside Linux, but does not shrink when they are deleted.
      Trimming the free blocks and compacting the file gives that space back.
      You give up: It runs "wsl --shutdown" first, which stops every running distro and
      Docker Desktop, so save your work in Linux. Compacting asks for administrator rights.
      Compacting has been reported to damage a disk in rare cases; if a distro holds work
      you cannot lose, back it up first with "wsl --export".
      Asks before it runs; "fix -Yes" skips it unless you add -Only disk-space.
          Debian: disk file 9.0 GB, files inside 6.0 GB, about 3.0 GB (33%) could come back  (trim and compact)
        * Ubuntu-22.04: disk file 60.0 GB, files inside 18.0 GB, about 42.0 GB (70%) could come back  (trim and compact)

 2. [OPTIONAL] Let WSL give unused memory back to Windows
      autoMemoryReclaim is not set in .wslconfig, so WSL uses its default: dropCache in
      Microsoft's current documentation, but it was an opt-in setting when it first shipped
      in WSL 2.0.0. Setting "gradual" makes sure memory is given back on every WSL 2
      version.
      - No memory cap is set, so WSL may take up to half of the PC's memory (about 8.0 GB on
...
```

And `fix -Yes -Only disk-space` on the same PC (in the tests, a compacted fake disk shrinks to the files inside plus 1 GB):

```
  done   Give unused space in WSL disk files back to Windows
         Ubuntu-22.04: 60.0 GB -> 19.0 GB, 41.0 GB given back (compacted with diskpart).
         In total 41.0 GB given back to Windows.

Settings can be put back with: undo. Deleted files and compacted disks are one-way.
```

## What it looks at

| Check | Kind | What it does | You give up |
|---|---|---|---|
| `disk-space` | One-way, asks first | Per WSL 2 distro: disk file size vs `df` inside. Recommended at 5 GB **and** 30% or more. Runs `fstrim` as root, `wsl --shutdown`, then `Optimize-VHD` (Hyper-V module) or `diskpart` `compact vdisk`, read-only attach. Reports what came back. Sparse disks are trimmed only, because Windows does not compact them. | All distros and Docker Desktop stop. Needs administrator for the compact. Back up with `wsl --export` first if you cannot lose a distro. |
| `sparse-disk` | Undoable | `wsl --manage <distro> --set-sparse true` (WSL 2.0.0+, version read by number, so any Windows language works). | Microsoft lists it as experimental; undo can need free space for the full file. |
| `memory-reclaim` | Undoable | `[experimental] autoMemoryReclaim=gradual` in `%USERPROFILE%\.wslconfig`. Only that line changes; undo restores the file byte for byte, and refuses if you edited it since. Advice on `[wsl2] memory=`. | Cached files are read from disk again. Takes effect after `wsl --shutdown`. |
| `reclaim-now` | One-way | `sync; echo 1 > /proc/sys/vm/drop_caches` as root, once (all distros share one kernel). Shows VmmemWSL before and after. | A slower first read of big files afterwards. |
| `zone-identifier` | One-way, asks first | `find` in each distro's home with `-xdev` (never `/mnt`), only names ending in exactly `:Zone.Identifier`. Deletes exactly the listed files. | Those files (they only hold the download source). |
| `docker-disk` | Advice | Size of Docker Desktop's disk file and how to shrink it. Never touched. | - |

A PC without WSL gets "nothing to check" and `wsl.exe` is never started.

## Where things are kept

Undo journal, history and logs: `%LOCALAPPDATA%\WslDoctor`. Nothing is sent anywhere.

## Sources

- Microsoft: [.wslconfig settings](https://learn.microsoft.com/en-us/windows/wsl/wsl-config) (`autoMemoryReclaim`, `sparseVhd`, `memory`), [disk space](https://learn.microsoft.com/en-us/windows/wsl/disk-space) (finding `ext4.vhdx` from the registry), [basic commands](https://learn.microsoft.com/en-us/windows/wsl/basic-commands) (`--shutdown`, `--user`), [Optimize-VHD](https://learn.microsoft.com/en-us/powershell/module/hyper-v/optimize-vhd), [compact vdisk](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/compact-vdisk), [WSL September 2023 update](https://devblogs.microsoft.com/commandline/windows-subsystem-for-linux-september-2023-update/) (`--set-sparse`, `autoMemoryReclaim`).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/GOOD_FIRST_ISSUES.md](docs/GOOD_FIRST_ISSUES.md).

## License

MIT
