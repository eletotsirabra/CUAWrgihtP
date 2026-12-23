[CmdletBinding()]
param()
. (Join-Path $PSScriptRoot 'common.ps1')
Invoke-CuaSession {
    Assert-CuaVmm
    $run = New-CuaRun 'shell'
    docker @CuaContext @CuaCompose run --rm --no-deps agent /bin/bash
    Confirm-CuaExit 'Shell'
}
