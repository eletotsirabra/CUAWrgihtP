# Read-only checks for Docker Desktop on Windows. Dot-sourcing performs no checks.
function Get-CuaAllocatedBytes {
    param([Parameter(Mandatory)][string]$Path)
    if (-not ('CuaDiskSize' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class CuaDiskSize {
    [StructLayout(LayoutKind.Sequential)]
    struct StandardInfo {
        public long AllocationSize;
        public long EndOfFile;
        public uint NumberOfLinks;
        public byte DeletePending;
        public byte Directory;
    }
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)]
    static extern SafeFileHandle CreateFileW(string name, uint access, uint share,
        IntPtr attr, uint mode, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetFileInformationByHandleEx(SafeFileHandle handle, int kind,
        out StandardInfo data, int size);
    public static long Allocated(string path) {
        // Read allocation metadata without locking an active sparse Docker disk.
        using (var handle = CreateFileW(path, 0, 7, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
            StandardInfo data;
            if (handle.IsInvalid || !GetFileInformationByHandleEx(handle, 1, out data,
                    Marshal.SizeOf(typeof(StandardInfo))))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            return data.AllocationSize;
        }
    }
}
'@
    }
    [CuaDiskSize]::Allocated($Path)
}

function Test-CuaDirectPath {
    param([string]$Path)
    $part = [IO.Path]::GetFullPath($Path)
    while ($part) {
        if ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint) { return $false }
        $part = [IO.Path]::GetDirectoryName($part)
    }
    return $true
}

function Get-CuaFolderUsage {
    param([Parameter(Mandatory)][string]$Path)
    $total = [pscustomobject]@{
        Path = $Path; Exists = $false; Files = 0; LogicalBytes = 0L; AllocatedBytes = 0L
        Errors = 0; SkippedReparsePoints = 0
    }
    try {
        $dir = [IO.DirectoryInfo]::new($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path))
        $total.Path = $dir.FullName
        $total.Exists = $dir.Exists
        if (-not $dir.Exists) { return $total }
        if (-not (Test-CuaDirectPath $dir.FullName)) {
            $total.SkippedReparsePoints++
            return $total
        }
        $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
        $pending.Push($dir)
        while ($pending.Count) {
            $current = $pending.Pop()
            try { $items = $current.GetFileSystemInfos() } catch { $total.Errors++; continue }
            foreach ($item in $items) {
                try {
                    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                        $total.SkippedReparsePoints++
                    } elseif ($item -is [IO.DirectoryInfo]) {
                        $pending.Push($item)
                    } else {
                        $total.Files++
                        $total.LogicalBytes += $item.Length
                        $total.AllocatedBytes += Get-CuaAllocatedBytes $item.FullName
                    }
                } catch { $total.Errors++ }
            }
        }
    } catch { $total.Errors++ }
    return $total
}

