#!/usr/bin/env bash
# install-dxo-photolab.sh — installs DxO PhotoLab under Wine on Ubuntu or Linux Mint, from scratch.
#
# Upstream tested: Ubuntu 26.04, NVIDIA RTX 5070 Ti, Wine Staging 11.19, PhotoLab 9.13.1.
# This fork tested: Linux Mint 27, RTX 4060 Laptop GPU (hybrid with AMD), PhotoLab 10.4.
# README.md explains every step.
#
# AMD tested: Kubuntu 26.04, Radeon RX 9070 XT next to a Ryzen's integrated GPU, PhotoLab 10.4.
# The script resumes where it stopped: each finished step is marked in
# <prefix>/.dxo-install/. Use --redo to run steps again.
set -euo pipefail

# ---------------------------------------------------------------- versions
SCRIPT_VERSION="1.1.0"
default_lang() {  # PhotoLab UI language from the desktop locale; anything else -> en-US
    case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in
        de*) echo de-DE ;; fr*) echo fr-FR ;; es*) echo es-ES ;;
        it*) echo it-IT ;; ja*) echo ja-JP ;; *)  echo en-US ;;
    esac
}
WINE_VERSION="${WINE_VERSION:-11.19}"   # dxcore patch validated against WineHQ's 11.19 build
VKD3D_VERSION="${VKD3D_VERSION:-3.0.1}"
DXVK_VERSION="${DXVK_VERSION:-3.1.1}"
WINETRICKS_VERSION="${WINETRICKS_VERSION:-20250102}"
FONTTOOLS_VERSION="4.55.3"
CECIL_VERSION="0.11.6"
DXO_LANG="${DXO_LANG:-$(default_lang)}"
DXO_DPI="${DXO_DPI:-}"                  # interface DPI (96 = 100 %, 144 = 150 %); unset: unchanged
DXO_UI_GPU="${DXO_UI_GPU:-auto}"        # interface drawn on the GPU: 1, 0, auto (AMD only)

# ---------------------------------------------------------------- options
PREFIX="$HOME/.wine-dxo"
SETUP=""
DO_SYSTEM=1
DO_LAUNCHER=1
USE_SYSTEM_WINE=0
REDO=""
WORK="${XDG_CACHE_HOME:-$HOME/.cache}/dxo-photolab-install"
LIBDIR="$HOME/.local/share/dxo-photolab"
WINE_DIR=""

STEPS=(prefix dotnet48 vcrun2022 winetricks-misc photolab webview2 dxvk-vkd3d gpu-dxcore winml ui
       gpu-ui tahoma multimon patch-bootstrap patch-codepack patch-dpi patch-mscms user-settings launcher)

usage() {
    cat <<EOF
install-dxo-photolab.sh $SCRIPT_VERSION

Usage: $0 [options]

  --setup FILE      PhotoLab installer DxO_PhotoLab*_Setup.exe (default: searched in the
                    current folder and the Downloads folder)
  --prefix DIR      Wine prefix to create (default: $PREFIX)
  --system-wine     use the system's Wine (pinned WineHQ Staging $WINE_VERSION) instead of a
                    private copy of it
  --wine-dir DIR    where the private Wine goes (default: $LIBDIR/wine-$WINE_VERSION)
  --skip-system     don't touch the system (no sudo: WineHQ repository, packages and tools
                    must already be installed)
  --no-launcher     don't create ~/.local/bin/dxo-photolab or the menu entry
  --redo STEPS      run finished steps again, separated by commas
                    (${STEPS[*]})
  -h, --help        this help
  --version         show the script version

Variables: WINE_VERSION ($WINE_VERSION), VKD3D_VERSION ($VKD3D_VERSION),
           DXVK_VERSION ($DXVK_VERSION), DXO_LANG ($DXO_LANG),
           DXO_DPI (${DXO_DPI:-unset}: interface DPI, e.g. 144 for 150 %),
           DXO_UI_GPU ($DXO_UI_GPU: draw the interface on the GPU, 1, 0 or auto = AMD only)
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --setup) SETUP="$(realpath "$2")"; shift 2 ;;
        --prefix) PREFIX="$(realpath -m "$2")"; shift 2 ;;
        --system-wine) USE_SYSTEM_WINE=1; shift ;;
        --wine-dir) WINE_DIR="$(realpath -m "$2")"; shift 2 ;;
        --skip-system) DO_SYSTEM=0; shift ;;
        --no-launcher) DO_LAUNCHER=0; shift ;;
        --redo) REDO="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        --version) echo "install-dxo-photolab.sh $SCRIPT_VERSION"; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
    esac
done
[[ -n "$WINE_DIR" ]] || WINE_DIR="$LIBDIR/wine-$WINE_VERSION"

# ---------------------------------------------------------------- helpers
mkdir -p "$WORK" "$LIBDIR"
LOG="$WORK/install.log"
exec > >(tee -a "$LOG") 2>&1

