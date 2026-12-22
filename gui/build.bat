@echo off
rem Builds Nexus-Updater.exe (next to Nexus-Updater.ps1) from NexusUpdaterGui.cs, with the C# compiler
rem that comes with Windows (.NET Framework 4). Nothing to install.
setlocal
set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if not exist "%CSC%" goto nocsc
"%CSC%" /nologo /target:winexe /optimize+ /out:"%~dp0..\Nexus-Updater.exe" /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Web.Extensions.dll "%~dp0NexusUpdaterGui.cs"
if errorlevel 1 goto failed
echo Built Nexus-Updater.exe
pause
exit /b 0
:nocsc
echo Can't find csc.exe: .NET Framework 4 isn't installed. Windows 10 and 11 have it.
pause
exit /b 1
:failed
echo Build failed, see the messages above.
pause
exit /b 1
