# Windows 11 on iPhone Duo — Setup Log & Runbook

**Session:** 2026-12-05 · **Mac:** `~/Developer/WindowsiOS` (clone of [ammaarreshi/WindowsiOS](https://github.com/ammaarreshi/WindowsiOS) @ `0071d69`)
**Phone:** iPhone Duo (`iPhone19,4`, iOS 27.2.1, 512 GB) · UDID `YOUR-IPHONE-UDID` · CoreDevice `YOUR-COREDEVICE-ID`
**Toolchain:** macOS 27.2.1, Xcode 27.2, Homebrew

---

## Where things stand

| | Status |
|---|---|
| App | **Windows 11** (`com.example.windowsios`) installed on the phone, signed with your free Apple ID (team `YOURTEAMID`) |
| Windows | Windows 11 Pro ARM64, **build 26300**, from your ISO. Boots to the desktop on the phone: 4 vCPUs, 4,608 MB RAM, JIT on |
| Account | Local admin **Mike**, no password, logs in automatically. Computer name `IPHONE-DUO`, time zone Eastern |
| Internet | Works. NetKVM VirtIO driver installed; tested on the Mac with HTTPS to microsoft.com → `200` |
| Clock | Shows local Eastern time; the emulated RTC now uses the host's local time |
| Disk | **128 GB** virtual disk (sparse, so it only uses phone storage as Windows fills it). You extend `C:` in Disk Management |
| Signing | Free profiles last 7 days. A Mac LaunchAgent refreshes the app automatically (see **Signing refresh**) |
| Slimming | 35 background services disabled (Defender, Windows Update, Search, telemetry, Xbox). The 25 preinstalled apps were **not** removed |

---

## Handy commands

Run these from `~/Developer/WindowsiOS` on the Mac, with the phone unlocked and either plugged in or paired over Wi-Fi.

### Start Windows on the phone
```bash
./scripts/launch_on_duo.sh YOUR-IPHONE-UDID com.example.windowsios
```
This launches the app paused, attaches LLDB to bless the 384 MiB JIT region and the ledger-exempt RAM, then detaches. **Always start Windows this way.** If you tap the app icon instead, it opens without the JIT and can only offer "Enable JIT".

### See what the phone is doing
```bash
xcrun devicectl device copy from --device YOUR-IPHONE-UDID \
  --domain-type appDataContainer --domain-identifier com.example.windowsios \
  --source Documents/boot_status.txt --destination /tmp/boot_status.txt && cat /tmp/boot_status.txt
```
The app saves `Documents/latest_screen.png` as well, but only during the first 240 seconds after boot.

### Stop the app (prefer shutting Windows down from its Start menu first)
```bash
PID=$(xcrun devicectl device info processes --device YOUR-IPHONE-UDID | awk '/WindowsiOS.app\/WindowsiOS/{print $1}')
xcrun devicectl device process terminate --device YOUR-IPHONE-UDID --pid $PID
```
Killing the app while Windows is running is like pulling the power plug. Windows recovers, but the next boot is slower.

### Rebuild and reinstall the app (keeps Windows and your files)
```bash
xcodegen generate --spec ios/project.yml          # only after editing project.yml
xcodebuild -project ios/WindowsiOS.xcodeproj -scheme WindowsiOS -configuration Release \
  -destination 'id=YOUR-IPHONE-UDID' -derivedDataPath build/DerivedData \
  -allowProvisioningUpdates build
xcrun devicectl device install app --device YOUR-IPHONE-UDID \
  build/DerivedData/Build/Products/Release-iphoneos/WindowsiOS.app
```
If you changed C code in `core/`, `host/` or `devices/`, run `make -j8 all ios-lib test-core` first. Then add `clean` before `build`, because Xcode doesn't notice when `libwinvm.a` changes.

### Signing refresh
```bash
FORCE=1 scripts/refresh_signing.sh               # refresh now (Windows must be shut down, app closed)
FORCE=1 DRY_RUN=1 scripts/refresh_signing.sh     # show what it would do, change nothing
cat ~/Library/Logs/WindowsiOS-refresh.log        # history
launchctl print gui/$(id -u)/local.windowsios.refresh | grep -E "state|last exit"
launchctl bootout gui/$(id -u)/local.windowsios.refresh      # turn it off
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.windowsios.refresh.plist  # turn it on
```

### Grow the Windows disk again (example: 256 GB)
```bash
printf '256\n' > work/grow_disk_gb.txt
xcrun devicectl device copy to --device YOUR-IPHONE-UDID \
  --domain-type appDataContainer --domain-identifier com.example.windowsios \
  --source work/grow_disk_gb.txt --destination Documents/Machines/Win11/grow_disk_gb.txt
./scripts/launch_on_duo.sh YOUR-IPHONE-UDID com.example.windowsios
```
Then, in Windows: right-click Start → **Disk Management** → right-click **(C:)** → **Extend Volume** → Next, Next, Finish. The app only ever grows the disk, never shrinks it, and writes the outcome to `Documents/Machines/Win11/grow_disk_result.txt`.

### Rebuild the Windows image from scratch (about 15–20 min on the Mac, plus an 8.5 min copy)
```bash
caffeinate -dims /opt/homebrew/bin/python3 scripts/provision_windows_arm64.py   # install + first boot (~14 min)
caffeinate -dims /opt/homebrew/bin/python3 scripts/optimize_windows_lite.py     # slim it (~1 min)
caffeinate -dims /opt/homebrew/bin/python3 scripts/inject_netkvm.py             # network driver (~1 min)
./build/hvsparse pack work/windows11_lite.img work/windows11.hvsparse          # 17 GB container
# copy work/code.fd, work/vars_clean.fd (as vars.fd) and work/windows11.hvsparse to
# Documents/Machines/Win11/ with `xcrun devicectl device copy to …`, then launch.
```
**This replaces the Windows on the phone, along with anything you saved in it.** The app unpacks any `windows11.hvsparse` it finds, overwrites `windows11.img`, then deletes the `.hvsparse`. Keep the app closed during the copy.

---

## What was done, step by step

### 1. Toolchain and build
- **Homebrew installs:** `xcodegen meson ninja pkg-config llvm lld libslirp wimlib qemu`. `qemu` supplies the EDK2 UEFI firmware; `wimlib` reads the Windows images.
- **Dependencies and engine:** `scripts/build_ios_deps.sh` cross-compiled libffi, glib and libslirp for iOS. `make -j8 all ios-lib test-core` built `build/winvm` (Mac runner), `build/hvsparse` and `build/ios/libwinvm.a`, and the core JIT/MMU tests passed with **0 failures**.
- **Signing:** `ios/project.yml` was switched from the author's manual signing to **automatic signing** with your team `YOURTEAMID` and bundle ID `com.example.windowsios`.
- **Install:** generated the Xcode project, built the signed app and installed it with `devicectl`. You trusted the developer certificate in Settings → General → VPN & Device Management.

### 2. Windows image from your ISO
The repo expected a 24H2 `.esd` file. You had `~/Downloads/Windows11_Client_arm64_en-us_26300_9457.iso`, which I symlinked into `work/downloads/`.
- **New `scripts/winsrc.py`:** reads media from either an ESD or an ISO. With an ISO it takes the boot files from the ISO root, **"Microsoft Windows PE (arm64)"** from `boot.wim` (image 1; image 2 is Setup), and **"Windows 11 Pro"** from `install.wim` (image 3).
- **Fixes needed along the way:**
  - Installer disk raised from 6.4 GB to **9.6 GB**, because build 26300's Pro image didn't fit (`No space left on device`).
  - Copied ISO files are made writable, since read-only staging folders couldn't be deleted.
  - Windows PE is now chosen by name; the Setup image had launched interactive Setup instead of the script.
- **Account:** "Ammaar" renamed to **Mike** in both scripts.
- **Results:** phase 1 (DISM apply) took 210 s and phase 2 (first-time setup) 617 s.

### 3. Slimming
- **Helper program:** `optimize_windows_lite.py` needs `build/opt_hive_arm64.exe`, which the repo doesn't build. I compiled it as a freestanding ARM64 PE with Homebrew LLVM: `llvm-dlltool` generated import libs for kernel32 and advapi32, then `clang --target=aarch64-pc-windows-msvc` and `lld-link`.
- **Worked:** 35 services disabled, UI and telemetry tweaks applied.
- **Did not work:** removing preinstalled apps failed (`0x80004002`). Windows PE's DISM (26100) can't service a 26300 image, and the log's "removed 25" is wrong.

### 4. Copy to the phone and first boot
- **Copy:** packed `windows11.hvsparse` (17 GB) and copied it to the phone in 508 s.
- **Launch fix:** `launch_on_duo.sh` fell back to the author's CoreDevice UUID. It now reads `result.deviceIdentifier`.
- **First boot:** the JIT came up, the image unpacked in about 4 min, and Windows reached the desktop at about 3 min of uptime.

### 5. Network (NetKVM)
- **Missing step:** the README promised NetKVM injection, but the code wasn't there.
- **Driver:** downloaded virtio-win **0.1.302** from fedorapeople.org; it includes `NetKVM/w11/ARM64`.
- **New `scripts/inject_netkvm.py`:** offline DISM failed (`0x80004002`), both with Windows PE's DISM and with the image's own. The fallback works: copy the driver to `C:\Drivers\NetKVM`, add it to `DevicePath`, and add a `RunOnce` entry for `pnputil /add-driver … /install`.
- **Verified on the Mac:** IPv4 `10.0.2.15`, `netkvm.inf` in the driver store, HTTPS → `200`. Then repacked and copied to the phone again.
- **Backup:** the image from before the driver is at `work/windows11_lite.pre-netkvm.img`.

### 6. Clock
- **Problem:** `devices/pl031.c` reported UTC, but Windows treats the hardware clock as local time, so it showed UTC as if it were Eastern (5 h fast).
- **Fix:** the RTC now adds the host's UTC offset, including DST (QEMU calls this `-rtc base=localtime`). Set `WINVM_RTC_UTC=1` to go back to UTC.
- **Verified** on the Mac VM: 7:08 PM Eastern.

### 7. 128 GB disk
- **App change:** `winios_bridge.m` grows `windows11.img` before boot when it finds `grow_disk_gb.txt`. It uses `truncate`, so the file stays sparse.
- **Tested on the Mac first:** on an APFS clone, `diskpart` extended the volume to `C: NTFS 127 GB Healthy`.
- **On the phone:** the app logged `grown: 34359738368 -> 137438953472 bytes (128 GB)`. You extend `C:` in Disk Management.

### 8. Automatic signing refresh
- **Script:** `scripts/refresh_signing.sh`. **LaunchAgent:** `~/Library/LaunchAgents/local.windowsios.refresh.plist`, which runs every 3 hours.
- **When it acts:** it refreshes only when fewer than 3 days of signing remain, the phone is reachable, and **the app isn't running**. It then rebuilds with `-allowProvisioningUpdates`, reinstalls, checks the new expiry, records it in `~/Library/Application Support/WindowsiOS-refresh/`, and sends a Mac notification.
- **Current state:** the installed profile expires **Sat Dec 12, 5:06 PM**, so the refresh window opens around Wed Dec 9, 5 PM.
- **Not yet tested:** a full rebuild-and-reinstall run. The dry run stopped, correctly, because Windows was running.

### 9. App icon
- **Artwork:** original, four rounded window panes on a blue field. A Swift/CoreGraphics script drew 1024 × 1024 **Default** (white panes, blue gradient), **Dark** (blue panes, midnight navy) and **Tinted** (grayscale, with transparency) variants.
- **Wiring:** added `ios/Sources/Assets.xcassets/AppIcon.appiconset` (with dark and tinted appearance entries) and set `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` in `project.yml`. `actool` built it with no warnings.
- **Installed** after Windows was shut down cleanly; the 128 GB disk was untouched. The signing refresh rebuilds from the same project, so the icon carries over.

---

## Changes to the repo

| File | Change |
|---|---|
| `ios/project.yml` | Automatic signing, team `YOURTEAMID`, bundle `com.example.windowsios`, app icon `AppIcon` |
| `ios/Sources/Assets.xcassets` | **New.** App icon set (Default, Dark, Tinted; 1024 × 1024) |
| `scripts/winsrc.py` | **New.** ESD/ISO media abstraction |
| `scripts/provision_windows_arm64.py` | Uses `winsrc`, 9.6 GB installer disk, account Mike |
| `scripts/optimize_windows_lite.py` | Uses `winsrc`, account Mike |
| `scripts/inject_netkvm.py` | **New.** NetKVM injection (DISM attempt plus DevicePath/RunOnce fallback) |
| `scripts/launch_on_duo.sh` | Reads `result.deviceIdentifier`; no hard-coded device |
| `scripts/refresh_signing.sh` | **New.** Signing auto-refresh |
| `devices/pl031.c` | RTC reports host local time |
| `ios/Sources/Native/winios_bridge.m` | Grow-disk-on-request before boot |
| `build/opt_hive_arm64.exe` | Built locally (freestanding ARM64 PE) |

**Important files in `work/`:**
- `windows11_lite.img`: the current image, also used for Mac test boots.
- `windows11.hvsparse`: the packed image for the phone.
- `code.fd`: UEFI firmware.
- `vars_clean.fd` and `vars_mac_verify.fd`: UEFI NVRAM.
- `windows11_lite.pre-netkvm.img`: backup from before the network driver.

---

## Known limits and gotchas

- **Tapping the icon doesn't boot Windows.** Launch from the Mac with `launch_on_duo.sh`, which turns on the JIT.
- **Free signing lasts 7 days.** The LaunchAgent handles it, but it needs the Mac logged in and, before the 7 days run out, the phone reachable with Windows shut down. The $99/year Apple Developer Program gives 1-year profiles instead.
- **Build 26300 is newer than what upstream verified (26100).** Everything booted, but offline DISM servicing doesn't work from the ISO's Windows PE.
- **Security is reduced:** Windows Defender and Windows Update are off. That's upstream's memory-saving design.
- **Windows isn't activated.** It keeps working; to activate, enter a valid Windows 11 Pro key in Settings → System → Activation.
- **Don't open the app while copying a new `windows11.hvsparse` to the phone.** It would start unpacking a half-copied file.
