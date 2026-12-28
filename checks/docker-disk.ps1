# Docker Desktop keeps images, containers and volumes in its own virtual disk file.
Register-WsdCheck @{
    Id     = 'docker-disk'
    Name   = 'Docker Desktop disk file'
    Impact = 'Medium'
    Kind   = 'Advice'
    Why    = 'Docker Desktop on WSL 2 stores images, containers, volumes and build cache in a virtual disk file. Like a distro''s disk, it grows but does not shrink by itself.'
    Test   = {
        param($Facts)
        $disks = @($Facts.Docker)
        if ($disks.Count -eq 0) { return New-WsdResult -Status NotApplicable -Summary 'No Docker Desktop disk file.' }
        $total = [int64]0
        $details = @()
        foreach ($d in $disks) {
            $total += $d.OnDisk
            $s = ''
            if ($d.Sparse) { $s = ', sparse' }
            $details += ('{0}  {1}{2}' -f (Format-WsdSize $d.OnDisk), $d.Path, $s)
        }
        if ($total -lt 10 * $script:WsdGB) { return New-WsdResult -Status Ok -Summary ('Docker Desktop''s disk file is {0}.' -f (Format-WsdSize $total)) -Details $details }
        $details += 'To do: run "docker system df" to see what uses the space, then "docker system prune" (stopped containers, unused networks, dangling images, build cache). Add -a for every unused image; volumes are only removed with --volumes.'
        $details += 'The file itself only gets smaller after it is compacted: quit Docker Desktop, run "wsl --shutdown", then compact it with Optimize-VHD or diskpart "compact vdisk", as for a distro.'
        return New-WsdResult -Status Advice -Summary ('Docker Desktop''s disk file is {0}. wsl-doctor does not touch it; here is how to shrink it.' -f (Format-WsdSize $total)) -Details $details
    }
}
