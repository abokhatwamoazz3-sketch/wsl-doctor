# Good first issues

1. **Docker Desktop compact**: offer the same trim-and-compact as `disk-space` for Docker's disk, only when Docker Desktop is not running.
2. **`[wsl2] memory=` as a fix**: an undoable change that sets a cap the user types, using `Set-WsdIniValue`.
3. **`vmIdleTimeout`**: explain how long the WSL VM stays up after the last distro stops, and offer a shorter value.
4. **`wsl --manage <distro> --resize`** (WSL 2.5+): show the disk's maximum size next to what it uses.
5. **Zone.Identifier outside home**: let the user add more folders to search (never `/mnt`).
6. **More languages in the tests**: real `wsl --version` output from other Windows languages, as character codes.
7. **Report file**: save the scan as a text file to attach to a WSL issue.
