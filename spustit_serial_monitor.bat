@echo off
chcp 65001 >nul
title Air Monitor - Sériový monitor & můstek COM3
color 0b
echo ================================================================================
echo   AIR MONITOR - SÉRIOVÝ MONITOR A LOKÁLNÍ MŮSTEK PRO COM3
echo ================================================================================
echo   - Čte fyzický senzor na portu COM3 (115200 Bd)
echo   - Zobrazuje všechny výpisy z desky v reálném čase přímo zde v okně
echo   - Můžete sem přímo psát příkazy (např. 'c' pro kalibraci a stisknout Enter)
echo   - Webový Sériový monitor je dostupný na: http://localhost:8080/terminal
echo   - Flutter aplikace přijímá živá data na:  http://localhost:8080/data
echo ================================================================================
echo.
cd /d "%~dp0"
py -u serial_bridge.py COM3
pause
