#!/bin/sh
# Builds the Windows helper (service + tray) as self-contained win-x64 executables,
# on a Mac or anywhere with the .NET 10 SDK. Output: WindowsHelper/publish/OhmHelper/
# Copy that folder to the PC and run install.ps1 as administrator.
set -eu
cd "$(dirname "$0")/.."
OUT=publish/OhmHelper
rm -rf "$OUT"
for project in OhmHelper.Service OhmHelper.Tray; do
  dotnet publish "src/$project" -c Release -r win-x64 --self-contained \
    -p:PublishSingleFile=true -p:EnableWindowsTargeting=true \
    -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=none -o "$OUT"
done
cp scripts/install.ps1 scripts/uninstall.ps1 "$OUT/"
echo "Published to $(pwd)/$OUT"
