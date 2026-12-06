@echo off
setlocal
set "ENGINE=%ZEUS_ENGINE_DIR%"
if not defined ENGINE set "ENGINE=%~dp0..\AsistenteIA - copia\ZEUS-LLM"
if not exist "%ENGINE%\.venv-qlora\Scripts\python.exe" set "ENGINE=%~dp0..\ZEUS-LLM"
set "KEYS=%~dp0private\engine.keys"
if exist "%KEYS%" (
 "%ENGINE%\.venv-qlora\Scripts\python.exe" -u "%~dp0backend\local.py" --engine "%ENGINE%" --keys "%KEYS%"
) else (
 "%ENGINE%\.venv-qlora\Scripts\python.exe" -u "%~dp0backend\local.py" --engine "%ENGINE%"
)
pause