function Get-CuaHypervisorPresent {
    # WHP reports the current boot's runtime state, independent of the boot preference.
    if (-not ('CuaWhpStatus' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class CuaWhpStatus {
    [DllImport("WinHvPlatform.dll", ExactSpelling=true)]
    static extern int WHvGetCapability(uint code, out int value, uint bytes, out uint written);
    public static bool Present() {
        int present;
        uint written;
        int hr = WHvGetCapability(0, out present, 4, out written);
        Marshal.ThrowExceptionForHR(hr);
        if (written != 4) throw new InvalidOperationException("Unexpected WHP response.");
        return present != 0;
    }
}
'@
    }
    return [CuaWhpStatus]::Present()
}

function Get-CuaVmmEvidence {
    param([switch]$NoWake)
    $ErrorActionPreference = 'Stop'
    $result = [pscustomobject]@{
        Ready = $false; Reason = ''; Endpoint = $null; OSType = $null; KernelVersion = $null
        EngineTypeWindows = $null; SailorPid = $null; SailorDataFolder = $null
        DiskPath = $null; LogicalBytes = $null; AllocatedBytes = $null
        Cpus = $null; MemoryMiB = $null; HypervisorPresent = $null
    }
    $stage = 'Windows Hypervisor Platform unavailable. Check Windows features and boot events.'
    try {
        $result.HypervisorPresent = Get-CuaHypervisorPresent
        if (-not $result.HypervisorPresent) {
            throw 'Windows hypervisor not loaded. Check hypervisorlaunchtype and restart Windows after an approved change. Keep Docker VMM selected.'
        }
        $stage = 'Check Docker Desktop and the desktop-linux context.'
        if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
            throw 'Docker CLI not found. Install Docker Desktop with Docker VMM first.'
        }
        $endpoint = docker --context desktop-linux context inspect desktop-linux --format '{{.Endpoints.docker.Host}}' 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $endpoint) { throw $stage }
        $result.Endpoint = ([string]$endpoint).Trim()
        if ($result.Endpoint -ne 'npipe:////./pipe/dockerDesktopLinuxEngine') {
            throw 'desktop-linux must target the local Docker Desktop Linux named pipe.'
        }

        # Install preferences alone do not prove which backend is running.
        $stage = 'Check General > Virtual Machine Manager and apply Docker VMM.'
        $path = Join-Path $env:APPDATA 'Docker\settings-store.json'
        if (-not [IO.File]::Exists($path)) { throw "No active user settings. $stage" }
        $settings = [IO.File]::ReadAllText($path) | ConvertFrom-Json
        foreach ($key in 'EngineTypeWindows','SailorDataFolder') {
            if ($settings.PSObject.Properties[$key]) { $result.$key = $settings.$key }
        }
        if ($result.EngineTypeWindows -ne 'docker-vmm') { throw $stage }

        $stage = 'Check VM resources > Disk image location. Confirm an active disk under E:\DockerData.'
        $root = 'E:\DockerData'
        if ($result.SailorDataFolder -notmatch '^E:[\\/]') { throw $stage }
        $folder = [IO.Path]::GetFullPath($result.SailorDataFolder).TrimEnd('\')
        if (($folder -ne $root -and -not $folder.StartsWith("$root\", [StringComparison]::OrdinalIgnoreCase)) -or
            -not (Test-CuaDirectPath $folder)) { throw $stage }
        # New installs use a sparse raw image. Existing installations can still use VHDX.
        $disks = @(foreach ($directory in $folder, (Join-Path $folder 'vm-data')) {
            foreach ($name in 'DockerDesktop.raw','DockerDesktop.vhdx') {
                $file = Join-Path $directory $name
                if ([IO.File]::Exists($file) -and (Test-CuaDirectPath $file)) { [IO.FileInfo]::new($file) }
            }
        })
        if ($disks.Count -ne 1 -or $disks[0].Length -le 0) {
            throw "Missing or ambiguous Docker VMM disk. $stage"
        }
        $result.DiskPath = $disks[0].FullName
        $result.LogicalBytes = $disks[0].Length
        $result.AllocatedBytes = Get-CuaAllocatedBytes $result.DiskPath

        # Resource Saver stops Sailor while Desktop can still return cached docker info.
        # Only contact the engine after validating the local pipe, backend and E: disk.
        $stage = 'Docker VMM is inactive. Start Docker Desktop and verify Docker VMM.'
        $sailor = Get-Process -Name 'com.docker.sailor' -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $sailor -and -not $NoWake -and (Get-Process -Name 'com.docker.backend' -ErrorAction SilentlyContinue)) {
            $stage = 'Docker VMM did not wake. Check Docker Desktop for a paused engine or a startup error.'
            Write-Host 'Docker VMM is inactive. Requesting local engine disk usage to wake Resource Saver...'
            $null = docker --context desktop-linux system df --format '{{.Type}}' 2>$null
            if ($LASTEXITCODE -ne 0) { throw $stage }
            $timer = [Diagnostics.Stopwatch]::StartNew()
            do {
                $sailor = Get-Process -Name 'com.docker.sailor' -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($sailor) { break }
                Start-Sleep -Milliseconds 250
            } while ($timer.Elapsed.TotalSeconds -lt 15)
        }
        if (-not $sailor) { throw $stage }
        $result.SailorPid = $sailor.Id

        $stage = 'Verify that the local Docker Desktop Linux Engine is responding.'
        $raw = docker --context desktop-linux info --format '{{json .}}' 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $raw) { throw $stage }
        $info = $raw | ConvertFrom-Json
        $result.OSType = $info.OSType
        $result.KernelVersion = $info.KernelVersion
        if ($result.OSType -ne 'linux' -or -not $result.KernelVersion -or
            $result.KernelVersion -match 'microsoft|wsl' -or $info.OperatingSystem -ne 'Docker Desktop') {
            throw 'Expected a local Docker Desktop Linux Engine without a WSL kernel.'
        }
        $result.Cpus = $info.NCPU
        $result.MemoryMiB = [math]::Round($info.MemTotal / 1MB)
        $result.Ready = $true
        $result.Reason = 'Docker VMM, local Linux Engine and E: disk verified.'
    } catch {
        # Never propagate JSON parser errors, which may contain settings or proxy credentials.
        $result.Reason = if ($_.Exception -is [Management.Automation.RuntimeException] -and
            $_.CategoryInfo.Reason -eq 'RuntimeException') { $_.Exception.Message } else { $stage }
    }
    return $result
}

function Assert-CuaVmm {
    param([switch]$NoWake)
    $evidence = Get-CuaVmmEvidence -NoWake:$NoWake
    if (-not $evidence.Ready) { throw $evidence.Reason }
}
