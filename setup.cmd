@echo off
rem Launch the VRChat Avatar (Unity) graphical setup wizard.
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0installer\setup-gui.ps1" %*
