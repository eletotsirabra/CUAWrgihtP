[CmdletBinding()]
param([switch]$IgnoreWindowsProxy)
. (Join-Path $PSScriptRoot 'common.ps1')
Invoke-CuaSession {
    Test-CuaCompose
    Assert-CuaVmm
    if ($env:BUILDX_BUILDER -or $env:BUILDKIT_HOST) { throw 'Use a clean session with the default local BuildKit builder.' }
    $builder = docker @CuaContext buildx inspect
    Confirm-CuaExit 'Buildx inspection'
    if (-not ($builder -match '^Driver:\s+docker\s*$') -or -not ($builder -match '^Endpoint:\s+desktop-linux\s*$')) {
        throw 'Use the integrated desktop-linux builder.'
    }
    # Buildx authenticates to the registry from Windows, outside the VM proxy.
    $saved = @($env:HTTP_PROXY, $env:HTTPS_PROXY, $env:NO_PROXY)
    try {
        if (-not ($IgnoreWindowsProxy -or $env:HTTPS_PROXY -or $env:HTTP_PROXY)) {
            $pref = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
            if ($pref.ProxyEnable -eq 1 -and $pref.ProxyServer -match '^(?:http://)?(127\.0\.0\.1|localhost):(\d+)$') {
                $env:HTTP_PROXY = $env:HTTPS_PROXY = 'http://' + $Matches[1] + ':' + $Matches[2]
                $env:NO_PROXY = "127.0.0.1,localhost,host.docker.internal,.docker.internal,$env:NO_PROXY"
                Write-Host 'Using the enabled Windows loopback proxy for this build only.'
            }
        }
        docker @CuaContext @CuaCompose build agent
        Confirm-CuaExit 'Image build'
    } finally {
        $env:HTTP_PROXY = $saved[0]
        $env:HTTPS_PROXY = $saved[1]
        $env:NO_PROXY = $saved[2]
    }
    docker @CuaContext image inspect cuawright-research:local --format '{{.Id}} {{.Size}}'
    Confirm-CuaExit 'Image inspection'
}
