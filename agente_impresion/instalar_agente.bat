@echo off
setlocal
cd /d "%~dp0"
title LUDIPEK WMS - Instalar agente de impresion
echo.
echo  LUDIPEK WMS - Agente de impresion directa a Zebra
echo  -------------------------------------------------
where pyw >nul 2>nul && (set PYW=pyw& set PY=py) || (
  where pythonw >nul 2>nul && (set PYW=pythonw& set PY=python) || (
    echo  No se encontro Python. Instalelo desde https://www.python.org/downloads/
    echo  ^(marque "Add python.exe to PATH"^) y vuelva a ejecutar este archivo.
    pause & exit /b 1))
if not exist config.ini (
  copy config.ejemplo.ini config.ini >nul
  echo  Se creo config.ini. Completelo ^(url, anon_key, token, nombre_usb^) y vuelva a ejecutar.
  notepad config.ini
  pause & exit /b 0)
echo  1/3 Probando la impresora...
%PY% agente_impresion.py --prueba || (echo  Revise [impresora] en config.ini & pause & exit /b 1)
echo  2/3 Probando la conexion con el WMS...
%PY% agente_impresion.py --una-vez || (echo  Revise [supabase] y [estacion] en config.ini & pause & exit /b 1)
echo  3/3 Dejando el agente al inicio de Windows...
set STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup
(echo @echo off
 echo cd /d "%~dp0"
 echo start "" %PYW% "%~dp0agente_impresion.py") > "%STARTUP%\Ludipek agente impresion.bat"
start "" %PYW% "%~dp0agente_impresion.py"
echo.
echo  Listo. El agente quedo corriendo y se inicia solo con Windows.
echo  Registro: %~dp0agente_impresion.log
pause
