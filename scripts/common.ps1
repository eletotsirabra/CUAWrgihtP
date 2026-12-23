$ErrorActionPreference = 'Stop'
$CuaRoot = Split-Path -Parent $PSScriptRoot
$CuaProject = 'cuawright-research-local'
$CuaCompose = @('compose','--project-directory',$CuaRoot,'--env-file',(Join-Path $CuaRoot '.env.example'),
    '-f',(Join-Path $CuaRoot 'docker-compose.yml'),'-p',$CuaProject)
$CuaContext = @('--context','desktop-linux')
$CuaUtf8 = [Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot 'vmm.ps1')

function Invoke-CuaSession {
    param([scriptblock]$Action)
    $oldPath = $env:PATH
    $oldDir = $env:CUA_RUN_DIR
    $oldConsole = [Console]::OutputEncoding
    try {
        $OutputEncoding = $CuaUtf8
        [Console]::OutputEncoding = $CuaUtf8
        $env:CUA_RUN_DIR = '_unassigned'
        if (Test-Path -LiteralPath 'E:\Docker\resources\bin\docker.exe') {
            $env:PATH = 'E:\Docker\resources\bin;' + $oldPath
        }
        foreach ($proxy in @($env:CUA_HTTP_PROXY, $env:CUA_HTTPS_PROXY)) {
            if ($proxy -and $proxy -notmatch '^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?/?$') {
                throw 'Use a credential-free proxy or configure Docker Desktop.'
            }
        }
        & $Action
    } finally {
        $env:PATH = $oldPath
        $env:CUA_RUN_DIR = $oldDir
        [Console]::OutputEncoding = $oldConsole
    }
}

function Confirm-CuaExit {
    param([string]$Operation, [int]$Code = $LASTEXITCODE)
    if ($Code -ne 0) { throw "$Operation failed (exit $Code)." }
}

function Test-CuaCompose {
    docker @CuaCompose config --quiet
    Confirm-CuaExit 'Compose validation'
}

function Assert-CuaPublicConfigs {
    # This directory is read-only inside the container, but shell tools can read every file.
    foreach ($file in (Get-ChildItem -LiteralPath (Join-Path $CuaRoot 'configs') -Force)) {
        if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $file.Name -notmatch '^[A-Za-z0-9_-]+\.ya?ml$' -or
            [IO.File]::ReadAllText($file.FullName) -match '(?im)(?:^|[{,])[ \t-]*["'']?[\w-]*?(?:api[_-]?key|credentials[_-]?file|password|secret|access[_-]?token)["'']?[ \t]*:[ \t]*[^\s#},]') {
            throw 'Keep only public YAML in configs. Move credentials and private files outside the project.'
        }
    }
}

function New-CuaRun {
    param([string]$TaskId, [string]$OutputGroup)
    foreach ($part in @($TaskId, $OutputGroup)) {
        if ($part -and ($part -notmatch '^[\p{L}\p{N}_-][\p{L}\p{N} _-]{0,59}$' -or
            $part.EndsWith(' ') -or $part -match '^(con|aux|prn|nul|com[1-9]|lpt[1-9])$')) {
            throw 'Unsafe task ID or output group. Use letters, digits, spaces, hyphens or underscores.'
        }
    }
    $id = $TaskId + '_' + [DateTime]::UtcNow.ToString('yyyyMMdd_HHmmss_fff') + '_' + [guid]::NewGuid().ToString('N').Substring(0,10)
    if ($OutputGroup) { $id = "$OutputGroup/$id" }
    if (-not (Test-CuaDirectPath $CuaRoot)) { throw 'Reparse point in project path.' }
    Assert-CuaPublicConfigs
    $paths = @{}
    foreach ($item in 'src','configs','scripts','data','outputs','workspace','logs') {
        $path = Join-Path $CuaRoot $item
        if (-not (Test-Path -LiteralPath $path -PathType Container)) {
            if ($item -in @('src','configs','scripts')) { throw "Missing $item" }
            [void][IO.Directory]::CreateDirectory($path)
        }
        if (-not (Test-CuaDirectPath $path)) { throw "Unsafe mount: $item" }
        if ($item -in @('outputs','workspace','logs')) {
            if ($OutputGroup) {
                $path = Join-Path $path $OutputGroup
                [void][IO.Directory]::CreateDirectory($path)
                if (-not (Test-CuaDirectPath $path)) { throw 'Unsafe output group.' }
            }
            $path = Join-Path (Join-Path $CuaRoot $item) $id
            [void](New-Item -ItemType Directory -Path $path -ErrorAction Stop)
            $paths[$item] = $path
        }
    }
    $env:CUA_RUN_DIR = $id
    foreach ($parent in $paths.outputs, $paths.workspace) {
        [void][IO.Directory]::CreateDirectory((Join-Path $parent '.tmp'))
    }
    $image = docker @CuaContext image inspect cuawright-research:local --format '{{.Id}}'
    Confirm-CuaExit 'Local image lookup (run docker_build.ps1 first)'
    $commit = git -C $CuaRoot rev-parse HEAD
    Confirm-CuaExit 'Source revision'
    $tracked = @(git -C $CuaRoot status --porcelain --untracked-files=no)
    Confirm-CuaExit 'Tracked source status'
    $meta = @{run=$id; image=$image; commit=$commit; trackedChanges=$tracked; startedUtc=[DateTime]::UtcNow.ToString('o')}
    [IO.File]::WriteAllText((Join-Path $paths.logs 'environment.json'), ($meta | ConvertTo-Json), $CuaUtf8)
    Write-Host "Outputs: $($paths.outputs)"
    $paths.Id = $id
    return [pscustomobject]$paths
}

function Invoke-CuaPython {
    param([string]$File, [string]$Packet)
    $runArgs = @('run','--rm','--no-deps','-T','agent','python',"/app/scripts/$File")
    if ($Packet) { $Packet | docker @CuaContext @CuaCompose @runArgs }
    else { docker @CuaContext @CuaCompose @runArgs }
    Confirm-CuaExit $File
}
