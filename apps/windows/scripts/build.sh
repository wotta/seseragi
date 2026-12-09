#!/usr/bin/env bash
# Builds Seseragi for Windows from Linux or WSL into apps/windows/dist/Seseragi.
#   scripts/build.sh                  build only
#   scripts/build.sh --install        from WSL: also install it on this PC (runs install.ps1 in Windows)
#   scripts/build.sh --self-contained bundle the .NET runtime
#   scripts/build.sh --zip            also make dist/Seseragi-windows-x64.zip
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/dist/Seseragi"
install=false; zip=false; contained=false
for argument in "$@"; do
    case "$argument" in
        --install) install=true ;;
        --zip) zip=true ;;
        --self-contained) contained=true ;;
        *) echo "Unknown option: $argument" >&2; exit 2 ;;
    esac
done
dotnet=$(command -v dotnet || echo "$HOME/.dotnet/dotnet")

rm -rf "$out"
"$dotnet" publish "$root/src/Seseragi" -c Release -r win-x64 --self-contained "$contained" -o "$out" --nologo
"$dotnet" publish "$root/src/Seseragi.Cli" -c Release -r win-x64 --self-contained "$contained" -o "$out/bin" --nologo
cp "$root/scripts/install.ps1" "$out/"
find "$out" -name '*.pdb' -delete
echo "Built $out"

if $zip; then
    rm -f "$root/dist/Seseragi-windows-x64.zip"
    if command -v zip >/dev/null; then
        (cd "$root/dist" && zip -qr Seseragi-windows-x64.zip Seseragi)
    else
        (cd "$root/dist" && python3 -m zipfile -c Seseragi-windows-x64.zip Seseragi)
    fi
    echo "Packed $root/dist/Seseragi-windows-x64.zip"
fi

if $install; then
    command -v powershell.exe >/dev/null || { echo "--install needs WSL with Windows interop." >&2; exit 1; }
    # PowerShell can't run from a \\wsl$ path reliably: stage the build on the Windows side first.
    staging="$(wslpath "$(cmd.exe /c 'echo %TEMP%' 2>/dev/null | tr -d '\r')")/seseragi-install"
    rm -rf "$staging" && cp -r "$out" "$staging"
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$staging/install.ps1")"
fi
