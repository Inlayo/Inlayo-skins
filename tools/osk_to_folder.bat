
@echo off
chcp 65001 > nul
setlocal

echo ================================
echo       OSK Batch Extractor
echo ================================
echo.

for /r "%~dp0" %%F in (*.osk) do (
    echo Extracting: %%~nxF

    set "FILE=%%~fF"
    set "DEST=%%~dpF%%~nF"
    set "TEMP=%%~dpF%%~nF_temp.zip"

    powershell -NoProfile -ExecutionPolicy Bypass -Command ^
    "$src = '%%~fF'; $tmp = '%%~dpF%%~nF_temp.zip'; $dest = '%%~dpF%%~nF'; Copy-Item -LiteralPath $src -Destination $tmp -Force; try { Expand-Archive -LiteralPath $tmp -DestinationPath $dest -Force; Write-Host '[OK]' } catch { Write-Host '[ERROR]' $_.Exception.Message } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }"

    echo.
)

echo ================================
echo         ALL COMPLETED
echo ================================
pause
