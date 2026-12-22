#!/bin/sh
# Builds ../Nexus-Updater.exe with Mono's C# compiler (Linux / WSL: apt install mono-mcs mono-devel).
# The result is a normal .NET Framework 4 program for Windows.
cd "$(dirname "$0")" && mcs -langversion:5 -target:winexe -optimize+ -out:../Nexus-Updater.exe \
  -r:System.Windows.Forms.dll -r:System.Drawing.dll -r:System.Web.Extensions.dll NexusUpdaterGui.cs
