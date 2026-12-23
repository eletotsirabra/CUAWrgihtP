[CmdletBinding(SupportsShouldProcess)]
param()
. (Join-Path $PSScriptRoot 'common.ps1')
Invoke-CuaSession {
    Assert-CuaVmm -NoWake
    $ids = @(docker @CuaContext ps --quiet --no-trunc --filter "label=com.docker.compose.project=$CuaProject" --filter 'label=com.docker.compose.service=agent' --filter 'label=io.cuawright.windows.deployment=cuawright-e-35dbcf38')
    Confirm-CuaExit 'List project containers'
    foreach ($id in $ids) {
        if ($id -notmatch '^[a-f0-9]{64}$') { throw 'Unexpected container ID.' }
        if ($PSCmdlet.ShouldProcess($id, 'Stop CUAWright container')) {
            docker @CuaContext stop --time 20 $id
            Confirm-CuaExit 'Stop'
        }
    }
    if (-not $ids.Count) { Write-Host 'No running CUAWright containers.' }
}
