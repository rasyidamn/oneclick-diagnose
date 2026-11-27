@echo off
REM ==========================================================================
REM  Launcher ITDiag (versi GUI) - cukup double-click file ini.
REM
REM  start ""                : jalankan PowerShell lalu langsung tutup jendela cmd ini.
REM  -NoProfile              : tidak memuat profil PowerShell user (lebih cepat,
REM                            hasil konsisten di semua PC).
REM  -ExecutionPolicy Bypass : HANYA berlaku untuk proses itu, tidak mengubah
REM                            setting PC, dan tidak butuh admin.
REM  -STA                    : mode thread yang dibutuhkan jendela WinForms.
REM  -WindowStyle Hidden     : sembunyikan jendela konsol hitam; yang tampil hanya GUI.
REM  %~dp0                   : folder tempat file .cmd ini berada.
REM ==========================================================================
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0ITDiag-GUI.ps1" %*
