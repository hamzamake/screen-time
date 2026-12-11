@echo off
setlocal EnableExtensions DisableDelayedExpansion
title Install Screen Time for Discord

set "ST_VENCORD=%USERPROFILE%\Vencord"
if defined VENCORD_DIR set "ST_VENCORD=%VENCORD_DIR%"
set "ST_ASSETS=%~dp0"
set "ST_TEMP="

where node.exe >nul 2>&1
if errorlevel 1 (set "ST_ERROR=Node.js is required to build Vencord." & goto failed)
where pnpm.cmd >nul 2>&1
if errorlevel 1 (set "ST_ERROR=pnpm is required to build Vencord." & goto failed)
if not exist "%ST_VENCORD%\scripts\build\build.mjs" (
    set "ST_ERROR=Vencord source was not found. Set VENCORD_DIR if your source is in a different folder."
    goto failed
)
if not exist "%ST_ASSETS%ScreenTime-Discord-Setup.exe" call :unpack
if errorlevel 1 goto failed
if not exist "%ST_ASSETS%ScreenTime-Discord-Setup.exe" (set "ST_ERROR=The Screen Time installer is missing." & goto failed)
if not exist "%ST_ASSETS%screenTime.desktop\index.ts" (set "ST_ERROR=The Screen Time plugin is missing." & goto failed)
if not exist "%ST_ASSETS%screenTime.desktop\native.ts" (set "ST_ERROR=The Screen Time plugin's native file is missing." & goto failed)
if not exist "%LOCALAPPDATA%\Discord\Discord.exe" if not exist "%LOCALAPPDATA%\Discord\Update.exe" (
    set "ST_ERROR=Discord Stable was not found under Local AppData."
    goto failed
)

if /i "%~1"=="--check" (
    call :isInjected
    if errorlevel 1 (echo Preflight passed. Vencord injection would be needed.) else echo Preflight passed. Discord already points to this Vencord checkout.
    call :clean
    exit /b 0
)

echo [1/4] Copying the Screen Time plugin...
set "ST_PLUGIN=%ST_VENCORD%\src\userplugins\screenTime.desktop"
if not exist "%ST_PLUGIN%\" mkdir "%ST_PLUGIN%"
copy /y "%ST_ASSETS%screenTime.desktop\native.ts" "%ST_PLUGIN%\native.ts" >nul
if errorlevel 1 (set "ST_ERROR=Could not copy the plugin's native file." & goto failed)
node -e "const fs=require('node:fs'),p=require('node:path'),e=process.env;const s=fs.readFileSync(p.join(e.ST_ASSETS,'screenTime.desktop','index.ts'),'utf8');const changed=s.replace(/name: .ScreenTime.,/,m=>m+'\n    enabledByDefault: true,');if(changed===s)throw Error('Unexpected Screen Time plugin format');fs.writeFileSync(p.join(e.ST_PLUGIN,'index.ts'),changed)"
if errorlevel 1 (set "ST_ERROR=Could not prepare the Screen Time plugin." & goto failed)

echo [2/4] Building Vencord...
pushd "%ST_VENCORD%"
if errorlevel 1 (set "ST_ERROR=Could not open the Vencord source folder." & goto failed)
call :build
set "ST_RESULT=%ERRORLEVEL%"
popd
if not "%ST_RESULT%"=="0" (set "ST_ERROR=The Vencord build failed. Check the build output above." & goto failed)

echo [3/4] Installing the Screen Time update...
start "" /wait "%ST_ASSETS%ScreenTime-Discord-Setup.exe" --update
if errorlevel 1 (set "ST_ERROR=The Screen Time installer failed." & goto failed)

