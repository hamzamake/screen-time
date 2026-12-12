param(
    [ValidateSet('stable', 'ptb', 'canary')]
    [string]$Branch = 'stable',
    [switch]$Check,
    [switch]$RefreshInstalled
)

$ErrorActionPreference = 'Stop'

function Get-VencordPatcher([string]$resources) {
    $asar = Get-Item -LiteralPath (Join-Path $resources 'app.asar')
    $loader = if ($asar.PSIsContainer) { Join-Path $asar.FullName 'index.js' } else { $asar.FullName }
    if ((Get-Item -LiteralPath $loader).Length -lt 65536) {
        $code = [IO.File]::ReadAllText($loader)
        if ($code -match 'require\(\s*("(?:[^"\\]|\\.)*patcher\.js")\s*\)') {
            return ConvertFrom-Json -InputObject $Matches[1]
        }
    }
}

function Start-Discord {
    if (Test-Path -LiteralPath $launcher) { Start-Process -FilePath $launcher }
    else { Start-Process -FilePath $updater -ArgumentList '--processStart', "$client.exe" }
}

$restartOnFailure = $false
$mutex = $null
$ownsMutex = $false
try {
    if (!$Check) {
        $mutex = [Threading.Mutex]::new($false, 'Local\ScreenTime.VencordSetup')
        try { $ownsMutex = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsMutex = $true }
        if (!$ownsMutex) { throw 'Another ScreenTime Discord setup is running.' }
    }
    $client = @{ stable = 'Discord'; ptb = 'DiscordPTB'; canary = 'DiscordCanary' }[$Branch]
    $discord = Join-Path $env:LOCALAPPDATA $client
    $launcher = Join-Path $discord "$client.exe"
    $updater = Join-Path $discord 'Update.exe'
    if (!(Test-Path -LiteralPath $launcher) -and !(Test-Path -LiteralPath $updater)) {
        throw "$client was not found in Local AppData."
    }

    $versions = Get-ChildItem -LiteralPath $discord -Directory |
        Where-Object Name -Match '^app-\d+\.\d+\.\d+$' |
        Sort-Object { [version]$_.Name.Substring(4) } -Descending
    $resources = @($versions | ForEach-Object { Join-Path $_.FullName 'resources' }) + (Join-Path $discord 'resources') |
        Where-Object { Test-Path -LiteralPath (Join-Path $_ 'app.asar') } | Select-Object -First 1
    if (!$resources) { throw "Couldn't find $client's application files." }

    $patcher = Get-VencordPatcher $resources
    if ($RefreshInstalled -and !$patcher) { exit 0 }
    if ($patcher) {
        $checkout = Split-Path (Split-Path $patcher -Parent) -Parent
        if (!(Test-Path -LiteralPath (Join-Path $checkout 'scripts\build\build.mjs'))) {
            if ($RefreshInstalled) { exit 0 }
            throw "Discord is linked to a Vencord build without source at $checkout. Its current build needs to be rebuilt from its original source to keep any custom plugins."
        }
    } elseif (Test-Path -LiteralPath (Join-Path $resources '_app.asar')) {
        throw 'Discord has an existing modification whose source could not be identified.'
    } else {
        $checkout = if ($env:VENCORD_DIR) { $env:VENCORD_DIR } else { Join-Path $env:USERPROFILE 'Vencord' }
        if (!(Test-Path -LiteralPath (Join-Path $checkout 'scripts\build\build.mjs'))) {
            throw 'Vencord source is required. Place your Vencord checkout in %USERPROFILE%\Vencord or set VENCORD_DIR to its folder.'
        }
    }

    $plugin = Join-Path $checkout 'src\userplugins\screenTime.desktop'
    $source = Join-Path $PSScriptRoot 'screenTime.desktop'
    $files = @('index.ts', 'native.ts')
    if ($RefreshInstalled) {
        if (@($files | Where-Object { !(Test-Path -LiteralPath (Join-Path $plugin $_) -PathType Leaf) }).Count) { exit 0 }
        $stamp = Join-Path $plugin '.screentime-build'
        $hash = ($files | ForEach-Object { (Get-FileHash -LiteralPath (Join-Path $source $_)).Hash }) -join ':'
        if ((Test-Path -LiteralPath $stamp) -and (Test-Path -LiteralPath $patcher) -and [IO.File]::ReadAllText($stamp) -eq $hash -and
            !@($files | Where-Object { (Get-FileHash -LiteralPath (Join-Path $plugin $_)).Hash -ne (Get-FileHash -LiteralPath (Join-Path $source $_)).Hash }).Count) {
            exit 11
        }
        if (!(Test-Path -LiteralPath (Join-Path $checkout 'node_modules\.bin\esbuild.cmd'))) {
            throw 'Vencord build dependencies are missing. Use Install Discord plugin in Screen Time Settings.'
        }
    }

    $node = (Get-Command node.exe -ErrorAction Stop).Source
    $pnpm = (Get-Command pnpm.cmd -ErrorAction Stop).Source
    $data = if ($env:VENCORD_USER_DATA_DIR) { $env:VENCORD_USER_DATA_DIR }
        elseif ($env:DISCORD_USER_DATA_DIR) { Join-Path (Split-Path $env:DISCORD_USER_DATA_DIR -Parent) 'VencordData' }
        else { Join-Path $env:APPDATA 'Vencord' }
    $settings = Join-Path $data 'settings\settings.json'
    foreach ($name in $files) {
        if (!(Test-Path -LiteralPath (Join-Path $source $name) -PathType Leaf)) { throw "The setup is missing $name." }
    }

    if ($Check) {
        Write-Host "Preflight passed for $client using $checkout"
        exit 0
    }

    Write-Host 'Building the ScreenTime plugin...'
    $backup = @{}
    if ($RefreshInstalled) {
        foreach ($name in $files) {
            $path = Join-Path $plugin $name
            $backup[$path] = [IO.File]::ReadAllBytes($path)
        }
        foreach ($asset in (Get-ChildItem -LiteralPath (Join-Path $checkout 'dist') -File |
            Where-Object Extension -In '.js', '.css', '.map')) {
            $backup[$asset.FullName] = [IO.File]::ReadAllBytes($asset.FullName)
        }
    }

    Push-Location -LiteralPath $checkout
    try {
        New-Item -ItemType Directory -Path $plugin -Force | Out-Null
        foreach ($name in $files) {
            Copy-Item -LiteralPath (Join-Path $source $name) -Destination (Join-Path $plugin $name) -Force
        }
        if (!(Test-Path -LiteralPath 'node_modules\.bin\esbuild.cmd')) {
            & $pnpm install --frozen-lockfile
            if ($LASTEXITCODE -ne 0) { throw 'Vencord dependency installation failed.' }
        }
        $env:npm_config_manage_package_manager_versions = 'false'
        & $pnpm run build --dev
        if ($LASTEXITCODE -ne 0) { throw 'The Vencord build failed.' }
    } catch {
        foreach ($path in $backup.Keys) { [IO.File]::WriteAllBytes($path, $backup[$path]) }
        throw
    } finally { Pop-Location }

    $hash = ($files | ForEach-Object { (Get-FileHash -LiteralPath (Join-Path $source $_)).Hash }) -join ':'
    [IO.File]::WriteAllText((Join-Path $plugin '.screentime-build'), $hash)
    if ($RefreshInstalled) { exit 10 }

    Write-Host "[2/3] Enabling ScreenTime in $client..."
    $prefix = $discord.TrimEnd('\') + '\'
    $running = Get-Process -Name $client -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) }
    $restartOnFailure = [bool]$running
    foreach ($process in $running) {
        Stop-Process -InputObject $process -Force -ErrorAction SilentlyContinue
        if (!$process.WaitForExit(5000)) { throw "Quit $client from the tray, then run this setup again." }
    }

    & $node (Join-Path $PSScriptRoot 'Enable-ScreenTime.cjs') $settings
    if ($LASTEXITCODE -ne 0) { throw 'Could not enable ScreenTime in Vencord settings.' }

    if (!$patcher) {
        $originalData = $env:VENCORD_USER_DATA_DIR
        $originalDev = $env:VENCORD_DEV_INSTALL
        try {
            $env:VENCORD_USER_DATA_DIR = $checkout
            $env:VENCORD_DEV_INSTALL = '1'
            $injector = Join-Path $checkout 'dist\Installer\VencordInstallerCli.exe'
            if (Test-Path -LiteralPath $injector) {
                & $injector -install -branch $Branch
            } else {
                & $node (Join-Path $checkout 'scripts\runInstaller.mjs') -- -install -branch $Branch
            }
        } finally {
            $env:VENCORD_USER_DATA_DIR = $originalData
            $env:VENCORD_DEV_INSTALL = $originalDev
        }
        if (!(Get-VencordPatcher $resources)) { throw 'Vencord could not be linked to Discord.' }
    }

    Write-Host "[3/3] Opening $client..."
    Start-Discord
    $restartOnFailure = $false
    Write-Host 'ScreenTime is enabled. Open the Discord section of the Screen Time dashboard.'
    exit 0
} catch {
    $message = $_.Exception.Message
    if ($restartOnFailure) {
        try { Start-Discord } catch { Write-Host "Open $client again from the Start menu." }
    }
    Write-Host ""
    Write-Host "Setup stopped. $message" -ForegroundColor Red
    exit 1
} finally {
    if ($ownsMutex) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}
