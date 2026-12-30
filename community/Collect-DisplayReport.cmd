@echo off
setlocal
set "HERE=%~dp0"

rem Try python on PATH first
where python >nul 2>nul
if %errorlevel%==0 (
    python "%HERE%collect_display_report.py"
    goto :done
)

rem Fallback to Python auto-installed by upstream installer
if exist "C:\ProgramData\cmp-display\python-path.txt" (
    for /f "usebackq delims=" %%P in ("C:\ProgramData\cmp-display\python-path.txt") do (
        if exist "%%P" (
            "%%P" "%HERE%collect_display_report.py"
            goto :done
        )
    )
)
if exist "C:\ProgramData\cmp-display\python\python.exe" (
    "C:\ProgramData\cmp-display\python\python.exe" "%HERE%collect_display_report.py"
    goto :done
)

echo Python 3 was not found. Please install Python 3 or run after upstream setup has auto-installed it.
:done
echo.
pause
