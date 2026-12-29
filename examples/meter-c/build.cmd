@echo off
setlocal
cd /d "%~dp0"
where cl >nul 2>nul
if errorlevel 1 (
  echo Open an x64 Native Tools Command Prompt for Visual Studio 2022 and run build.cmd.
  exit /b 1
)
if not exist build mkdir build
pushd build
cl /nologo /std:c11 /utf-8 /O2 /W4 /MT /D_WIN32_WINNT=0x0A00 /Fe:MeterSim.exe ..\main.c ..\meter.c ..\windows\ble_windows.c /link runtimeobject.lib ole32.lib
if errorlevel 1 exit /b 1
cl /nologo /std:c11 /utf-8 /O2 /W4 /MT /Fe:test-meter.exe ..\tests\test_meter.c ..\meter.c
if errorlevel 1 exit /b 1
test-meter.exe
if errorlevel 1 exit /b 1
MeterSim.exe --offline --count 1
if errorlevel 1 exit /b 1
popd
echo Built build\MeterSim.exe
endlocal
