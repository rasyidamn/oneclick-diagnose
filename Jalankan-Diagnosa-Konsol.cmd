@echo off
REM ==========================================================================
REM  Launcher ITDiag versi KONSOL (teks). Berguna untuk IT, mis.:
REM    Jalankan-Diagnosa-Konsol.cmd -ListFixes
REM    Jalankan-Diagnosa-Konsol.cmd -Fix FlushDns
REM    Jalankan-Diagnosa-Konsol.cmd -Only Network,Connectivity
REM  -ExecutionPolicy Bypass hanya berlaku untuk proses ini dan tidak butuh admin.
REM ==========================================================================
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0ITDiag.ps1" %*
