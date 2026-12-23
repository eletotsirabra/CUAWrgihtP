[CmdletBinding()]
param([switch]$Run)

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$entry = Join-Path $project 'scripts\docker_run.ps1'
$taskFile = Join-Path $PSScriptRoot 'hust_math_faculty.txt'
$endpoint = $env:CUA_RESPONSES_URL
if (-not (Test-Path -LiteralPath $entry -PathType Leaf)) { throw 'CUAWright launcher not found.' }
$taskText = [IO.File]::ReadAllText($taskFile, [Text.UTF8Encoding]::new($false, $true)).Trim()
if ([string]::IsNullOrWhiteSpace($taskText)) { throw 'Task description is empty.' }

$options = @{
    Task = $taskText
    StartUrl = 'https://maths.hust.edu.cn/szdw/szdw.htm'
    TaskId = 'faculty'
    OutputGroup = 'hust_math'
    ModelName = 'qwen3.8-flash'
    MaxSteps = 300
    RequestTimeout = 120
    CommandTimeout = 900
    MaxOutputTokens = 16384
}

if (-not $Run) {
    [pscustomobject]@{
        Model = $options.ModelName
        StartUrl = $options.StartUrl
        MaxSteps = $options.MaxSteps
        MaxOutputTokens = $options.MaxOutputTokens
        RequestTimeoutSeconds = $options.RequestTimeout
        CommandTimeoutSeconds = $options.CommandTimeout
        TaskLength = $taskText.Length
        EndpointConfigured = -not [string]::IsNullOrWhiteSpace($endpoint)
        OutputGroup = (Join-Path $project 'outputs\hust_math')
        Mode = 'Preview only. Use -Run to start a paid task.'
    }
    return
}

# Use the same provider as the experiment. Never fall back to a different provider.
if ([string]::IsNullOrWhiteSpace($endpoint)) {
    $endpoint = Read-Host 'DashScope HTTPS Responses URL (no API key)'
}
$uri = $null
if (-not [Uri]::TryCreate($endpoint, [UriKind]::Absolute, [ref]$uri) -or
    $uri.Scheme -ne 'https' -or $uri.Host -ne 'dashscope.aliyuncs.com' -or
    -not $uri.IsDefaultPort -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or
    $uri.AbsolutePath -cne '/compatible-mode/v1/responses') {
    throw 'Expected the DashScope mainland China Responses endpoint. Check CUA_RESPONSES_URL.'
}
$endpoint = $uri.AbsoluteUri
# Use the original launcher's secure prompt instead of inheriting another provider's key.
$previousEndpoint = $env:CUA_RESPONSES_URL
$previousKey = $env:CUA_API_KEY
try {
    $env:CUA_RESPONSES_URL = $endpoint
    $env:CUA_API_KEY = $null
    & $entry @options
} finally {
    $env:CUA_RESPONSES_URL = $previousEndpoint
    $env:CUA_API_KEY = $previousKey
    $previousKey = $null
}