echo [4/4] Restarting Discord...
powershell.exe -NoProfile -Command "$root=[IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Discord')).TrimEnd('\') + '\'; $running=Get-Process -Name Discord -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root,[StringComparison]::OrdinalIgnoreCase) }; foreach ($process in $running) { Stop-Process -InputObject $process -Force -ErrorAction SilentlyContinue; if (-not $process.WaitForExit(5000)) { exit 1 } }; exit 0"
if errorlevel 1 (set "ST_ERROR=Discord could not be closed. Quit it from the tray, then run setup again." & goto failed)
call :isInjected
if errorlevel 1 call :inject
if errorlevel 1 (set "ST_ERROR=Vencord could not be linked to Discord. Check the installer output above." & goto failed)
if exist "%LOCALAPPDATA%\Discord\Discord.exe" (
    start "" "%LOCALAPPDATA%\Discord\Discord.exe"
) else (
    start "" "%LOCALAPPDATA%\Discord\Update.exe" --processStart Discord.exe
)
if errorlevel 1 (set "ST_ERROR=Setup finished, but Discord could not be opened. Open Discord from the Start menu." & goto failed)

echo.
echo Setup finished. Open the Discord section in the Screen Time dashboard.
echo If you previously turned the ScreenTime plugin off, turn it back on under Vencord ^> Plugins.
call :clean
pause
exit /b 0

:build
if not exist "node_modules\.bin\esbuild.cmd" (
    call pnpm.cmd install --frozen-lockfile
    if errorlevel 1 exit /b 1
)
set "npm_config_manage_package_manager_versions=false"
call pnpm.cmd run build --dev
exit /b %ERRORLEVEL%

:isInjected
node -e "const fs=require('node:fs'),p=require('node:path'),e=process.env;const root=p.join(e.LOCALAPPDATA,'Discord');const folder=fs.readdirSync(root).filter(n=>/^app-\d+\.\d+\.\d+$/.test(n)).sort((a,b)=>b.localeCompare(a,undefined,{numeric:true}))[0];if(!folder)process.exit(1);const asar=p.join(root,folder,'resources','app.asar');try{const stat=fs.statSync(asar);const code=stat.isDirectory()?fs.readFileSync(p.join(asar,'index.js'),'utf8'):stat.size<65536?fs.readFileSync(asar,'utf8'):'';process.exit(code.toLowerCase().includes(JSON.stringify(p.join(e.ST_VENCORD,'dist','patcher.js')).slice(1,-1).toLowerCase())?0:1)}catch{process.exit(1)}"
exit /b %ERRORLEVEL%

:inject
setlocal
set "VENCORD_USER_DATA_DIR=%ST_VENCORD%"
set "VENCORD_DEV_INSTALL=1"
if exist "%ST_VENCORD%\dist\Installer\VencordInstallerCli.exe" (
    "%ST_VENCORD%\dist\Installer\VencordInstallerCli.exe" -install -branch stable
) else (
    node "%ST_VENCORD%\scripts\runInstaller.mjs" -- -install -branch stable
)
endlocal
call :isInjected
exit /b %ERRORLEVEL%

:unpack
if not exist "%~dp0ScreenTime-Discord.zip" (
    set "ST_ERROR=Extract the full setup ZIP, or put ScreenTime-Discord.zip beside this batch file."
    exit /b 1
)
set "ST_ZIP=%~dp0ScreenTime-Discord.zip"
for /f "usebackq delims=" %%A in (
    `powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; $target=Join-Path ([IO.Path]::GetTempPath()) ('ScreenTime-Discord-' + [guid]::NewGuid().ToString('N')); Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($env:ST_ZIP,$target); Write-Output $target"`
) do set "ST_TEMP=%%A"
if not defined ST_TEMP (set "ST_ERROR=Could not extract ScreenTime-Discord.zip." & exit /b 1)
set "ST_ASSETS=%ST_TEMP%\"
exit /b 0

:clean
if not defined ST_TEMP exit /b 0
powershell.exe -NoProfile -Command "$target=[IO.Path]::GetFullPath($env:ST_TEMP); $root=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\'); if ([IO.Path]::GetDirectoryName($target) -eq $root -and [IO.Path]::GetFileName($target) -match '^ScreenTime-Discord-[a-f0-9]{32}$') { Remove-Item -LiteralPath $target -Recurse -Force }"
exit /b 0

:failed
echo.
echo Setup stopped. %ST_ERROR%
call :clean
if /i not "%~1"=="--check" pause
exit /b 1