# messages go to stderr: stdout returns values through $(...)
log()  { printf '\033[1;34m[dxo]\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m[dxo] WARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[dxo] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

export WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all
# Wine must not create its own menu entry for PhotoLab: it would bypass the launcher
export WINEDLLOVERRIDES="winemenubuilder.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}"
MARK="$PREFIX/.dxo-install"

winpath() { winepath -w "$1" 2>/dev/null; }
wreg()    { wine reg add "$@" /f >/dev/null 2>&1; }
# wait for Wine processes to end; after 20 min (a service left running) stop them
wwait()   { timeout 1200 wineserver -w || { log "Wine processes still running: stopping them"; wineserver -k || true; }; }

fetch() {  # fetch URL FILE — downloads once (cached in $WORK)
    local url=$1 out=$2
    [[ -s "$out" ]] && return 0
    log "  downloading $(basename "$out")"
    mkdir -p "$(dirname "$out")"
    curl -fL --retry 3 -o "$out.part" "$url"
    mv "$out.part" "$out"
}

run_step() {
    local name=$1; shift
    if [[ -f "$MARK/$name.done" ]]; then
        log "✓ $name (already done)"
        return 0
    fi
    log "▶ $name"
    "$@"
    mkdir -p "$MARK"
    touch "$MARK/$name.done"
}

appdir() {
    local d
    d=$(ls -d "$PREFIX/drive_c/Program Files/DxO/DxO PhotoLab "* 2>/dev/null | head -1)
    [[ -n "$d" ]] || die "PhotoLab is not installed in $PREFIX"
    printf '%s\n' "$d"
}

photolab_version() {  # ProductVersion of DxO.PhotoLab.exe, e.g. 10.1.0.123
    python3 -I - "$(appdir)/DxO.PhotoLab.exe" <<'PY'
import re, sys
data = open(sys.argv[1], "rb").read()
m = re.search("ProductVersion\0".encode("utf-16-le") + rb"(?:\0\0)*((?:[^\0]\0)+)", data)
print(m.group(1).decode("utf-16-le").split("+")[0] if m else "unknown")
PY
}

ubuntu_codename() {
    # Linux Mint: VERSION_CODENAME is Mint's own name (e.g. adrien); WineHQ needs Ubuntu's (resolute)
    # shellcheck disable=SC1091
    ( . /etc/os-release; printf '%s\n' "${UBUNTU_CODENAME:-$VERSION_CODENAME}" )
}

winehq_installed() {  # true if any WineHQ Wine package is installed (provides Wine's library dependencies)
    grep -q '^install ok installed' <<< "$(dpkg-query -W -f='${Status} ${Package}\n' \
        wine-stable wine-staging wine-devel 2>/dev/null || true)"
}

amd_gpu() {  # "vendor:device MiB" of the AMD card with the most video memory (dedicated before integrated)
    local dev id best="" max=0 mem
    for dev in "${DXO_SYSFS:-/sys/class/drm}"/card[0-9]*/device; do
        [[ -r "$dev/vendor" && -r "$dev/device" && -r "$dev/mem_info_vram_total" ]] || continue
        [[ "$(<"$dev/vendor")" == 0x1002 ]] || continue
        mem=$(( $(<"$dev/mem_info_vram_total") / 1048576 ))
        id=$(<"$dev/device")
        if (( mem > max )); then max=$mem; best="1002:${id#0x}"; fi
    done
    [[ -n "$best" ]] && printf '%s %s\n' "$best" "$max"
}

amd_icd() {  # 64-bit manifest of Mesa's AMD Vulkan driver (its name depends on the Mesa packaging)
    local f
    for f in "${DXO_ICD_DIR:-/usr/share/vulkan/icd.d}"/radeon_icd{,.x86_64}.json; do
        [[ -f "$f" ]] && { printf '%s\n' "$f"; return 0; }
    done
    return 1
}

# ---------------------------------------------------------------- steps

step_system() {
    local codename v
    codename=$(ubuntu_codename)
    v="${WINE_VERSION}~${codename}-1"
    log "▶ system (sudo): WineHQ repository, winbind and tools (Ubuntu base: $codename)"
    sudo -v
    # apt-get with no terminal: input from /dev/null means sudo allocates no pseudo-terminal, and
    # apt can't get stopped by job control (SIGTTOU) at the end of a run, as happened under Mint's
    # apt wrapper. Not "apt": that's Mint's wrapper, and apt has no stable CLI.
    local apt=(sudo DEBIAN_FRONTEND=noninteractive /usr/bin/apt-get -y -o Dpkg::Progress-Fancy=0)
    # WineHQ repository, unless one is already configured (two entries with different
    # Signed-By keys would make apt refuse to work)
    if grep -rqs 'dl.winehq.org' /etc/apt/sources.list /etc/apt/sources.list.d/; then
        log "  WineHQ repository already configured"
    else
        sudo mkdir -pm755 /etc/apt/keyrings
        # apt ignores a text (armoured) key named .key ("unsupported filetype"): store it as binary
        command -v gpg >/dev/null || "${apt[@]}" install gpg </dev/null
        fetch https://dl.winehq.org/wine-builds/winehq.key "$WORK/winehq.asc"
        gpg --batch --yes --dearmor -o "$WORK/winehq.gpg" "$WORK/winehq.asc"
        sudo install -m644 "$WORK/winehq.gpg" /etc/apt/keyrings/winehq-archive.key
        sudo curl -fsSL -o "/etc/apt/sources.list.d/winehq-$codename.sources" \
            "https://dl.winehq.org/wine-builds/ubuntu/dists/$codename/winehq-$codename.sources"
    fi
    sudo dpkg --add-architecture i386
    "${apt[@]}" update </dev/null
    # The distribution's wine/wine64 are removed in the same transaction that installs WineHQ's:
    # removed on their own, apt replaces them with any package providing "wine" (e.g. for
    # winetricks), which pulled in winehq-devel.
    local swap=() p
    for p in wine wine64; do
        grep -q '^ii' <<< "$(dpkg -l "$p" 2>/dev/null || true)" && swap+=("$p-")
    done
    if [[ $USE_SYSTEM_WINE -eq 1 ]]; then
        "${apt[@]}" install --install-recommends "winehq-staging=$v" "wine-staging=$v" "${swap[@]}" </dev/null
        sudo apt-mark hold winehq-staging wine-staging
    elif ! winehq_installed; then
        # the private Wine copy uses the system's libraries: a current WineHQ Staging pulls them in
        log "  no WineHQ Wine installed: installing the current winehq-staging for its dependencies"
        "${apt[@]}" install --install-recommends winehq-staging "${swap[@]}" </dev/null
    fi
    # winbind: ntlm_auth, needed for PhotoLab to talk to its export engine (WCF)
    "${apt[@]}" install winbind cabextract 7zip zstd unzip curl binutils python3-venv </dev/null
    # ntsync: Windows synchronisation in the kernel, used by Wine when /dev/ntsync exists
    if [[ ! -e /dev/ntsync ]] && sudo modprobe ntsync 2>/dev/null; then
        echo ntsync | sudo tee /etc/modules-load.d/ntsync.conf >/dev/null
        log "  ntsync enabled"
    fi
}

install_local_wine() {
    # Private copy of WineHQ Wine Staging $WINE_VERSION: the packages are downloaded with apt
    # (signatures checked) and unpacked, not installed. The system Wine stays free to update.
    local codename v d
    codename=$(ubuntu_codename)
    v="${WINE_VERSION}~${codename}-1"
    if [[ -x "$WINE_DIR/bin/wine" ]] && grep -q "^wine-$WINE_VERSION\b" <<< "$("$WINE_DIR/bin/wine" --version 2>/dev/null || true)"; then
        log "✓ private Wine $WINE_VERSION already present: $WINE_DIR"
        return 0
    fi
    command -v apt-get >/dev/null && command -v dpkg-deb >/dev/null || die "apt-get/dpkg-deb not found"
    log "▶ private Wine Staging $v -> $WINE_DIR"
    d="$WORK/wine-$v"
    rm -rf "$d"; mkdir -p "$d/root"
    # Ubuntu 26.04 has a single wine-staging package; older releases split it into -amd64/-i386
    local pkgs=() p
    for p in wine-staging wine-staging-amd64 wine-staging-i386:i386; do
        # --print-uris fails unless this exact version exists as a real package (apt-cache show
        # also succeeds for names only provided by another package)
        apt-get download --print-uris "$p=$v" </dev/null >/dev/null 2>&1 && pkgs+=("$p=$v")
    done
    [[ ${#pkgs[@]} -gt 0 ]] \
        || die "Wine Staging $v not in the package lists (WineHQ repository missing or no longer offering $v? see: apt policy wine-staging)"
    log "  downloading ${pkgs[*]}"
    (cd "$d" && apt-get download "${pkgs[@]}" </dev/null) || die "can't download ${pkgs[*]}"
    local deb
    for deb in "$d"/*.deb; do dpkg-deb -x "$deb" "$d/root"; done
    [[ -x "$d/root/opt/wine-staging/bin/wine" ]] || die "unexpected package layout: no opt/wine-staging/bin/wine in $d/root"
    rm -rf "$WINE_DIR"; mkdir -p "$(dirname "$WINE_DIR")"
    mv "$d/root/opt/wine-staging" "$WINE_DIR"
    rm -rf "$d"
    rm -f "$MARK/patch-mscms.done" "$MARK/gpu-ui.done"  # a fresh copy is unpatched
    grep -q "^wine-$WINE_VERSION\b" <<< "$("$WINE_DIR/bin/wine" --version 2>/dev/null || true)" \
        || die "private Wine doesn't run or reports the wrong version (try --system-wine)"
}

check_tools() {
    local missing=()
    for t in wine wineserver winepath 7z cabextract zstd unzip curl strings python3 ntlm_auth; do
        command -v "$t" >/dev/null || missing+=("$t")
    done
    [[ ${#missing[@]} -eq 0 ]] || die "missing tools: ${missing[*]} (run again without --skip-system)"
    python3 -c 'import venv' 2>/dev/null || die "python3-venv missing"
    log "Wine: $(wine --version) ($(command -v wine))"
}

step_prefix() {
    # no question about Wine-Mono/Gecko: the real .NET 4.8 is installed next
    WINEDLLOVERRIDES="mscoree=d;mshtml=d;$WINEDLLOVERRIDES" wineboot -u
    wwait
}

winetricks_bin() {
    fetch "https://raw.githubusercontent.com/Winetricks/winetricks/$WINETRICKS_VERSION/src/winetricks" \
        "$WORK/winetricks-$WINETRICKS_VERSION"
    chmod +x "$WORK/winetricks-$WINETRICKS_VERSION"
    printf '%s\n' "$WORK/winetricks-$WINETRICKS_VERSION"
}

step_dotnet48() {
    "$(winetricks_bin)" -q dotnet48
    wwait
    [[ -d "$PREFIX/drive_c/windows/Microsoft.NET/Framework64/v4.0.30319" ]] || die ".NET 4.8 missing after installation"
}

step_vcrun2022() {
    # the winetricks verb vcrun2022 fails (downloads from archive.org): install directly
    local d="$WORK/vcrun2022"
    fetch https://aka.ms/vs/17/release/vc_redist.x86.exe "$d/vc_redist.x86.exe"
    fetch https://aka.ms/vs/17/release/vc_redist.x64.exe "$d/vc_redist.x64.exe"
    wine "$d/vc_redist.x86.exe" /install /quiet /norestart || true
    wine "$d/vc_redist.x64.exe" /install /quiet /norestart || true
    wwait
    [[ -f "$PREFIX/drive_c/windows/system32/msvcp140.dll" ]] || die "Visual C++ 2022 not installed"
    # Wine's concrt140 lacks Concurrency::details::_Concurrent_queue_iterator_base_v4 ->
    # image loading stops ("Loading, please wait..."). Use Microsoft's DLL instead.
    wreg 'HKCU\Software\Wine\DllOverrides' /v concrt140 /t REG_SZ /d native,builtin
}

step_winetricks_misc() {
    "$(winetricks_bin)" -q d3dcompiler_47 corefonts win11
    wwait
    # PhotoLab 9 refuses Windows builds before 24H2; PhotoLab 10's AI masks need 24H2 too
    local k='HKLM\Software\Microsoft\Windows NT\CurrentVersion'
    wreg "$k" /v CurrentBuild /t REG_SZ /d 26100
    wreg "$k" /v CurrentBuildNumber /t REG_SZ /d 26100
    wreg "$k" /v DisplayVersion /t REG_SZ /d 24H2
    wreg "$k" /v ProductName /t REG_SZ /d "Windows 11 Pro"
    wineserver -k || true
}

step_photolab() {
    [[ -n "$SETUP" && -f "$SETUP" ]] || die "installer not found (option --setup)"
    local x="$WORK/setup-extract"
    rm -rf "$x"; mkdir -p "$x/idt"
    log "  extracting $(basename "$SETUP")"
    7z x -y -o"$x" "$SETUP" >/dev/null
    local msi
    msi=$(ls "$x"/*.msi | head -1)
    [[ -f "$msi" ]] || die "no .msi in the installer"
    cp "$msi" "$x/patched.msi"

    # Disable the actions that check/install the Windows App SDK (impossible under Wine)
    # and WebView2 (installed separately, step webview2).
    wine msidb -d "$(winpath "$x/patched.msi")" -f "$(winpath "$x/idt")" -e InstallExecuteSequence
    local idt="$x/idt/InstallExecuteSequence.idt" a disabled=0
    for a in CheckWindowsAppSDKRuntime SetIsWebView2RuntimeRequired; do
        if grep -q "^$a"$'\t' "$idt"; then
            sed -i -E "s/^($a)\t[^\t]*\t/\1\t0\t/" "$idt"
            grep -q "^$a"$'\t0\t' "$idt" || die "could not disable MSI action $a"
            log "  MSI action $a disabled"
            disabled=$((disabled + 1))
        else
            warn "MSI action $a not found (installer changed?)"
        fi
    done
    # other actions about the App SDK or WebView2 (PhotoLab 10?): listed to help if installation fails
    grep -iE 'appsdk|appruntime|webview' "$idt" \
        | grep -vE "^(CheckWindowsAppSDKRuntime|SetIsWebView2RuntimeRequired)"$'\t' \
        | cut -f1,2 | while IFS=$'\t' read -r a c; do warn "MSI action left active: $a (condition: ${c:-none})"; done
    [[ $disabled -gt 0 ]] || warn "no MSI action disabled: the installation may fail, see $x/msi.log"
    wine msidb -d "$(winpath "$x/patched.msi")" -f "$(winpath "$x/idt")" -i InstallExecuteSequence.idt

    log "  installing (progress window, nothing to click)"
    (cd "$x" && wine msiexec /i patched.msi /qb /l*v "$(winpath "$x/msi.log")") || true
    wwait
    [[ -f "$(appdir)/DxO.PhotoLab.exe" ]] || die "installation failed, see $x/msi.log"
    local ver
    ver=$(photolab_version)
    log "  installed: $(basename "$(appdir)") $ver"
    [[ "$ver" == 9.* || "$ver" == 10.* ]] || warn "PhotoLab $ver: only 9.13.1 and 10.4 were tested, the following patches may not fit"
}

step_webview2() {
    local f="$WORK/webview2/MicrosoftEdgeWebView2RuntimeInstallerX64.exe"
    fetch "https://go.microsoft.com/fwlink/?linkid=2124701" "$f"
    wine "$f" /silent /install || true
    # MicrosoftEdgeUpdate.exe stays running after installation: wineserver -w would never return
    wineserver -k || true
    ls "$PREFIX/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application/"*/msedgewebview2.exe >/dev/null 2>&1 \
        || die "WebView2 not installed"
}

step_dxvk_vkd3d() {
    local v="$WORK/vkd3d-proton-$VKD3D_VERSION" d="$WORK/dxvk-$DXVK_VERSION"
    local sys32="$PREFIX/drive_c/windows/system32" wow64="$PREFIX/drive_c/windows/syswow64"
    fetch "https://github.com/HansKristian-Work/vkd3d-proton/releases/download/v$VKD3D_VERSION/vkd3d-proton-$VKD3D_VERSION.tar.zst" "$v.tar.zst"
    fetch "https://github.com/doitsujin/dxvk/releases/download/v$DXVK_VERSION/dxvk-$DXVK_VERSION.tar.gz" "$d.tar.gz"
    tar -C "$WORK" --zstd -xf "$v.tar.zst"
    tar -C "$WORK" -xzf "$d.tar.gz"
    cp "$v"/x64/*.dll "$sys32/"; cp "$v"/x86/*.dll "$wow64/"
    cp "$d"/x64/*.dll "$sys32/"; cp "$d"/x32/*.dll "$wow64/"
    local dll
    for dll in d3d12 d3d12core d3d11 d3d10core d3d9 d3d8 dxgi; do
        wreg 'HKCU\Software\Wine\DllOverrides' /v "$dll" /t REG_SZ /d native
    done
    # WebView2: DXVK doesn't implement CreateSwapChainForComposition -> Wine's builtin DirectX
    for dll in dxgi d3d11 d3d10core d3d12 d3d12core d3d9; do
        wreg 'HKCU\Software\Wine\AppDefaults\msedgewebview2.exe\DllOverrides' /v "$dll" /t REG_SZ /d builtin
    done
}

install_dxcore_patcher() {
    cat > "$LIBDIR/patch_dxcore.py" <<'PY'
"""Patch Wine's builtin dxcore.dll (x86_64) so DxO PhotoLab accepts the GPU.

Wine's DXCore stubs make PhotoLab reject the GPU (no AI acceleration, no OpenCL):
  IsAttributeSupported      -> always TRUE (PhotoLab checks D3D12_GRAPHICS)
  GetProperty (unknown id)  -> 0 / S_OK instead of DXGI_ERROR_INVALID_CALL (IsIntegrated, IsDetachable)
  IsQueryStateSupported     -> TRUE for AdapterMemoryBudget
  QueryState(MemoryBudget)  -> budget = adapter video memory
  IsSetStateSupported       -> TRUE for AdapterMemoryReservation
  SetState(Reservation)     -> S_OK (ignored)
The "Wine builtin DLL" marker is cleared so Wine loads the file as a native DLL.

Function addresses come from the DLL's own COFF symbol table, and every patch checks the
original bytes, so a different Wine build fails loudly instead of being corrupted.
Usage: python3 -I patch_dxcore.py <wine dxcore.dll> <out.dll>
"""
import struct
import sys

src, dst = sys.argv[1], sys.argv[2]
d = bytearray(open(src, "rb").read())
size0 = len(d)

pe = struct.unpack_from("<I", d, 0x3C)[0]
assert d[pe:pe + 4] == b"PE\0\0"
nsect, _, symptr, nsyms = struct.unpack_from("<HIII", d, pe + 6)
optsize = struct.unpack_from("<H", d, pe + 20)[0]
sect_tab = pe + 24 + optsize
sections = []
for i in range(nsect):
    vsize, vaddr, rawsize, rawptr = struct.unpack_from("<IIII", d, sect_tab + 40 * i + 8)
    sections.append((vaddr, rawptr))

strtab = symptr + 18 * nsyms
syms = {}
i = 0
while i < nsyms:
    off = symptr + 18 * i
    raw = d[off:off + 8]
    if raw[:4] == b"\0\0\0\0":
        so = strtab + struct.unpack_from("<I", raw, 4)[0]
        name = bytes(d[so:d.index(b"\0", so)]).decode()
    else:
        name = raw.rstrip(b"\0").decode(errors="replace")
    value, secnum = struct.unpack_from("<Ih", d, off + 8)
    if secnum > 0:
        syms.setdefault(name, sections[secnum - 1][1] + value)
    i += 1 + d[off + 17]


def patch(func, code, expect_prefix, at=0):
    off = syms[func] + at
    assert d[off:off + len(expect_prefix)] == expect_prefix, \
        f"{func}+{at:#x}: unexpected bytes {d[off:off + 8].hex()} (different Wine build?)"
    d[off:off + len(code)] = code          # same length: never shifts the file
    print(f"  {func}+{at:#x}: {len(code)} bytes")


SUB_RSP = bytes.fromhex("4883ec")
RET_STATE_IS_1 = bytes.fromhex("31c0 83fa01 0f94c0 c3")            # return state == 1

patch("dxcore_adapter_IsAttributeSupported", bytes.fromhex("b801000000 c3"), bytes.fromhex("53"))

# GetProperty: branch for unimplemented properties (testb dbch; jne log; mov eax,DXGI_ERROR_INVALID_CALL)
gp = syms["dxcore_adapter_GetProperty"]
branch = d.index(bytes.fromhex("b801007a88"), gp, gp + 0x200) - 0x0d
patch("dxcore_adapter_GetProperty", bytes.fromhex(
    "c60600"            # movb $0,(rsi)          rsi = buffer
    "4883fd08"          # cmp rbp,8              rbp = buffer_size
    "7207"              # jb +7
    "48c70600000000"    # movq $0,(rsi)
    "31c0"              # xor eax,eax  -> falls through into the existing epilogue
), bytes.fromhex("f605"), at=branch - gp)
assert d[branch + 0x12:branch + 0x16] == bytes.fromhex("4883c440"), "epilogue not where expected"

patch("dxcore_adapter_IsQueryStateSupported", RET_STATE_IS_1, SUB_RSP)
patch("dxcore_adapter_IsSetStateSupported", RET_STATE_IS_1, SUB_RSP)

# QueryState(AdapterMemoryBudget): video_memory read like GetProperty(DedicatedAdapterMemory)
vram_off = 0x88
assert bytes.fromhex("488b8788000000") in d[gp:gp + 0x220], "video_memory offset changed"
body = bytearray.fromhex(
    "488b442430"        # mov rax,[rsp+0x30]     buffer
    "4885c0" "7400"     # test rax,rax ; je fail (offset set below)
    "4c8b91") + struct.pack("<I", vram_off) + bytes.fromhex(  # mov r10,[rcx+vram]
    "4c8910"            # Budget
    "48c7400800000000"  # CurrentUsage
    "49d1ea" "4c895010" # AvailableForReservation = vram/2
    "48c7401800000000"  # CurrentReservation
    "31c0c3")           # S_OK
body[9] = len(body) - 10
qs = bytes.fromhex("83fa01") + bytes([0x75, len(body)]) + body + bytes.fromhex("b801400080 c3")
patch("dxcore_adapter_QueryState", qs, SUB_RSP)

patch("dxcore_adapter_SetState", bytes.fromhex("83fa01 7503 31c0c3 b801400080 c3"), SUB_RSP)

assert d[0x40:0x50] == b"Wine builtin DLL"
d[0x40:0x50] = b"\0" * 16
assert len(d) == size0
open(dst, "wb").write(d)
print("dxcore.dll patched")
PY
}

wine_dxcore() {
    local root
    root=$(dirname "$(dirname "$(readlink -f "$(command -v wine)")")")
    printf '%s\n' "$root/lib/wine/x86_64-windows/dxcore.dll"
}

step_gpu_dxcore() {
    # Without this, PhotoLab doesn't see the GPU ("CPU" only, no OpenCL): Wine's DXCore is a
    # set of stubs. A patched copy is loaded as a native DLL.
    local src app vram
    src=$(wine_dxcore)
    app=$(appdir)
    [[ -f "$src" ]] || die "Wine's dxcore.dll not found ($src)"
    install_dxcore_patcher
    python3 -I "$LIBDIR/patch_dxcore.py" "$src" "$app/dxcore.dll"
    sha256sum < "$src" > "$LIBDIR/dxcore.src.sha256"
    wreg 'HKCU\Software\Wine\DllOverrides' /v dxcore /t REG_SZ /d native,builtin
    # video memory reported by wined3d/DXCore (otherwise Wine reports ~165 MB)
    vram=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | head -1 || true)
    [[ "$vram" =~ ^[0-9]+$ ]] || { vram=$(amd_gpu || true); vram=${vram##* }; }
    [[ "$vram" =~ ^[0-9]+$ ]] || vram=8192
    log "  reported video memory: $vram MB"
    wreg 'HKCU\Software\Wine\Direct3D' /v VideoMemorySize /t REG_SZ /d "$vram"
}

step_winml() {
    # WinML's WinRT classes: normally found through the Windows App SDK, here declared in the registry
    local app reg="$WORK/winml.reg" dll c n
    app=$(appdir)
    local winapp
    winapp=$(winpath "$app")
    winapp=${winapp//\\/\\\\}
    printf 'Windows Registry Editor Version 5.00\r\n\r\n' > "$reg"
    for dll in Microsoft.AI.MachineLearning Microsoft.Windows.AI.MachineLearning; do
        [[ -f "$app/$dll.dll" ]] || { log "  $dll.dll not present"; continue; }
        { strings -e l "$app/$dll.dll"; strings "$app/$dll.dll"; } \
            | grep -E "^${dll//./\\.}\.[A-Za-z0-9]+$" | grep -v -E '\.dll$|\.I[A-Z]' | sort -u \
            | while read -r c; do
                printf '[HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\WindowsRuntime\\ActivatableClassId\\%s]\r\n"DllPath"="%s\\\\%s.dll"\r\n"ActivationType"=dword:00000000\r\n"Threading"=dword:00000000\r\n\r\n' \
                    "$c" "$winapp" "$dll"
            done >> "$reg"
    done
    n=$(grep -c ActivatableClassId "$reg" || true)
    [[ "$n" -gt 0 ]] || die "no WinML classes found in PhotoLab's DLLs"
    log "  $n WinML classes declared"
    wine regedit /S "$(winpath "$reg")"
    wwait
}

step_ui() {
    # font smoothing (ClearType RGB)
    local k='HKCU\Control Panel\Desktop'
    wreg "$k" /v FontSmoothing /t REG_SZ /d 2
    wreg "$k" /v FontSmoothingType /t REG_DWORD /d 2
    wreg "$k" /v FontSmoothingGamma /t REG_DWORD /d 1400
    wreg "$k" /v FontSmoothingOrientation /t REG_DWORD /d 1

    # Segoe UI is missing under Wine: Selawik (Microsoft's free font, same metrics), renamed
    local s="$WORK/selawik" venv="$WORK/venv"
    fetch https://github.com/microsoft/Selawik/releases/download/1.01/Selawik_Release.zip "$s/Selawik_Release.zip"
    unzip -o -q "$s/Selawik_Release.zip" -d "$s/x"
    [[ -x "$venv/bin/python" ]] || python3 -m venv "$venv"
    "$venv/bin/pip" -q install "fonttools==$FONTTOOLS_VERSION"
    cat > "$WORK/selawik_as_segoe.py" <<'PY'
import os, sys
from fontTools.ttLib import TTFont
src_dir, out_dir = sys.argv[1], sys.argv[2]
MAP = {
    "selawk.ttf": ("segoeui.ttf", "Segoe UI", "Regular", "Regular"),
    "selawkb.ttf": ("segoeuib.ttf", "Segoe UI", "Bold", "Bold"),
    "selawksb.ttf": ("seguisb.ttf", "Segoe UI Semibold", "Regular", "Semibold"),
    "selawkl.ttf": ("segoeuil.ttf", "Segoe UI Light", "Regular", "Light"),
    "selawksl.ttf": ("segoeuisl.ttf", "Segoe UI Semilight", "Regular", "Semilight"),
}
for src, (out, fam, sub, tsub) in MAP.items():
    font = TTFont(os.path.join(src_dir, src))
    full = fam if sub == "Regular" else f"{fam} {sub}"
    for nid, val in {1: fam, 2: sub, 3: full, 4: full, 6: full.replace(" ", ""),
                     16: "Segoe UI", 17: tsub}.items():
        font["name"].removeNames(nameID=nid)
        font["name"].setName(val, nid, 3, 1, 0x409)
        font["name"].setName(val, nid, 1, 0, 0)
    font.save(os.path.join(out_dir, out))
PY
    "$venv/bin/python" -I "$WORK/selawik_as_segoe.py" "$s/x" "$PREFIX/drive_c/windows/Fonts"
    local fk='HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
    wreg "$fk" /v "Segoe UI (TrueType)" /d segoeui.ttf
    wreg "$fk" /v "Segoe UI Bold (TrueType)" /d segoeuib.ttf
    wreg "$fk" /v "Segoe UI Semibold (TrueType)" /d seguisb.ttf
    wreg "$fk" /v "Segoe UI Light (TrueType)" /d segoeuil.ttf
    wreg "$fk" /v "Segoe UI Semilight (TrueType)" /d segoeuisl.ttf
}

step_gpu_ui() {
    # WPF draws PhotoLab's interface, image included, on one CPU core or on the GPU. The GPU is
    # several times faster when moving an image at 100 %, but menus are black under Wine
    # (https://bugs.winehq.org/show_bug.cgi?id=60173): the window Wine creates for Direct3D covers
    # what WPF draws in its layered windows. In the private Wine's winex11.so, layered windows are
    # now rendered offscreen, as proposed there. Without that patch: software rendering.
    # Image processing uses the GPU either way.
    local gpu=$DXO_UI_GPU key='HKCU\Software\Microsoft\Avalon.Graphics'
    if [[ "$gpu" == auto ]]; then  # only tested on AMD; same choice of card as in the launcher
        gpu=1
        [[ ! -f "${DXO_ICD_DIR:-/usr/share/vulkan/icd.d}/nvidia_icd.json" ]] || gpu=0
    fi
    if [[ "$gpu" == 1 && $USE_SYSTEM_WINE -eq 1 ]]; then
        log "  not with --system-wine (only the private Wine is patched)"
        gpu=0
    fi
    if [[ "$gpu" == 1 ]]; then
        cat > "$WORK/patch_winex11.py" <<'PY'
# needs_offscreen_rendering() in winex11.so: return TRUE for windows with WS_EX_LAYERED.
# The addresses belong to one build, so the whole file must match.
import hashlib, os, shutil, struct, sys
so = sys.argv[1]
d = bytearray(open(so, "rb").read())
ORIGINAL = "a323c11d67ac19376100f905710731fd8bc835967199883d805376b6e9a0a211"  # WineHQ Staging 11.19, Ubuntu 26.04
PATCHED = "8b90279c5bd53be030e440a8efbf9d25109230a626e7a86650d432967122d1cc"
SITE, TRUE, FREE, CALL = 0x248C8, 0x248EA, 0x56BC0, 0xE830  # FREE: padding after the code
def sha(): return hashlib.sha256(d).hexdigest()
def rel(op, target, at): return op + struct.pack("<i", target - (at + len(op) + 4))
if sha() == PATCHED:
    print("  winex11.so already patched")
    sys.exit(0)
if sha() != ORIGINAL:
    sys.exit("  winex11.so is from another Wine build")
c = bytes.fromhex("ba0a000000" "48c7c6ecffffff" "4c89e7")  # NtUserGetWindowLongW(hwnd, GWL_EXSTYLE)
c += rel(b"\xe8", CALL, FREE + len(c))
c += bytes.fromhex("a900000800")                           # test eax, WS_EX_LAYERED
c += rel(b"\x0f\x85", TRUE, FREE + len(c))                 # jne: return TRUE
c += d[SITE:SITE + 5]                                      # the instruction replaced below
c += rel(b"\xe9", SITE + 5, FREE + len(c))                 # back
d[FREE:FREE + len(c)] = c
d[SITE:SITE + 5] = rel(b"\xe9", FREE, SITE)
if sha() != PATCHED:
    sys.exit("  unexpected result, winex11.so left alone")
shutil.copy2(so, so + ".orig")
open(so + ".new", "wb").write(d)
shutil.copymode(so, so + ".new")
os.replace(so + ".new", so)
print("  winex11.so patched")
PY
        python3 -I "$WORK/patch_winex11.py" "$WINE_DIR/lib/wine/x86_64-unix/winex11.so" \
            || { warn "winex11.so not patched: the interface is drawn on the CPU, or menus would be black"; gpu=0; }
    fi
    wreg "$key" /v DisableHWAcceleration /t REG_DWORD /d "$((1 - gpu))"
    log "  interface drawn on the $([[ $gpu -eq 1 ]] && echo GPU || echo CPU)"
}

step_tahoma() {
    # Wine's Tahoma contains bitmap glyphs for 8-13, 15 and 16 px: at 100 % PhotoLab shows them, jagged
    # and badly spaced. They are removed, so the outlines are used. Any other Tahoma is left alone.
    local venv="$WORK/venv" dir
    dir="$(dirname "$(dirname "$(readlink -f "$(command -v wine)")")")/share/wine/fonts"
    [[ $USE_SYSTEM_WINE -eq 0 ]] || { log "  skipped with --system-wine"; return 0; }
    [[ -x "$venv/bin/python" ]] || python3 -m venv "$venv"
    "$venv/bin/pip" -q install "fonttools==$FONTTOOLS_VERSION"
    cat > "$WORK/tahoma_outlines.py" <<'PY'
import os, shutil, sys
from fontTools.ttLib import TTFont
for name in ("tahoma.ttf", "tahomabd.ttf"):
    path = os.path.join(sys.argv[1], name)
    if not os.path.exists(path):
        print(f"  {name} not present"); continue
    font = TTFont(path)
    if "EBDT" not in font:
        print(f"  {name}: no bitmap glyphs, unchanged"); continue
    for tag in ("EBDT", "EBLC", "EBSC", "BDF "):
        if tag in font:
            del font[tag]
    if "gasp" in font:  # smooth at every size
        font["gasp"].gaspRange = {65535: 0x000F}
        font["gasp"].version = 1
    shutil.copy2(path, path + ".orig")
    font.save(path + ".new")
    os.replace(path + ".new", path)
    print(f"  {name}: bitmap glyphs removed")
PY
    "$venv/bin/python" -I "$WORK/tahoma_outlines.py" "$dir"
}

step_multimon() {
    # A maximised window reaches a few pixels onto neighbouring monitors, and WPF then draws the
    # whole window once per monitor: slow with software rendering. Microsoft's switch limits it.
    cat > "$LIBDIR/multimon-clipping.py" <<'PY'
#!/usr/bin/env python3
"""PhotoLab under Wine: no more stutter in a maximised window with several monitors.

If a maximised window reaches even one pixel onto a neighbouring monitor, WPF draws the WHOLE
window once per monitor it touches. Microsoft's switch EnableMultiMonitorDisplayClipping=true
limits the drawing to each monitor:
https://learn.microsoft.com/dotnet/framework/migration-guide/mitigation-wpf-window-rendering

Usage:  python3 multimon-clipping.py            switch it on
        python3 multimon-clipping.py --status   only show the state
        python3 multimon-clipping.py --revert   restore the original
Run it again after a PhotoLab update (the update replaces the file).
"""
import glob, os, re, shutil, sys
import xml.etree.ElementTree as ET

KEY = "EnableMultiMonitorDisplayClipping"
ADD = f'<add key="{KEY}" value="true" />'
prefix = os.environ.get("WINEPREFIX") or os.path.expanduser("~/.wine-dxo")
found = sorted(glob.glob(os.path.join(glob.escape(prefix), "drive_c/Program Files/DxO/DxO PhotoLab */DxO.PhotoLab.exe.config")))
if not found:
    sys.exit(f"DxO.PhotoLab.exe.config not found in {prefix}")


def state(raw):
    for e in ET.fromstring(raw).findall("./appSettings/add"):
        if e.get("key") == KEY:
            return e.get("value")
    return None


def patched(text):
    # blank out comments (same length), so only real elements are found
    seen = re.sub(r"<!--.*?-->", lambda m: " " * len(m.group()), text, flags=re.S)
    m = re.search(rf'<add\b[^>]*\bkey\s*=\s*"{KEY}"[^>]*?/?>', seen)
    if m:
        return text[:m.start()] + (ADD if m.group().endswith("/>") else ADD[:-3] + ">") + text[m.end():]
    m = re.search(r"<appSettings\b[^>]*?(/?)>", seen)
    if m and m.group(1):
        head = m.group()[:-2].rstrip()
        return text[:m.start()] + f"{head}>\n    {ADD}\n  </appSettings>" + text[m.end():]
    if m:
        return text[:m.end()] + f"\n    {ADD}" + text[m.end():]
    end = seen.rindex("</configuration>")
    return text[:end] + f"  <appSettings>\n    {ADD}\n  </appSettings>\n" + text[end:]


for path in found:
    backup = path + ".orig"
    raw = open(path, "rb").read()
    print(path)
    if "--status" in sys.argv:
        print("  switch:", state(raw) or "not set")
        continue
    if "--revert" in sys.argv:
        if os.path.exists(backup):
            os.replace(backup, path)
            print("  original restored")
        else:
            print("  no backup, nothing changed")
        continue
    if state(raw) == "true":
        print("  already on")
        continue
    enc = "utf-16" if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8-sig" if raw[:3] == b"\xef\xbb\xbf" else "utf-8"
    new = patched(raw.decode(enc)).encode(enc)
    if state(new) != "true":
        sys.exit("  stopped: unexpected file layout, nothing changed")
    shutil.copy2(path, backup)
    tmp = path + ".new"
    open(tmp, "wb").write(new)
    os.replace(tmp, path)
    print("  switched on (backup: DxO.PhotoLab.exe.config.orig)")
PY
    python3 -I "$LIBDIR/multimon-clipping.py"
}

step_patch_bootstrap() {
    # The Windows App SDK can't initialise under Wine. The bootstrapper is made to report
    # success, so PhotoLab can use the ONNX AI engine (see step user-settings).
    local b
    b="$(appdir)/Microsoft.WindowsAppRuntime.Bootstrap.dll"
    [[ -f "$b" ]] || die "Microsoft.WindowsAppRuntime.Bootstrap.dll not found in $(appdir)"
    cat > "$WORK/patch_bootstrap.py" <<'PY'
import shutil, struct, sys
dll = sys.argv[1]
data = bytearray(open(dll, "rb").read())
pe = struct.unpack_from("<I", data, 0x3C)[0]
assert data[pe:pe + 4] == b"PE\0\0"
nsect = struct.unpack_from("<H", data, pe + 6)[0]
optsize = struct.unpack_from("<H", data, pe + 20)[0]
opt = pe + 24
assert struct.unpack_from("<H", data, opt)[0] == 0x20B, "PE32+ expected"
sections = []
for i in range(nsect):
    vsize, vaddr, rawsize, rawptr = struct.unpack_from("<IIII", data, opt + optsize + 40 * i + 8)
    sections.append((vaddr, max(vsize, rawsize), rawptr))
def off(rva):
    for vaddr, size, rawptr in sections:
        if vaddr <= rva < vaddr + size:
            return rawptr + rva - vaddr
    raise ValueError(hex(rva))
e = off(struct.unpack_from("<I", data, opt + 112)[0])
_, nnames, funcs, names, ords = struct.unpack_from("<IIIII", data, e + 20)
done = already = 0
for i in range(nnames):
    n = off(struct.unpack_from("<I", data, off(names) + 4 * i)[0])
    name = bytes(data[n:data.index(b"\0", n)]).decode()
    if not name.startswith("MddBootstrap"):
        continue
    o = struct.unpack_from("<H", data, off(ords) + 2 * i)[0]
    fo = off(struct.unpack_from("<I", data, off(funcs) + 4 * o)[0])
    patch = b"\xC3" if name == "MddBootstrapShutdown" else b"\x31\xC0\xC3"  # ret / xor eax,eax; ret
    already += data[fo:fo + len(patch)] == patch
    data[fo:fo + len(patch)] = patch
    done += 1
    print(f"  {name} patched")
assert done >= 3, "MddBootstrap* exports not found"
if already == done:
    print("  already patched")
    sys.exit(0)
shutil.copy2(dll, dll + ".orig")  # the current (possibly updated) original
open(dll, "wb").write(data)
PY
    python3 -I "$WORK/patch_bootstrap.py" "$b"
}

step_patch_codepack() {
    # On exit, PhotoLab calls kernel32!UnregisterApplicationRecoveryCallback, which Wine lacks ->
    # crash. The call is removed from Microsoft.WindowsAPICodePack.dll (Mono.Cecil).
    local l
    l="$(appdir)/Microsoft.WindowsAPICodePack.dll"
    [[ -f "$l" ]] || die "Microsoft.WindowsAPICodePack.dll not found in $(appdir)"
    local dn="$WORK/dotnet" p="$WORK/cecil-patcher"
    export DOTNET_ROOT="$dn" DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 \
           DOTNET_CLI_HOME="$WORK/dotnet-home" NUGET_PACKAGES="$WORK/nuget"
    if [[ ! -x "$dn/dotnet" ]]; then
        fetch https://dot.net/v1/dotnet-install.sh "$WORK/dotnet-install.sh"
        bash "$WORK/dotnet-install.sh" --channel 8.0 --install-dir "$dn" >/dev/null
    fi
    if [[ ! -f "$p/cecil-patcher.csproj" ]]; then
        rm -rf "$p"; mkdir -p "$p"
        (cd "$p" && "$dn/dotnet" new console --force -n cecil-patcher -o . >/dev/null \
            && "$dn/dotnet" add package Mono.Cecil --version "$CECIL_VERSION" >/dev/null)
    fi
    cat > "$p/Program.cs" <<'CS'
// Usage: cecil-patcher <in.dll> <out.dll> <Full.Type.Name> <Method> : empties a void method.
// Exit code 3: the method is already empty (nothing written).
using Mono.Cecil;
using Mono.Cecil.Cil;
var resolver = new DefaultAssemblyResolver();
resolver.AddSearchDirectory(Path.GetDirectoryName(Path.GetFullPath(args[0])));
using var asm = AssemblyDefinition.ReadAssembly(args[0], new ReaderParameters { AssemblyResolver = resolver });
var type = asm.MainModule.GetType(args[2]) ?? throw new Exception("type not found");
var method = type.Methods.Single(m => m.Name == args[3]);
if (method.ReturnType.FullName != "System.Void") throw new Exception("method is not void");
if (method.Body.Instructions.Count == 1 && method.Body.Instructions[0].OpCode == OpCodes.Ret) {
    Console.WriteLine($"  {method.FullName} already empty");
    return 3;
}
method.Body.Instructions.Clear();
method.Body.ExceptionHandlers.Clear();
method.Body.Variables.Clear();
method.Body.GetILProcessor().Emit(OpCodes.Ret);
asm.Write(args[1]);
Console.WriteLine($"  {method.FullName} emptied");
return 0;
CS
    local rc=0
    (cd "$p" && "$dn/dotnet" run -- "$l" "$WORK/Microsoft.WindowsAPICodePack.dll" \
        Microsoft.WindowsAPICodePack.ApplicationServices.ApplicationRestartRecoveryManager \
        UnregisterApplicationRecovery) || rc=$?
    case $rc in
        0) cp "$l" "$l.orig"  # the current (possibly updated) original
           cp "$WORK/Microsoft.WindowsAPICodePack.dll" "$l" ;;
        3) ;;
        *) die "patching Microsoft.WindowsAPICodePack.dll failed" ;;
    esac
}

step_patch_dpi() {
    # PhotoLab declares per-monitor DPI awareness, and Wine reports 96 dpi per monitor whatever
    # the prefix's DPI is: PhotoLab stays at 100 %. In the manifest embedded in DxO.PhotoLab.exe,
    # "system" awareness replaces it, so PhotoLab draws its interface itself at the prefix's DPI
    # (sharp, no upscaling). The strings are padded to the same length: nothing else moves.
    local e
    e="$(appdir)/DxO.PhotoLab.exe"
    cat > "$WORK/patch_dpi.py" <<'PY'
import shutil, sys
exe = sys.argv[1]
PAIRS = ((b"PerMonitorV2, PerMonitor", b"system", b"</dpiAwareness>"),
         (b"true/pm", b"true", b"</dpiAware>"))
d = open(exe, "rb").read()
olds = [b">" + old + close for old, new, close in PAIRS]
if all(d.count(o) == 0 for o in olds) and b">system" in d:
    print("  manifest already patched")
    sys.exit(0)
for o in olds:
    assert d.count(o) == 1, f"{o!r} found {d.count(o)} times in the manifest"
shutil.copy2(exe, exe + ".orig")  # the current (possibly updated) original
for (old, new, close), o in zip(PAIRS, olds):
    d = d.replace(o, b">" + new + b" " * (len(old) - len(new)) + close)
    print(f"  dpi awareness: {old.decode()} -> {new.decode()}")
open(exe, "wb").write(d)
PY
    python3 -I "$WORK/patch_dpi.py" "$e" || die "DPI manifest patch failed (has PhotoLab's manifest changed?)"
    if [[ -n "$DXO_DPI" ]]; then
        [[ "$DXO_DPI" =~ ^[0-9]+$ ]] && (( DXO_DPI >= 96 && DXO_DPI <= 480 )) \
            || die "DXO_DPI must be a number from 96 to 480"
        # Wine reads the DPI from both places; they must agree
        wreg 'HKCU\Control Panel\Desktop' /v LogPixels /t REG_DWORD /d "$DXO_DPI"
        wreg 'HKLM\System\CurrentControlSet\Hardware Profiles\Current\Software\Fonts' /v LogPixels /t REG_DWORD /d "$DXO_DPI"
        log "Interface DPI: $DXO_DPI"
    fi
}

step_patch_mscms() {
    # PhotoLab asks for the display's colour profile through three WCS functions that Wine doesn't
    # implement -> "The current device's ICC profile is invalid" at every start. In the private
    # Wine's mscms.dll, they are made to name one file, "DxO Display.icm" (sRGB unless replaced).
    if [[ $USE_SYSTEM_WINE -eq 1 ]]; then
        log "  skipped with --system-wine (only the private Wine is patched; the ICC warning is harmless)"
        return 0
    fi
    local color="$PREFIX/drive_c/windows/system32/spool/drivers/color" srgb
    if [[ ! -e "$color/DxO Display.icm" ]]; then
        srgb=$(find "$color" -maxdepth 1 -iname 'srgb color space profile.icm' 2>/dev/null | head -1)
        [[ -n "$srgb" ]] || { warn "Wine's sRGB profile not found in $color: ICC warning not fixed"; return 0; }
        cp "$srgb" "$color/DxO Display.icm"
    fi
    cat > "$WORK/patch_mscms.py" <<'PY'
import os, shutil, struct, sys
dll = sys.argv[1]
d = bytearray(open(dll, "rb").read())
pe = struct.unpack_from("<I", d, 0x3C)[0]
assert d[pe:pe + 4] == b"PE\0\0"
nsect = struct.unpack_from("<H", d, pe + 6)[0]
opt = pe + 24
assert struct.unpack_from("<H", d, opt)[0] == 0x20B, "PE32+ expected"
sect = opt + struct.unpack_from("<H", d, pe + 20)[0]
sections = [struct.unpack_from("<IIII", d, sect + 40 * i + 8) for i in range(nsect)]
def off(rva):
    for vsize, vaddr, rawsize, rawptr in sections:
        if vaddr <= rva < vaddr + max(vsize, rawsize):
            return rawptr + rva - vaddr
    raise ValueError(hex(rva))
e = off(struct.unpack_from("<I", d, opt + 112)[0])
_, nnames, funcs, names, ords = struct.unpack_from("<IIIII", d, e + 20)
exports = {}
for i in range(nnames):
    n = off(struct.unpack_from("<I", d, off(names) + 4 * i)[0])
    o = struct.unpack_from("<H", d, off(ords) + 2 * i)[0]
    exports[bytes(d[n:d.index(b"\0", n)]).decode()] = struct.unpack_from("<I", d, off(funcs) + 4 * o)[0]
pdata, psize = struct.unpack_from("<II", d, opt + 112 + 8 * 3)
sizes = {}
for i in range(psize // 12):
    begin, end = struct.unpack_from("<II", d, off(pdata) + 12 * i)
    sizes[begin] = end - begin

NAME = "DxO Display.icm\0".encode("utf-16-le")
N = bytes([len(NAME)])
CODE = {
    # *per_user = FALSE; return TRUE
    "WcsGetUsePerUserProfiles": bytes.fromhex("41c70000000000 b801000000 c3"),
    # *size = sizeof(name); return TRUE
    "WcsGetDefaultColorProfileSize": bytes.fromhex("488b442430 c700") + N + bytes.fromhex("000000 b801000000 c3"),
    # if (size < sizeof(name)) return FALSE; copy the name; return TRUE
    "WcsGetDefaultColorProfile": bytes.fromhex("817c2430") + N + bytes.fromhex("000000"
        "7228"              # jb fail
        "4c8b442438"        # mov r8,[rsp+0x38]
        "488d151f000000"    # lea rdx,[rip+name]
        "31c9"              # xor ecx,ecx
        "0fb7040a"          # loop: movzx eax,word ptr [rdx+rcx]
        "6641890408"        # mov [r8+rcx],ax
        "83c102"            # add ecx,2
        "81f9") + N + bytes.fromhex("000000"
        "72ec"              # jb loop
        "b801000000 c3"
        "31c0 c3") + NAME,  # fail
}
todo = [n for n, c in CODE.items() if d[off(exports[n]):off(exports[n]) + len(c)] != c]
if not todo:
    print("  already patched")
    sys.exit(0)
for n in todo:
    o, size = off(exports[n]), sizes.get(exports[n], 0)
    # the stub must be Wine's: it only sets ERROR_CALL_NOT_IMPLEMENTED (mov dword ptr [rax+0x68],0x78)
    assert bytes.fromhex("c7406878000000") in d[o:o + min(size, 0x60)], f"{n} is not the expected stub"
    assert len(CODE[n]) <= size, f"{n}: only {size} bytes"
    d[o:o + len(CODE[n])] = CODE[n]
    print(f"  {n} patched")
shutil.copy2(dll, dll + ".orig")
open(dll + ".new", "wb").write(d)
shutil.copymode(dll, dll + ".new")
os.replace(dll + ".new", dll)
PY
    python3 -I "$WORK/patch_mscms.py" "$WINE_DIR/lib/wine/x86_64-windows/mscms.dll" \
        || warn "mscms.dll not patched (different Wine build?): PhotoLab will show a harmless ICC warning at start"
}

install_disk_pinner() {
    cat > "$LIBDIR/pin-disk.py" <<'PY'
"""Make Wine report the disk C: is really on (run at every start, before PhotoLab).

DxO's licence ID contains the serial number of C:'s disk. Wine 11.19 gives C: the serial of the
fixed disk with a mounted partition it processed last (mountmgr.sys compares st_rdev of mount
points, which is 0 for every directory). With several disks, the ID can change, and PhotoLab
asks to be activated again.

Wine processes a partition again when UDisks reports a change for it. So this script sends such a
signal, without any actual change, for a partition on the prefix's disk, then checks the result.
With only one possible disk there is nothing to do.

Usage: pin-disk.py <WINEPREFIX>     exit code 1: Wine still reports another disk
"""
import json, subprocess, sys, time

UD = "/org/freedesktop/UDisks2"

def run(*cmd, timeout=20):
    try:
        return subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, timeout=timeout).stdout.decode(errors="replace")
    except (OSError, subprocess.TimeoutExpired):
        return ""

def path(value):  # UDisks gives paths as byte arrays ending in 0
    return bytes(value).rstrip(b"\0").decode(errors="replace") if isinstance(value, list) else str(value)

def skip(reason):
    print("disk check skipped:", reason, file=sys.stderr)
    sys.exit(0)

try:
    objects = json.loads(run("busctl", "--system", "--json=short", "call", "org.freedesktop.UDisks2", UD,
                             "org.freedesktop.DBus.ObjectManager", "GetManagedObjects"))["data"][0]
except (ValueError, KeyError, IndexError, TypeError):
    skip("no answer from UDisks")

def prop(obj, iface, name, default):
    return objects.get(obj, {}).get("org.freedesktop.UDisks2." + iface, {}).get(name, {}).get("data", default)

nodes, candidates = {}, {}   # device node -> object; object -> disk ID as reported by Wine
for obj in objects:
    if not obj.startswith(UD + "/block_devices/"):
        continue
    for p in [prop(obj, "Block", "Device", []), *prop(obj, "Block", "Symlinks", [])]:
        nodes[path(p)] = obj
    drive = prop(obj, "Block", "Drive", "/")
    ident = prop(drive, "Drive", "Id", "")
    if ident and prop(obj, "Block", "IdUUID", "") and prop(obj, "Filesystem", "MountPoints", []) \
            and not prop(drive, "Drive", "Removable", False):
        candidates[obj] = ident
if len(set(candidates.values())) < 2:
    sys.exit(0)

# the prefix's own partition; if it is encrypted or on LVM, another one on the same disk;
# otherwise at least always the same one
source = run("findmnt", "-n", "-o", "SOURCE", "-T", sys.argv[1]).split("[")[0].strip()
target = nodes.get(source)
if target not in candidates:
    disks = [l.split()[0] for l in run("lsblk", "-s", "-n", "-r", "-o", "NAME,TYPE", source).splitlines()
             if l.split()[1:] == ["disk"]] if source.startswith("/dev/") else []
    drives = {prop(nodes.get("/dev/" + n, ""), "Block", "Drive", "") for n in disks}
    same = sorted(o for o in candidates if prop(o, "Block", "Drive", "/") in drives)
    target = same[0] if same else min(candidates, key=lambda o: (candidates[o], o))
want = "".join(candidates[target].split())

run("wineserver", "-p15")   # keep this Wine session alive until PhotoLab has started in it
run("wine", "wmic", "diskdrive", "get", "index", timeout=90)   # start it
seen = ""
for _ in range(5):
    run("busctl", "--system", "emit", target, "org.freedesktop.DBus.Properties", "PropertiesChanged",
        "sa{sv}as", "org.freedesktop.UDisks2.Block", "0", "0")
    time.sleep(1)
    rows = ["".join(l.split()) for l in run("wine", "wmic", "diskdrive", "get", "serialnumber", timeout=30).splitlines()]
    rows = [r for r in rows if r][1:]   # without the header; the first disk is C:
    seen = rows[0] if rows else ""
    if seen == want:
        sys.exit(0)
if not seen:
    skip("Wine didn't answer")
print(f"C: should be on {want}, but Wine reports {seen}", file=sys.stderr)
sys.exit(1)
PY
}

install_user_config_fixer() {
    cat > "$LIBDIR/fix-user-config.py" <<'PY'
"""Enforces PhotoLab user settings needed under Wine (run at every start).

- UseWindowsMLAccelerationWhenAvailable=False: PhotoLab then uses ONNX Runtime for AI.
  The other engine (WinML) loads its models through a WinRT API that Wine lacks
  (RandomAccessStreamReference.CreateFromStream), and RAW files no longer display (0x80004001).
- PrefsLanguage: only when the file is created (a later choice made in PhotoLab is kept).

Usage: fix-user-config.py <WINEPREFIX> [language]
"""
import glob, os, re, sys

prefix = sys.argv[1]
lang = sys.argv[2] if len(sys.argv) > 2 else "en-US"
user = os.environ.get("USER") or os.getlogin()
exes = glob.glob(os.path.join(prefix, "drive_c/Program Files/DxO/DxO PhotoLab */DxO.PhotoLab.exe"))
if not exes:
    sys.exit(0)
data = open(exes[0], "rb").read()
m = re.search("ProductVersion\0".encode("utf-16-le") + rb"(?:\0\0)*((?:[^\0]\0)+)", data)
version = m.group(1).decode("utf-16-le").split("+")[0]

TYPE = ("System.Configuration.ClientSettingsSection, System, Version=4.0.0.0, Culture=neutral, "
        "PublicKeyToken=b77a5c561934e089")
EMPTY = ('<?xml version="1.0" encoding="utf-8"?>\n<configuration>\n  <configSections>\n'
         '    <sectionGroup name="userSettings">\n    </sectionGroup>\n  </configSections>\n'
         '  <userSettings>\n  </userSettings>\n</configuration>\n')

def setting(name, value):
    return (f'      <setting name="{name}" serializeAs="String">\n'
            f'        <value>{value}</value>\n      </setting>\n')

def ensure(text, section, name, value, override):
    if not re.search(rf'<section\b[^>]*\bname="{re.escape(section)}"', text):
        decl = (f'      <section name="{section}" type="{TYPE}" '
                f'allowExeDefinition="MachineToLocalUser" requirePermission="false" />\n')
        text = text.replace("    </sectionGroup>", decl + "    </sectionGroup>", 1)
    sec = re.search(rf"<{re.escape(section)}>(.*?)</{re.escape(section)}>", text, re.S)
    if not sec:
        block = f"    <{section}>\n{setting(name, value)}    </{section}>\n"
        return text.replace("  </userSettings>", block + "  </userSettings>", 1)
    body = sec.group(1)
    cur = re.search(rf'<setting name="{name}" serializeAs="String">\s*<value>(.*?)</value>', body, re.S)
    if cur is None:
        body += setting(name, value)
    elif override and cur.group(1) != value:
        body = body[:cur.start(1)] + value + body[cur.end(1):]
    return text[:sec.start(1)] + body + text[sec.end(1):]

local = os.path.join(prefix, "drive_c/users", user, "AppData/Local/DxO")
dirs = glob.glob(os.path.join(local, "DxO.PhotoLab.exe_StrongName_*")) or \
    [os.path.join(local, "DxO.PhotoLab.exe_StrongName_addo3jomrfkt2faiwwfxxb444r1xfvlh")]
for d in dirs:
    path = os.path.join(d, version, "user.config")
    new = not os.path.exists(path)
    text = EMPTY if new else open(path, encoding="utf-8-sig").read()
    out = ensure(text, "DxO.PhotoLab.Common.Properties.Settings",
                 "UseWindowsMLAccelerationWhenAvailable", "False", override=True)
    if new:
        out = ensure(out, "DxO.PhotoLab.Settings.Properties.Settings", "PrefsLanguage", lang, override=False)
    if out != text:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        open(path, "w", encoding="utf-8").write(out)
PY
}

step_user_settings() {
    install_user_config_fixer
    python3 -I "$LIBDIR/fix-user-config.py" "$PREFIX" "$DXO_LANG"
}

remove_wine_associations() {
    # File types Wine registered for this prefix (before winemenubuilder was disabled): they start
    # the system's Wine, which would convert the prefix to its own version
    local apps="$HOME/.local/share/applications" f n=0
    for f in "$apps"/wine-extension-*.desktop "$apps"/wine-protocol-*.desktop; do
        [[ -f "$f" ]] || continue
        grep -qF "\"WINEPREFIX=$PREFIX\"" "$f" || continue
        rm -f "$f"; n=$((n + 1))
    done
    if (( n > 0 )); then
        log "  removed $n file associations made by Wine"
        update-desktop-database "$apps" 2>/dev/null || true
    fi
}

step_launcher() {
    remove_wine_associations
    install_user_config_fixer
    install_dxcore_patcher
    install_disk_pinner
    local vk="" winepath_line="" name
    if [[ -f /usr/share/vulkan/icd.d/nvidia_icd.json ]]; then
        # otherwise llvmpipe (software GPU) is seen first and used as the "WARP" device by the AI engine
        vk='export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/nvidia_icd.json'
    else
        local gpu icd
        gpu=$(amd_gpu || true); icd=$(amd_icd || true)
        [[ -n "$gpu" && -n "$icd" ]] || die "no AMD card or no radeon_icd*.json found (package mesa-vulkan-drivers?)"
        # only Mesa's AMD driver (hides llvmpipe), and of its devices only this card ("!": hide the
        # integrated GPU, which uses the same driver)
        vk="export VK_DRIVER_FILES=$icd
export MESA_VK_DEVICE_SELECT='${gpu%% *}!'"
        log "  AMD card ${gpu%% *}, Vulkan driver $icd"
    fi
    [[ $USE_SYSTEM_WINE -eq 0 ]] && winepath_line="export PATH=\"$WINE_DIR/bin:\$PATH\""
    name=$(basename "$(appdir)")
    mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications"
    cat > "$HOME/.local/bin/dxo-photolab" <<EOF
#!/bin/bash
# DxO PhotoLab launcher (generated by install-dxo-photolab.sh $SCRIPT_VERSION)
$winepath_line
export WINEPREFIX="$PREFIX"
export WINEDEBUG=-all DXVK_LOG_LEVEL=none VKD3D_DEBUG=none
$vk
# Wine must not register file types: a double-click would open this prefix with the system's Wine
export WINEDLLOVERRIDES="winemenubuilder.exe=d\${WINEDLLOVERRIDES:+;\$WINEDLLOVERRIDES}"
# Is Wine already running in this prefix? Only its own wineserver counts, not one of a Proton game
# (Wine names a wineserver's working directory after the prefix's device and inode).
COLD=1; SERVER="\$(printf 'server-%x-%x' \$(stat -Lc '%d %i' "\$WINEPREFIX"))"
for P in \$(pgrep -u "\$(id -u)" -x wineserver); do
    case "\$(readlink "/proc/\$P/cwd")" in */"\$SERVER") COLD= ;; esac
done
# Kerberos: with a valid ticket, Wine's Kerberos -> NTLM negotiation fails
# (SEC_E_BUFFER_TOO_SMALL) and export hangs. Empty cache: NTLM directly.
export KRB5CCNAME="FILE:$PREFIX/.no-kerberos-ccache"
# WebView2: no Chromium sandbox under Wine, and software rendering (no DirectComposition)
export WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="--no-sandbox --disable-gpu --disable-gpu-compositing"
python3 -I "$LIBDIR/fix-user-config.py" "\$WINEPREFIX" "$DXO_LANG" || true
APP="\$(ls -d "\$WINEPREFIX/drive_c/Program Files/DxO/DxO PhotoLab "* | head -1)"
# Wine changed? Redo the patched dxcore.dll (or remove it: PhotoLab falls back to the CPU
# rather than using a DLL from another Wine version).
SRC="\$(dirname "\$(dirname "\$(readlink -f "\$(command -v wine)")")")/lib/wine/x86_64-windows/dxcore.dll"
if [ -f "\$SRC" ] && [ "\$(sha256sum < "\$SRC")" != "\$(cat "$LIBDIR/dxcore.src.sha256" 2>/dev/null)" ]; then
    if python3 -I "$LIBDIR/patch_dxcore.py" "\$SRC" "\$APP/dxcore.dll.new" >/dev/null 2>&1; then
        mv -f "\$APP/dxcore.dll.new" "\$APP/dxcore.dll"
        sha256sum < "\$SRC" > "$LIBDIR/dxcore.src.sha256"
    else
        rm -f "\$APP/dxcore.dll" "\$APP/dxcore.dll.new"
        notify-send "DxO PhotoLab" "Wine changed: GPU acceleration disabled (run install-dxo-photolab.sh --redo gpu-dxcore)" 2>/dev/null || true
    fi
fi
# Several disks: make Wine report the one C: is on, or PhotoLab's licence ID can change.
disk_ok() { [ -n "\$DXO_SKIP_DISK_CHECK" ] || MSG="\$(python3 -I "$LIBDIR/pin-disk.py" "\$WINEPREFIX" 2>&1)"; }
disk_ok; OK=\$?
# Wine's drive service can die while its session stays open (Edge's updater keeps it open after
# PhotoLab is closed). Wine then reports WINEHDISK until the session is restarted. Only do that
# if nothing of PhotoLab is running.
if [ "\$OK" != 0 ] && [ -z "\$COLD" ] && ! pgrep -u "\$(id -u)" -f 'DxO.*\.exe' >/dev/null; then
    wineserver -k; timeout 20 wineserver -w; COLD=1
    disk_ok; OK=\$?
fi
if [ "\$OK" != 0 ]; then
    MSG="PhotoLab was not started, because it would ask to be activated again.

\$MSG

Try again, or start it anyway with: DXO_SKIP_DISK_CHECK=1 dxo-photolab"
    printf '%s\n' "\$MSG" >&2
    zenity --error --no-markup --width=520 --title="DxO PhotoLab" --text="\$MSG" 2>/dev/null \\
        || notify-send -u critical "DxO PhotoLab" "\$MSG" 2>/dev/null || true
    exit 1
fi
# Cold start: let Wine's drive service come up first, or the folder list stays empty.
if [ -n "\$COLD" ]; then
    wineserver -p60; wine cmd /c "dir C:\\ & dir Z:\\ " >/dev/null 2>&1; sleep "\${DXO_WARMUP:-10}"
fi
cd "\$APP" && exec wine DxO.PhotoLab.exe "\$@"
EOF
    chmod +x "$HOME/.local/bin/dxo-photolab"
    # PhotoLab's icon: the 256 px version is a PNG in DxO.PhotoLab.exe's resources
    local icon=wine ico="$WORK/icon" f
    rm -rf "$ico"
    7z e -y -o"$ico" "$(appdir)/DxO.PhotoLab.exe" '.rsrc/ICON/*' >/dev/null 2>&1 || true
    for f in "$ico"/*; do
        if [[ "$(head -c 4 "$f" 2>/dev/null | od -An -tx1 | tr -d ' \n')" == 89504e47 ]]; then
            install -Dm644 "$f" "$HOME/.local/share/icons/hicolor/256x256/apps/dxo-photolab.png"
            icon=dxo-photolab
            break
        fi
    done
    # StartupWMClass: class of Wine's windows (the exe name), so the panel groups them under the entry
    cat > "$HOME/.local/share/applications/dxo-photolab.desktop" <<EOF
[Desktop Entry]
Name=$name
Comment=RAW photo processing (Wine)
Exec=$HOME/.local/bin/dxo-photolab
Type=Application
Categories=Graphics;Photography;
Icon=$icon
StartupWMClass=dxo.photolab.exe
EOF
}

# ---------------------------------------------------------------- main
if [[ -z "$SETUP" ]]; then
    dl=$(xdg-user-dir DOWNLOAD 2>/dev/null || true)
    SETUP=$(ls "$PWD"/DxO_PhotoLab*Setup*.exe ${dl:+"$dl"/DxO_PhotoLab*Setup*.exe} \
               "$HOME"/Downloads/DxO_PhotoLab*Setup*.exe "$HOME"/Téléchargements/DxO_PhotoLab*Setup*.exe \
               2>/dev/null | head -1 || true)
fi

log "install-dxo-photolab.sh $SCRIPT_VERSION"
log "Log: $LOG"
log "Prefix: $PREFIX"
log "Installer: ${SETUP:-(not found)}"
log "Wine: $([[ $USE_SYSTEM_WINE -eq 1 ]] && echo "system" || echo "private copy in $WINE_DIR")"
log "PhotoLab language: $DXO_LANG"
log "Interface DPI: ${DXO_DPI:-unchanged}"

if [[ -d "$PREFIX" && ! -d "$MARK" ]]; then
    die "$PREFIX already exists and wasn't created by this script: delete it or use --prefix"
fi

IFS=',' read -r -a redo_list <<< "$REDO"
for s in "${redo_list[@]}"; do
    [[ -n "$s" ]] && rm -f "$MARK/$s.done"
done

[[ $DO_SYSTEM -eq 1 ]] && step_system
if [[ $USE_SYSTEM_WINE -eq 0 ]]; then
    install_local_wine
    export PATH="$WINE_DIR/bin:$PATH" WINE="$WINE_DIR/bin/wine" WINESERVER="$WINE_DIR/bin/wineserver"
fi
check_tools

run_step prefix          step_prefix
run_step dotnet48        step_dotnet48
run_step vcrun2022       step_vcrun2022
run_step winetricks-misc step_winetricks_misc
run_step photolab        step_photolab
run_step webview2        step_webview2
run_step dxvk-vkd3d      step_dxvk_vkd3d
run_step gpu-dxcore      step_gpu_dxcore
run_step winml           step_winml
run_step ui              step_ui
run_step gpu-ui          step_gpu_ui
run_step tahoma          step_tahoma
run_step multimon        step_multimon
run_step patch-bootstrap step_patch_bootstrap
run_step patch-codepack  step_patch_codepack
run_step patch-dpi       step_patch_dpi
run_step patch-mscms     step_patch_mscms
run_step user-settings   step_user_settings
if [[ $DO_LAUNCHER -eq 1 ]]; then
    run_step launcher    step_launcher
fi

wineserver -k || true
log "Installation finished."
[[ $DO_LAUNCHER -eq 1 ]] && log "Start: menu entry \"$(basename "$(appdir)")\" or ~/.local/bin/dxo-photolab"
exit 0
