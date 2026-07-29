@echo off
setlocal enableextensions enabledelayedexpansion

set "SCRIPT=%~dp0wow-test.ps1"
set "JSON_FILE="
set "USE_STDIN=0"
set "SERVER="
set "CLIENT="
set "CLEANUP="
set "COMMAND="

:parse
if "%~1"=="" goto done
if /I "%~1"=="run" (
  set "COMMAND=run"
  shift
  goto parse
)
if /I "%~1"=="--json-file" (
  set "JSON_FILE=%~2"
  shift
  shift
  goto parse
)
if /I "%~1"=="--stdin" (
  set "USE_STDIN=1"
  shift
  goto parse
)
if /I "%~1"=="--server" (
  set "SERVER=%~2"
  shift
  shift
  goto parse
)
if /I "%~1"=="--client" (
  set "CLIENT=%~2"
  shift
  shift
  goto parse
)
if /I "%~1"=="--cleanup" (
  set "CLEANUP=%~2"
  shift
  shift
  goto parse
)

echo wow-test: unknown argument %~1
exit /b 2

:done
if "%COMMAND%"=="" set "COMMAND=run"

set "ARGS=%COMMAND%"
if not "%JSON_FILE%"=="" set "ARGS=%ARGS% -JsonFile "%JSON_FILE%""
if "%USE_STDIN%"=="1" set "ARGS=%ARGS% -Stdin"
if not "%SERVER%"=="" set "ARGS=%ARGS% -Server "%SERVER%""
if not "%CLIENT%"=="" set "ARGS=%ARGS% -Client "%CLIENT%""
if not "%CLEANUP%"=="" set "ARGS=%ARGS% -Cleanup "%CLEANUP%""

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %ARGS%
exit /b %errorlevel%
