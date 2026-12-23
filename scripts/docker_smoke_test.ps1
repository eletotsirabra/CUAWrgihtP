[CmdletBinding()]
param()
. (Join-Path $PSScriptRoot 'common.ps1')
Invoke-CuaSession {
    Test-CuaCompose
    Assert-CuaVmm
    $run = New-CuaRun 'smoke'
    Invoke-CuaPython 'smoke.py'
    $result = Join-Path $run.outputs 'smoke.json'
    $record = Get-Content -LiteralPath $result -Encoding UTF8 -Raw | ConvertFrom-Json
    if ($record.status -ne 'PASSED') { throw 'Smoke tests failed.' }
    $hash = (Get-FileHash -LiteralPath $result).Hash
    foreach ($file in @('教师名单.json','教师名单.csv')) {
        if ((Get-Item -LiteralPath (Join-Path $run.outputs $file)).Length -lt 10) { throw "Missing data: $file" }
    }
    foreach ($file in @('task.json','final_script.py','screenshots\教师名单.png','screenshots\example.png')) {
        if ((Get-Item -LiteralPath (Join-Path $run.workspace $file)).Length -lt 10) { throw "Missing file: $file" }
    }
    $second = New-CuaRun 'smoke'
    $module = 'cua_probe_' + [guid]::NewGuid().ToString('N')
    $path = Join-Path $CuaRoot "src\$module.py"
    $content = "VALUE = '$module'"
    $stream = [IO.File]::Open($path,'CreateNew','Write','Read')
    try {
        $bytes = $CuaUtf8.GetBytes($content)
        $stream.Write($bytes,0,$bytes.Length)
        $stream.Flush()
        docker @CuaContext @CuaCompose run --rm --no-deps -T agent python /app/scripts/probe.py $module
        Confirm-CuaExit 'Read-only live source test'
    } finally {
        $stream.Dispose()
        if ([IO.File]::ReadAllText($path) -ceq $content) { Remove-Item -LiteralPath $path }
    }
    if ($run.Id -eq $second.Id -or (Get-FileHash -LiteralPath $result).Hash -ne $hash) { throw 'Prior result changed.' }
    if (-not (Test-Path -LiteralPath (Join-Path $second.outputs 'probe.json'))) { throw 'Second run missing.' }
    Write-Host 'PASSED: two independent auto-removed containers, persistent files and live source mount.'
}
