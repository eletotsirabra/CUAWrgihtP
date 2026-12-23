[CmdletBinding()]
param()
. (Join-Path $PSScriptRoot 'common.ps1')
Invoke-CuaSession {
    Test-CuaCompose
    Assert-CuaVmm
    $run = New-CuaRun 'doctor'
    Invoke-CuaPython 'diagnostics.py'
    $result = Get-Content -LiteralPath (Join-Path $run.outputs 'diagnostics.json') -Encoding UTF8 -Raw | ConvertFrom-Json
    if (-not $result.checks.Screenshot) { throw 'No successful screenshot diagnostic.' }
}
