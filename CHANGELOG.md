# Changelog

## 0.1.0 (first release)

- 6 checks: give unused disk space back (trim, `wsl --shutdown`, compact), sparse disks, `autoMemoryReclaim` in `.wslconfig`, drop the cache now, `:Zone.Identifier` files, Docker Desktop's disk.
- Distros found from the registry and the WSL version read by number, so it works on every Windows language.
- `.wslconfig` edits change one line only; undo restores the file byte for byte and refuses if it was edited since.
- `fix -Yes` never compacts disks or deletes files unless the check is named with `-Only`; naming a distro in `-Only` leaves every other distro alone.
- Runs as you; only the compact step asks for administrator rights.
