@echo off
cd /d "%~dp0"
if exist agente_impresion.pid for /f %%p in (agente_impresion.pid) do taskkill /f /pid %%p >nul 2>nul
del agente_impresion.pid 2>nul
del "%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\Ludipek agente impresion.bat" 2>nul
echo Agente detenido y quitado del inicio de Windows.
pause
