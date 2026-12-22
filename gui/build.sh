#!/bin/sh
# Builds ../Nexus-Updater.exe with Mono's C# compiler (Linux / WSL: apt install mono-mcs mono-devel).
# It compiles against the .NET Framework 4.8 reference assemblies (-nostdlib + 4.8-api), not Mono's own
# library: Mono has extra overloads (string.TrimEnd(char)) that Windows' .NET Framework doesn't, and a build
# against Mono's library crashed on Windows with "Method not found" (0.7).
R=/usr/lib/mono/4.8-api
cd "$(dirname "$0")" && mcs -langversion:5 -target:winexe -optimize+ -nostdlib -out:../Nexus-Updater.exe \
  -r:$R/mscorlib.dll -r:$R/System.dll -r:$R/System.Windows.Forms.dll -r:$R/System.Drawing.dll \
  -r:$R/System.Web.Extensions.dll NexusUpdaterGui.cs
