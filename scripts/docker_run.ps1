[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Task,
    [string]$StartUrl,
    [ValidateNotNullOrEmpty()][string]$TaskId = 'task',
    [string]$OutputGroup,
    [ValidatePattern('^[A-Za-z0-9_-]+\.ya?ml$')][string]$ModelConfig = 'local_openai.yaml',
    [string]$ModelName,
    [ValidateRange(1,100000)][int]$MaxSteps,
    [ValidateRange(1,86400)][int]$CommandTimeout,
    [ValidateRange(1,3600)][int]$RequestTimeout,
    [ValidateRange(1,1000000)][int]$MaxOutputTokens,
    [string]$ReasoningEffort,
    [switch]$AttachScreenshot,
    [switch]$DebugLog
)
. (Join-Path $PSScriptRoot 'common.ps1')
$bound = $PSBoundParameters
Invoke-CuaSession {
    Test-CuaCompose
    Assert-CuaVmm
    if ($StartUrl) {
        $url = [uri]$StartUrl
        if (-not $url.IsAbsoluteUri -or $url.Scheme -notin @('http','https') -or $url.UserInfo) { throw 'Invalid start URL.' }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $CuaRoot "configs\$ModelConfig") -PathType Leaf)) { throw 'Model config missing.' }
    $packet = @{task=$Task; id=$TaskId; start=$StartUrl; config=$ModelConfig; model=$ModelName;
        reasoning=$ReasoningEffort; endpoint=[string]$env:CUA_RESPONSES_URL}
    foreach ($pair in @(@('MaxSteps','steps'),@('CommandTimeout','timeout'),@('RequestTimeout','request'),
            @('MaxOutputTokens','tokens'),@('AttachScreenshot','screenshots'),@('DebugLog','debug'))) {
        if ($bound.ContainsKey($pair[0])) {
            $value = $bound[$pair[0]]
            if ($value -is [switch]) { $value = [bool]$value }
            $packet[$pair[1]] = $value
        }
    }
    $run = New-CuaRun $TaskId $OutputGroup
    try {
        $packet.key = if ($packet.endpoint) { $env:CUA_API_KEY } else { $env:OPENAI_API_KEY }
        if (-not $packet.key) {
            $prompt = if ($packet.endpoint) { 'Custom provider API key for this run only' } else { 'OpenAI API key for this run only' }
            $secret = Read-Host $prompt -AsSecureString
            $packet.key = [Net.NetworkCredential]::new('',$secret).Password
        }
        if (-not $packet.key) { throw 'Missing API key.' }
        $encoded = [Convert]::ToBase64String($CuaUtf8.GetBytes(($packet | ConvertTo-Json -Compress)))
        Invoke-CuaPython 'runner.py' $encoded
    } finally {
        $packet.Remove('key')
        $encoded = $null
        if ($secret) { $secret.Dispose() }
    }
}
