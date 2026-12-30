# DxO PhotoLab on Linux (Wine)

`install-dxo-photolab.sh` installs DxO PhotoLab under Wine on Ubuntu or Linux Mint, with all the fixes it needs.

> **Tested upstream:** Ubuntu 26.04 LTS, NVIDIA GeForce RTX 5070 Ti (driver 580), Wine Staging 11.19, DxO PhotoLab 9.13.1.
> **Tested in this fork:** Linux Mint 27, Lenovo laptop with AMD Radeon 780M and NVIDIA GeForce RTX 4060 Laptop GPU, private Wine Staging 11.19, DxO PhotoLab 10.4.
> **AMD tested:** Kubuntu 26.04 LTS (KDE Plasma, Wayland), Radeon RX 9070 XT and the integrated GPU of a Ryzen 7 9700X, five monitors, private Wine Staging 11.19, DxO PhotoLab 10.4.

This is a fork of [Furlot/Dxo-Photolab-Wine](https://github.com/Furlot/Dxo-Photolab-Wine) with the fixes from [chawkinsuf/Dxo-Photolab-Wine](https://github.com/chawkinsuf/Dxo-Photolab-Wine) (`concrt140`, Kerberos, menu icon). Changes in this fork:

- Linux Mint support: the WineHQ repository is chosen by `UBUNTU_CODENAME`, and an existing WineHQ repository is reused.
- A private copy of Wine Staging 11.19 by default (see below), so the system Wine can be updated.
- PhotoLab 10: names follow the installed version, the installer edit tolerates changed MSI actions, and missing files stop the script with a clear message.
- The UI language follows the desktop locale (`de-DE`, `fr-FR`, `es-ES`, `it-IT`, `ja-JP`, otherwise `en-US`).
- English comments, messages and documentation.

PhotoLab isn't supported by DxO under Linux. Don't report problems with this setup to DxO.

The script's version is shown by `./install-dxo-photolab.sh --version`, at the top of the log and in the launcher's header comment. Please include it when you report a problem. Releases are tagged `vX.Y.Z`: the major number changes when a new prefix is needed, the minor number with new steps or options, the last number with fixes. See [Changes](#changes).

## What works

| Feature | State |
|---|---|
| Installation, start, user interface | ✅ |
| Displaying, editing and exporting RAW files | ✅ |
| AI acceleration on the GPU (ONNX Runtime + DirectML) and OpenCL | ✅ |
| "DxO Hub" window (news and tips, WebView2) | ⚠️ works, but can stay blank when first opened: close it and open it again from the menu |
| Licence stays activated with several disks | ✅ (see [Activation and disks](#activation-and-disks)) |
| Display colour profile | ⚠️ sRGB by default, one profile for all screens (see [Display colour profile](#display-colour-profile-patch-mscms)). With `--system-wine`, "The current device's ICC profile is invalid" appears at start: harmless, click OK. |
| AMD cards (AI masks, DeepPRIME 3 and XD3 on the GPU) | ✅ tested on an RX 9070 XT (see [AMD cards](#amd-cards)) |
| PhotoLab 10.4: AI masks, DeepPRIME 3 and XD3 on the GPU | ✅ (see [Speed](#speed) and [Laptops with two GPUs](#laptops-with-two-gpus)) |

### Speed

Measured with PhotoLab 10.4 on an RTX 4060 Laptop GPU, same files and settings, power modes not compared:

| Export | Wine | Windows |
|---|---|---|
| 16 MP ORF, DeepPRIME 3 | 12 s | 10 s |
| High-resolution ARW, DeepPRIME XD3 | 41 s | 20 s |

DeepPRIME 3 runs at almost native speed. DeepPRIME XD3 takes about twice as long, although the GPU is fully busy, probably because vkd3d-proton translates some of the operations its heavier network uses less efficiently than native DirectML drivers.

### AMD cards

The script uses an AMD card when no NVIDIA driver is found. If there are several, for example a Radeon next to a Ryzen's integrated GPU, it picks the one with the most video memory. The launcher then shows Wine only Mesa's AMD driver and, through `MESA_VK_DEVICE_SELECT`, only this card. `nvtop` shows which GPU works during an export.

On an RX 9070 XT, a batch of 11 images with DeepPRIME XD3 took 5.9 s per image. vkd3d-proton 3.2 was no faster (6.0 s), and the images were identical, so 3.0.1 stays the default.

After changing the graphics card: `./install-dxo-photolab.sh --skip-system --redo gpu-dxcore,launcher`.

OpenCL through Mesa's rusticl isn't used: it made PhotoLab worse in a test.

### Laptops with two GPUs

PhotoLab lists the GPU as **"ATI Radeon HD 5600 Series"**. That's the placeholder name Wine's OpenGL layer gives a GPU it doesn't recognise: OpenGL runs on the integrated GPU (here an AMD Radeon 780M), and PhotoLab takes its list of GPUs from that layer. The AI computation itself runs through Vulkan, which the launcher limits to the NVIDIA card, so select that entry: `nvidia-smi dmon -s u` shows the NVIDIA card at full load during exports. Routing OpenGL to the NVIDIA card as well (PRIME render offload) might fix the name, but hasn't been tested.

### Known problem

Once, after two exports, the processing engine stopped answering: the next image stayed on "Full preview in progress", and PhotoLab hung on exit. Ending Wine and starting PhotoLab again fixed it. If it happens again, the end of `DopCor.txt` (see [Troubleshooting](#troubleshooting)) shows where it stopped.

## Requirements

- Ubuntu 26.04 or a distribution based on it (Linux Mint 27), and an account with `sudo`.
- A GPU with a working Vulkan driver. Tested with NVIDIA's proprietary driver and with Mesa on AMD.
- The PhotoLab installer `DxO_PhotoLab*_Setup.exe`, downloaded from DxO's website. The trial version is fine.
- About 6 GB of disk space and an Internet connection.

### Packages

The script installs them itself. With `--skip-system`, install them by hand:

```bash
sudo apt install -y winbind cabextract 7zip zstd unzip curl binutils python3-venv
```

| Package | Purpose |
|---|---|
| `winbind` | Provides `ntlm_auth`. Without it, PhotoLab can't talk to its export engine, and export never finishes. |
| `cabextract` | Used by winetricks (.NET, fonts). |
| `7zip` | Extracts the PhotoLab installer. |
| `zstd`, `unzip` | Unpack vkd3d-proton and the fonts. |
| `curl` | Downloads. |
| `binutils` | The `strings` command, used to list the WinML classes. |
| `python3-venv` | Isolated Python environment for `fonttools` (font preparation). |

NVIDIA: the driver must already be installed, with its Vulkan and OpenCL libraries. AMD: Mesa's Vulkan driver (`mesa-vulkan-drivers`) is enough.

### Wine

PhotoLab needs **Wine Staging 11.19** from the official WineHQ repository. The distribution's `wine` package doesn't work. The `dxcore.dll` patch checks Wine's original bytes, so it only applies to WineHQ's 11.19 build: other versions, and other builds of 11.19, are refused.

**Default: private copy.** The script downloads WineHQ's Wine Staging 11.19 packages with `apt-get download` (apt checks their signatures), unpacks them into `~/.local/share/dxo-photolab/wine-11.19` without installing them, and the launcher uses that copy. The system Wine is left alone and can be updated. The copy uses the system's libraries, so a WineHQ Wine (any version) must be installed; if none is, the system step installs the current `winehq-staging`.

**`--system-wine`:** installs `winehq-staging=11.19` system-wide, as upstream did, and holds it with `apt-mark hold`.

The private copy runs fine from its own folder. If the script ever stops with "private Wine doesn't run", use `--system-wine`.

Notes on WineHQ's packages:
- For Ubuntu 26.04, WineHQ ships Wine as a single `wine-staging` package (older releases split it into `wine-staging-amd64` and `wine-staging-i386`). The script downloads whichever exist.
- WineHQ keeps older versions in its repository (11.19 was still there with 12.0 in release candidates). Check with `apt policy wine-staging | grep 11.19`.
- A Linux Mint upgrade can replace WineHQ's Wine with the distribution's. The system step then installs WineHQ's again, removing the distribution's `wine` and `wine64` in the same transaction, so apt can't pull in another WineHQ branch for `winetricks`.
- The system step uses `apt-get` with input from `/dev/null`. With Mint's `apt` wrapper and a terminal, apt was stopped by job control at the end of each run and hung until it received `SIGCONT`.

To set up the WineHQ repository by hand (`resolute` is Ubuntu 26.04's codename; on Mint, use `UBUNTU_CODENAME` from `/etc/os-release`):

```bash
sudo mkdir -pm755 /etc/apt/keyrings
sudo curl -fsSL -o /etc/apt/keyrings/winehq-archive.key https://dl.winehq.org/wine-builds/winehq.key
sudo curl -fsSL -o /etc/apt/sources.list.d/winehq-resolute.sources \
    https://dl.winehq.org/wine-builds/ubuntu/dists/resolute/winehq-resolute.sources
sudo dpkg --add-architecture i386
sudo apt update
```

## Installation

Download [`install-dxo-photolab.sh`](https://github.com/rschr/DxO-PhotoLab-Wine/releases/latest/download/install-dxo-photolab.sh) from the latest release, or clone this repository.

Run the script in a **real terminal**, because `sudo` must be able to ask for the password. In the folder with the script:

```bash
chmod +x install-dxo-photolab.sh   # needed once after a download
./install-dxo-photolab.sh --setup ~/Downloads/DxO_PhotoLab10_Setup.exe
```

Installation takes 20 to 40 minutes. Installer windows (.NET, PhotoLab, WebView2) open and close by themselves: there's nothing to click.

Afterwards, start PhotoLab from the application menu (**DxO PhotoLab 10**, or whichever version is installed) or with `~/.local/bin/dxo-photolab`.

### Options

| Option | Effect |
|---|---|
| `--setup FILE` | PhotoLab installer. By default, the script looks in the current folder and the Downloads folder. |
| `--prefix DIR` | Wine prefix to create (default: `~/.wine-dxo`). |
| `--system-wine` | Use a system-wide Wine Staging 11.19 instead of a private copy. |
| `--wine-dir DIR` | Where the private Wine goes (default: `~/.local/share/dxo-photolab/wine-11.19`). |
| `--skip-system` | Don't touch the system (no `sudo`): the WineHQ repository and the packages must already be there. |
| `--no-launcher` | Create neither the launcher nor the menu entry. |
| `--redo a,b,c` | Run finished steps again. |
| `--version` | Show the script version. |

Versions can be changed with environment variables: `WINE_VERSION` (11.19), `VKD3D_VERSION` (3.0.1), `DXVK_VERSION` (3.1.1) and `DXO_LANG` (from the locale). `DXO_DPI` sets the size of PhotoLab's interface (see `patch-dpi`).

Each finished step is marked in `<prefix>/.dxo-install/`. If the script stops, run it again: it resumes where it stopped.

The log is in `~/.cache/dxo-photolab-install/install.log`.

## Fixes applied

### Windows components

| Step | Content |
|---|---|
| `prefix` | 64-bit Wine prefix `~/.wine-dxo`. |
| `dotnet48` | .NET Framework 4.8 (winetricks). |
| `vcrun2022` | Visual C++ 2022 runtimes x86 and x64, downloaded from Microsoft. `concrt140` is forced to the native DLL (`HKCU\Software\Wine\DllOverrides`): Wine's lacks `Concurrency::details::_Concurrent_queue_iterator_base_v4`, and images stay on "Loading, please wait...". |
| `winetricks-misc` | `d3dcompiler_47`, `corefonts`, Windows 11 mode, version 24H2 (build 26100) in the registry. |
| `webview2` | Microsoft Edge WebView2 Runtime, standalone version. |
| `dxvk-vkd3d` | vkd3d-proton 3.0.1 (DirectX 12) and DXVK 3.1.1 (DirectX 9 to 11). `msedgewebview2.exe` keeps Wine's builtin DirectX DLLs: DXVK doesn't support the composition WebView2 uses. |

### PhotoLab installation

| Step | Fix |
|---|---|
| `photolab` | The MSI is extracted from the installer and installed directly. Before that, the actions `CheckWindowsAppSDKRuntime` and `SetIsWebView2RuntimeRequired` are disabled: the first fails under Wine, and WebView2 is installed separately. A missing action only gives a warning, and any other action about the App SDK or WebView2 is listed, to help if a new PhotoLab version fails to install. The installed version is logged. |

### GPU and AI

| Step | Fix |
|---|---|
| `gpu-dxcore` | A patched copy of Wine's `dxcore.dll` is put in PhotoLab's folder and loaded as a native DLL. In it, `IsAttributeSupported` answers "yes", unknown properties are 0, and `QueryState`/`SetState` handle the video memory budget. The reported video memory is set to the card's (`HKCU\Software\Wine\Direct3D\VideoMemorySize`, read with `nvidia-smi`, or from the kernel for AMD cards). Without this, PhotoLab offers only the CPU for AI, and OpenCL is unavailable. |
| `winml` | The WinRT classes of `Microsoft.AI.MachineLearning.dll` are declared in the registry (`HKLM\SOFTWARE\Microsoft\WindowsRuntime\ActivatableClassId`). |
| `patch-bootstrap` | `Microsoft.WindowsAppRuntime.Bootstrap.dll` is patched so `MddBootstrapInitialize*` report success (the Windows App SDK can't initialise under Wine). The original is kept as `.orig`. |
| `user-settings` | In `user.config`, `UseWindowsMLAccelerationWhenAvailable=False`, and the language when the file is created. With `patch-bootstrap`, this makes PhotoLab use **ONNX Runtime** for AI. The other engine, WinML, can't load its models under Wine, and RAW files no longer display (error `0x80004001`). |

### Interface and exit

| Step | Fix |
|---|---|
| `ui` | ClearType smoothing on. The Selawik font, renamed "Segoe UI", replaces Windows' interface font. |
| `gpu-ui` | On AMD, PhotoLab's interface is drawn on the GPU instead of one CPU core. Moving an image at 100 % is much smoother: 83 instead of 29 frames per second on a Radeon RX 9070 XT. Menus would be black ([Wine bug 60173](https://bugs.winehq.org/show_bug.cgi?id=60173)), so the private Wine's `winex11.so` is patched as proposed there. The original is kept as `.orig`. With another Wine build, with `--system-wine` and on NVIDIA (not tested), the interface stays on the CPU. `DXO_UI_GPU=1` turns it on for NVIDIA, `DXO_UI_GPU=0` turns it off: `DXO_UI_GPU=0 ./install-dxo-photolab.sh --skip-system --redo gpu-ui`. |
| `tahoma` | Wine's Tahoma contains bitmap glyphs for small sizes, which look jagged and badly spaced at 100 %. They are removed, so the outlines are used. A real Tahoma is left alone. The original is kept as `.orig`. Not with `--system-wine`. |
| `multimon` | Sets `EnableMultiMonitorDisplayClipping=true` in `DxO.PhotoLab.exe.config` ([Microsoft's documentation](https://learn.microsoft.com/dotnet/framework/migration-guide/mitigation-wpf-window-rendering)). A maximised window reaches a few pixels onto neighbouring monitors, and WPF then draws the whole window once per monitor. The original is kept as `.orig`. `python3 ~/.local/share/dxo-photolab/multimon-clipping.py --revert` undoes it. |
| `patch-codepack` | In `Microsoft.WindowsAPICodePack.dll`, `UnregisterApplicationRecovery` no longer does anything: `kernel32!UnregisterApplicationRecoveryCallback` doesn't exist in Wine, and PhotoLab crashed on exit. The change is made with Mono.Cecil, using a .NET 8 SDK downloaded into the cache. The original is kept as `.orig`. |
| `patch-dpi` | In the manifest embedded in `DxO.PhotoLab.exe`, DPI awareness "per monitor" becomes "system". The original is kept as `.orig`. With `DXO_DPI` set, the DPI is written to both places Wine reads it from (`HKCU\Control Panel\Desktop` and `HKLM\System\CurrentControlSet\Hardware Profiles\Current\Software\Fonts`, value `LogPixels`). See below. |
| `patch-mscms` | In the private Wine's `mscms.dll`, the three functions PhotoLab uses to find the display's colour profile (`WcsGetUsePerUserProfiles`, `WcsGetDefaultColorProfileSize`, `WcsGetDefaultColorProfile`) name the file `DxO Display.icm`. Wine doesn't implement them, and PhotoLab reported an invalid ICC profile at every start. The original is kept as `.orig`. Not with `--system-wine`. See below. |

#### Interface size (`patch-dpi`)

PhotoLab declares per-monitor DPI awareness. Wine has no per-monitor DPI and reports 96 dpi for every screen, whatever DPI is set in `winecfg`. So PhotoLab stays at 100 %: only the splash screen, shown before PhotoLab sets its DPI mode, gets larger. With "system" awareness, PhotoLab uses the prefix's DPI and draws its interface at that size itself, so it stays sharp. (Forcing it to "DPI-unaware" in Wine would make it larger too, but by upscaling the whole window, image preview included, which blurs it.)

The DPI applies to the whole prefix, so all screens get the same size. To set or change it (96 = 100 %, 120 = 125 %, 144 = 150 %, 192 = 200 %):

```bash
DXO_DPI=144 ./install-dxo-photolab.sh --skip-system --redo patch-dpi
```

Without `DXO_DPI`, the step only edits the manifest and leaves the DPI as it is (Wine's default is 96).

#### Display colour profile (`patch-mscms`)

`DxO Display.icm` starts as a copy of Wine's sRGB profile. That fits screens with roughly the sRGB colour range. On a wide-gamut screen, colours look too saturated with it. If you have a profile for your screen, for example one made with DisplayCAL, copy it over this file and restart PhotoLab:

```bash
cp my-display.icc ~/.wine-dxo/drive_c/windows/system32/spool/drivers/color/"DxO Display.icm"
```

The profile applies to all screens. Don't do this if your desktop already converts the whole screen's colours with that profile, or they are corrected twice. The script never overwrites an existing `DxO Display.icm`.

### Launcher `~/.local/bin/dxo-photolab`

| Setting | Reason |
|---|---|
| `PATH=…/wine-11.19/bin:$PATH` | Use the private Wine copy (not with `--system-wine`). |
| `VK_DRIVER_FILES=…/nvidia_icd.json` | Let Wine see only the NVIDIA card. Otherwise `llvmpipe` (a software GPU) is used by the AI engine. On laptops with two GPUs, this also hides the integrated one. |
| `VK_DRIVER_FILES=…/radeon_icd.json`, `MESA_VK_DEVICE_SELECT=1002:…!` | The same for AMD: only Mesa's AMD driver, and of its GPUs only the chosen one. |
| Warm-up | On a cold start (no Wine running in this prefix), Wine gets 10 s to set up its drives before PhotoLab starts, or the folder list can stay empty. `DXO_WARMUP=5` changes the time. |
| `WINEDLLOVERRIDES=winemenubuilder.exe=d` | Keeps Wine from registering file types (`.xaml`, `.reg` and others). Its entries would open the files in PhotoLab's prefix with the system's Wine, which would convert the prefix. The step `launcher` removes entries that point to this prefix. |
| `KRB5CCNAME=FILE:~/.wine-dxo/.no-kerberos-ccache` | Empty Kerberos cache (the file doesn't exist). With a valid Kerberos ticket (`klist`), Wine tries Kerberos for `host/localhost`, then the fallback to NTLM fails (`SEC_E_BUFFER_TOO_SMALL`): PhotoLab can't reach its export engine, and export hangs. Without a ticket, Wine uses NTLM directly. |
| `WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="--no-sandbox --disable-gpu --disable-gpu-compositing"` | WebView2's browser crashes under Wine without these options. |
| `fix-user-config.py` | Sets `UseWindowsMLAccelerationWhenAvailable=False` again at every start. |
| `dxcore.dll` check | If Wine changed, the launcher redoes the patched copy. If the patch no longer applies, it removes it and shows a notification: PhotoLab then uses the CPU. |
| `pin-disk.py` | With several disks, makes Wine report the one `C:` is really on, so the licence stays activated. See below. |

#### Activation and disks

PhotoLab's licence is bound to an ID (logged as `Host ID` in `DxO.PhotoLab.txt`) that contains the serial number of `C:`'s disk. Wine 11.19 doesn't determine that disk correctly: `C:` gets the serial of whichever fixed disk with a mounted partition Wine processed last. With several such disks the serial can change, and PhotoLab asks to be activated again ("License does not belong to this device" in the log).

Before each start, `pin-disk.py` sends a UDisks change signal, without any actual change, for the partition the prefix is on. Wine then processes that disk last. The script checks what Wine reports, and if it is still another disk, the launcher shows a message instead of starting PhotoLab. This needs no root rights and takes a few seconds. With only one fixed disk, it does nothing. If the prefix is on an encrypted or LVM volume, another mounted partition on the same disk is used, or, if there is none, always the same one of the others.

Always start PhotoLab with the launcher or its menu entry. `DXO_SKIP_DISK_CHECK=1 dxo-photolab` starts it without this check.

If Wine reports `WINEHDISK`, its drive service has died while the Wine session stayed open. The launcher then restarts the session, unless PhotoLab is still running.

The menu entry uses PhotoLab's own icon and `StartupWMClass=dxo.photolab.exe`, so the panel groups PhotoLab's windows under a pinned launcher.

## Updates

**This script, from 1.0.0:** [download](https://github.com/rschr/DxO-PhotoLab-Wine/releases/latest/download/install-dxo-photolab.sh) the new version, close PhotoLab and run it once. It adds the new steps and renews the launcher:

```bash
chmod +x install-dxo-photolab.sh
./install-dxo-photolab.sh --skip-system --redo launcher
```

If you have several disks, PhotoLab may ask to be activated **one more time** afterwards, if it was last activated while Wine reported the wrong disk. If you have no activation left, free the old one in your DxO account first.

**PhotoLab:** the update's installer replaces the patched files. Run the script again. The patch steps recognise a file they've already patched and leave it alone; an updated file becomes the new `.orig` before it's patched.

```bash
./install-dxo-photolab.sh --skip-system --setup ~/Downloads/DxO_PhotoLab10_Setup.exe \
    --redo photolab,gpu-dxcore,winml,multimon,patch-bootstrap,patch-codepack,patch-dpi,user-settings,launcher
```

**Wine:** with the private copy, system Wine updates don't affect PhotoLab. With `--system-wine`, Wine is held at 11.19; if you release it and the notification "GPU acceleration disabled" appears, the new Wine is no longer compatible with `patch_dxcore.py`.

## Troubleshooting

| Symptom | Where to look / what to do |
|---|---|
| Error in PhotoLab | `~/.wine-dxo/drive_c/users/$USER/AppData/Local/DxO/DxO PhotoLab */Logs/DxO.PhotoLab.txt` |
| Export hangs | Same folder, `DopCor.txt`. Check `which ntlm_auth` (package `winbind`). If `DxO.PhotoLab.txt` contains "Unable to contact DopCor instance" and `klist` shows a ticket: launcher made before this fix, `./install-dxo-photolab.sh --skip-system --redo launcher`. |
| GPU missing from the preferences | Check that `dxcore.dll` is in PhotoLab's folder, then `./install-dxo-photolab.sh --skip-system --redo gpu-dxcore`. |
| PhotoLab asks to be activated again; "License does not belong to this device" in `DxO.PhotoLab.txt` | See [Activation and disks](#activation-and-disks). With a launcher made before 1.1.0: `./install-dxo-photolab.sh --skip-system --redo launcher`. |
| "The current device's ICC profile is invalid" at start | `./install-dxo-photolab.sh --skip-system --redo patch-mscms` (not with `--system-wine`). If you replaced `DxO Display.icm`, PhotoLab doesn't accept that file: delete it and run the same command. |
| Images stuck on "Loading, please wait..." | Prefix installed before this fix: `./install-dxo-photolab.sh --skip-system --redo vcrun2022`. |
| Installation fails (PhotoLab 10) | Look for "MSI action left active" warnings in the log, and in `~/.cache/dxo-photolab-install/setup-extract/msi.log`. |
| Stutter in a maximised window with several monitors | After a PhotoLab update: `./install-dxo-photolab.sh --skip-system --redo multimon`. |
| Folder list empty after the start | Raise the warm-up time: `DXO_WARMUP=20 dxo-photolab`. |
| "no AMD card or no radeon_icd*.json found" | `sudo apt install mesa-vulkan-drivers`, then `./install-dxo-photolab.sh --skip-system --redo launcher`. |
| Wine processes stuck | `PATH=~/.local/share/dxo-photolab/wine-11.19/bin:$PATH WINEPREFIX=~/.wine-dxo wineserver -k` |

## Uninstalling

```bash
PATH=~/.local/share/dxo-photolab/wine-11.19/bin:$PATH WINEPREFIX=~/.wine-dxo wineserver -k
rm -rf ~/.wine-dxo ~/.cache/dxo-photolab-install ~/.local/share/dxo-photolab
rm -f ~/.local/bin/dxo-photolab ~/.local/share/applications/dxo-photolab.desktop \
    ~/.local/share/icons/hicolor/256x256/apps/dxo-photolab.png
# optional, with --system-wine: sudo apt-mark unhold winehq-staging wine-staging
```

## Changes

### Unreleased

- AMD cards with Mesa's Vulkan driver (RADV): the card with the most video memory is used.
- New step `multimon`: a maximised window no longer stutters with several monitors.
- New step `tahoma`: no more jagged interface text at 100 %.
- Launcher: warm-up on a cold start, so the folder list isn't empty.
- Launcher: Wine no longer registers file types that open PhotoLab's prefix with the system's Wine.
- Setup: the WineHQ key works on Ubuntu 26.04, no Mono/Gecko questions, no second menu entry, `ntsync` is enabled.

### 1.1.0 (2026-12-24)

**If you have several disks, PhotoLab may ask to be activated one more time after this update.** See [Updates](#updates).

- Launcher: with several disks, the licence no longer gets lost because Wine reports a different disk for `C:` (`pin-disk.py`).
- New step `patch-mscms`: no more "The current device's ICC profile is invalid" at start, and your own display profile can be used.

### 1.0.0 (2026-12-20)

First versioned release of this fork.

- New step `patch-dpi` and variable `DXO_DPI`: PhotoLab's interface follows the prefix's DPI.
- `patch-bootstrap`, `patch-codepack`, `patch-dpi`: already patched files are left alone, and an updated file becomes the new `.orig` before it's patched.
- `fix-user-config.py`: finds a section declaration whatever its attribute order, so a `user.config` from Windows no longer gets a duplicate declaration (PhotoLab hung on the splash screen).
- `--version`; the version is logged and written into the launcher.

## About this fork

The changes in this fork were made with the help of an AI assistant (Claude, by Anthropic)
and reviewed and tested by me on the setup listed above. Read the script before running it,
as you would with any script that uses sudo.
