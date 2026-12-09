#!/usr/bin/env bash
# Builds Seseragi for Windows from Linux or WSL into apps/windows/dist/Seseragi.
#   scripts/build.sh                  build only
#   scripts/build.sh --install        from WSL: also install it on this PC (runs install.ps1 in Windows)
#   scripts/build.sh --self-contained bundle the .NET runtime
#   scripts/build.sh --zip            also make dist/Seseragi-<version>-windows-x64.zip
#   scripts/build.sh --installer      also make dist/Seseragi-Setup-<version>.exe (needs makensis:
#                                     apt install nsis); implies --self-contained
#   scripts/build.sh --version 0.3.0  stamp a version (default: Directory.Build.props)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/dist/Seseragi"
install=false; zip=false; contained=false; installer=false
version="$(sed -n 's:.*<Version>\(.*\)</Version>.*:\1:p' "$root/Directory.Build.props")"
while (($#)); do
    case "$1" in
        --install) install=true ;;
        --zip) zip=true ;;
        --self-contained) contained=true ;;
        --installer) installer=true; contained=true ;;
        --version) version="$2"; shift ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done
dotnet=$(command -v dotnet || echo "$HOME/.dotnet/dotnet")
common=(-c Release -r win-x64 --self-contained "$contained" "-p:Version=$version" --nologo)

# All of dist: Jenkins reuses its workspace, and a setup or zip left from an earlier build would be
# archived (and released) along with the new ones.
rm -rf "$root/dist"
# Both programs go in one folder, so a bundled runtime is shared rather than shipped twice.
"$dotnet" publish "$root/src/Seseragi" "${common[@]}" -o "$out"
"$dotnet" publish "$root/src/Seseragi.Cli" "${common[@]}" -o "$out"
mkdir -p "$out/bin"
cp "$root/src/Seseragi.Cli/launchers/"* "$out/bin/"
cp "$root/scripts/install.ps1" "$out/"
find "$out" -name '*.pdb' -delete
echo "Built $out ($version)"

if $zip; then
    archive="Seseragi-$version-windows-x64.zip"
    rm -f "$root/dist/$archive"
    if command -v zip >/dev/null; then
        (cd "$root/dist" && zip -qr "$archive" Seseragi)
    else
        (cd "$root/dist" && python3 -m zipfile -c "$archive" Seseragi)
    fi
    echo "Packed $root/dist/$archive"
fi

if $installer; then
    command -v makensis >/dev/null || { echo "--installer needs makensis: apt install nsis" >&2; exit 1; }
    # Windows' version fields only take numbers: 0.3.0-dev.5 is 0.3.0 there.
    makensis -V2 -DVERSION="$version" -DNUMERIC_VERSION="${version%%[-+]*}" \
        -DSOURCE_DIR="$out" -DOUT_FILE="$root/dist/Seseragi-Setup-$version.exe" "$root/installer/Seseragi.nsi"
    echo "Built $root/dist/Seseragi-Setup-$version.exe"
fi

if $install; then
    command -v powershell.exe >/dev/null || { echo "--install needs WSL with Windows interop." >&2; exit 1; }
    # PowerShell can't run from a \\wsl$ path reliably: stage the build on the Windows side first.
    staging="$(wslpath "$(cmd.exe /c 'echo %TEMP%' 2>/dev/null | tr -d '\r')")/seseragi-install"
    rm -rf "$staging" && cp -r "$out" "$staging"
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$staging/install.ps1")"
fi
