[CmdletBinding()]
param()
. (Join-Path $PSScriptRoot 'common.ps1')
Invoke-CuaSession {
    Get-PSDrive C,E | Format-Table Name,Used,Free
    $paths = @('E:\Docker','E:\DockerData','C:\Program Files\Docker','C:\ProgramData\DockerDesktop',
        "$env:LOCALAPPDATA\Docker","$env:APPDATA\Docker","$env:USERPROFILE\.docker",
        'E:\SoftwareCache\CUAWright','E:\Temp\CUAWright',$CuaRoot,"$CuaRoot\outputs",
        "$CuaRoot\workspace","$CuaRoot\logs")
    $paths | ForEach-Object { Get-CuaFolderUsage -Path $_ } | Format-Table Path,Exists,Files,LogicalBytes,AllocatedBytes,Errors -AutoSize
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'Docker CLI missing.' }
    docker --version
    docker compose version
    Test-CuaCompose
    Write-Host 'Compose config: PASSED'
    $evidence = Get-CuaVmmEvidence
    $evidence | Format-List
    if (-not $evidence.Ready) { throw "BLOCKED: $($evidence.Reason)" }
    docker @CuaContext version
    Confirm-CuaExit 'Engine version'
    docker @CuaContext system df -v
    Confirm-CuaExit 'Docker disk usage'
    docker @CuaContext image ls --digests
    Confirm-CuaExit 'Images'
    docker @CuaContext ps -a --size --format 'table {{.ID}}\t{{.Image}}\t{{.Status}}\t{{.Size}}'
    Confirm-CuaExit 'Writable layers'
    docker @CuaContext stats --no-stream
    Confirm-CuaExit 'Stats'
}
