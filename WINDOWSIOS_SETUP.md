# Windows 11 on iPhone Duo — Setup Log & Runbook

**Sessions:** 2026-12-05 to 12-06 · **Mac:** `~/Developer/WindowsiOS` (clone of [ammaarreshi/WindowsiOS](https://github.com/ammaarreshi/WindowsiOS) @ `0071d69`)
**Phone:** iPhone Duo (`iPhone19,4`, iOS 27.2.1, 512 GB) · UDID `$WINIOS_UDID` · CoreDevice `(looked up automatically)`
**Toolchain:** macOS 27.2.1, Xcode 27.2, Homebrew

---

## Where things stand

| | Status |
|---|---|
| App | **Windows 11** (`$WINIOS_BUNDLE_ID`) installed on the phone, signed with your free Apple ID (team `$WINIOS_TEAM_ID`) |
| Windows | Windows 11 Pro ARM64, **build 26300**, from your ISO. Boots to the desktop on the phone: 4 vCPUs, 4,608 MB RAM, JIT on |
| Account | Local admin **Mike**, no password, logs in automatically. Computer name `IPHONE-DUO`, time zone Eastern |
| Internet | Works. NetKVM VirtIO driver installed; tested on the Mac with HTTPS to microsoft.com → `200` |
| Clock | Shows local Eastern time; the emulated RTC now uses the host's local time |
| Disk | **128 GB** virtual disk (sparse, so it only uses phone storage as Windows fills it). You extend `C:` in Disk Management |
| Booting | **Tap the app icon.** StikDebug on the phone enables the JIT anywhere (any Wi-Fi, cellular, airplane mode). The Mac attaches automatically as a fallback when the phone is near it. Windows boots by itself once the JIT is on |
| Apps | **Microsoft Store and winget installs work.** Delivery Optimization is back on, in HTTP-only mode with no peer-to-peer. Signed in with your Microsoft account |
| Signing | Free profiles last 7 days, for both WindowsiOS and StikDebug. A Mac LaunchAgent refreshes both automatically (see **Signing refresh**) |
| Slimming | 34 background services disabled (Defender, Windows Update, Search, telemetry, Xbox). The 25 preinstalled apps were **not** removed |
| Git | Published on your fork [michaeljameskaabe-maker/windowsios](https://github.com/michaeljameskaabe-maker/windowsios) (`main` and `iphone-duo-setup`). General fixes offered upstream as [ammaarreshi/WindowsiOS PR #11](https://github.com/ammaarreshi/WindowsiOS/pull/11) |

---

## Local configuration (not in git)

Personal values stay out of the repository:
- **`local.env`** (copy `local.env.example`): `WINIOS_UDID`, `WINIOS_TEAM_ID`, `WINIOS_BUNDLE_ID`, `STIKDEBUG_BUNDLE_ID`, `STIKDEBUG_DIR`. The helper scripts read it; run `source local.env` before using the commands below.
- **`ios/Signing.local.xcconfig`**: `DEVELOPMENT_TEAM = …` and `PRODUCT_BUNDLE_IDENTIFIER = …`, included by `ios/Signing.xcconfig`, so Xcode signs with your account.

Both are listed in `.gitignore`.

---

## Handy commands

Run these from `~/Developer/WindowsiOS` on the Mac, with the phone unlocked and either plugged in or paired over Wi-Fi.

### Start Windows on the phone
**Tap the "Windows 11" icon.** About 3 s later StikDebug asks to **enable JIT and run a script** for WindowsiOS. Tap **Enable**, switch back, and Windows boots by itself. **LocalDevVPN must be on.** If StikDebug can't help (VPN off, pairing broken), the Mac attaches by itself after 45 s while the phone is on its Wi-Fi or cable. To start it from the Mac directly:
```bash
./scripts/launch_on_duo.sh $WINIOS_UDID $WINIOS_BUNDLE_ID
```

### Mac auto-attach (fallback JIT)
```bash
cat ~/Library/Logs/WindowsiOS-autojit.log                                   # what it did
launchctl bootout gui/$(id -u)/local.windowsios.autojit           # turn off
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.windowsios.autojit.plist  # turn on
GRACE=10 scripts/auto_attach_jit.sh                                         # run once by hand, shorter wait
```

### See what the phone is doing
```bash
xcrun devicectl device copy from --device $WINIOS_UDID \
  --domain-type appDataContainer --domain-identifier $WINIOS_BUNDLE_ID \
  --source Documents/boot_status.txt --destination /tmp/boot_status.txt && cat /tmp/boot_status.txt
```
The app saves `Documents/latest_screen.png` as well, but only during the first 240 seconds after boot.

### Stop the app (prefer shutting Windows down from its Start menu first)
```bash
PID=$(xcrun devicectl device info processes --device $WINIOS_UDID | awk '/WindowsiOS.app\/WindowsiOS/{print $1}')
xcrun devicectl device process terminate --device $WINIOS_UDID --pid $PID
```
Killing the app while Windows is running is like pulling the power plug. Windows recovers, but the next boot is slower.

### Rebuild and reinstall the app (keeps Windows and your files)
```bash
xcodegen generate --spec ios/project.yml          # only after editing project.yml
xcodebuild -project ios/WindowsiOS.xcodeproj -scheme WindowsiOS -configuration Release \
  -destination 'id=$WINIOS_UDID' -derivedDataPath build/DerivedData \
  -allowProvisioningUpdates build
xcrun devicectl device install app --device $WINIOS_UDID \
  build/DerivedData/Build/Products/Release-iphoneos/WindowsiOS.app
```
If you changed C code in `core/`, `host/` or `devices/`, run `make -j8 all ios-lib test-core` first. Then add `clean` before `build`, because Xcode doesn't notice when `libwinvm.a` changes.

### Signing refresh (WindowsiOS + StikDebug)
```bash
FORCE=1 scripts/refresh_signing.sh               # refresh both now (Windows shut down, apps closed)
FORCE=1 ONLY=stikdebug scripts/refresh_signing.sh   # just one app (stikdebug | windowsios)
FORCE=1 DRY_RUN=1 scripts/refresh_signing.sh     # show what it would do, change nothing
cat ~/Library/Logs/WindowsiOS-refresh.log        # history
launchctl print gui/$(id -u)/local.windowsios.refresh | grep -E "state|last exit"
launchctl bootout gui/$(id -u)/local.windowsios.refresh      # turn it off
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.windowsios.refresh.plist  # turn it on
```

### Grow the Windows disk again (example: 256 GB)
```bash
printf '256\n' > work/grow_disk_gb.txt
xcrun devicectl device copy to --device $WINIOS_UDID \
  --domain-type appDataContainer --domain-identifier $WINIOS_BUNDLE_ID \
  --source work/grow_disk_gb.txt --destination Documents/Machines/Win11/grow_disk_gb.txt
./scripts/launch_on_duo.sh $WINIOS_UDID $WINIOS_BUNDLE_ID
```
Then, in Windows: right-click Start → **Disk Management** → right-click **(C:)** → **Extend Volume** → Next, Next, Finish. The app only ever grows the disk, never shrinks it, and writes the outcome to `Documents/Machines/Win11/grow_disk_result.txt`.

### Updating Store apps
Windows Update's background services stay off to save memory, so the Store installs apps but won't update them by itself. Open **Microsoft Store → Library → Get updates**, or run `winget upgrade --all` in Terminal.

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
- **Signing:** `ios/project.yml` was switched from the author's manual signing to **automatic signing** with your team `$WINIOS_TEAM_ID` and bundle ID `$WINIOS_BUNDLE_ID`.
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

### 10. Boot from the home-screen icon
- **Why it hung:** opened from the icon, the app showed "Waiting for TXM JIT" forever. iOS 26/27 TXM only allows JIT while a debugger is attached (`CS_DEBUGGED`), which no app setting can change. "Enable JIT" opens `stikjit://enable-jit…`, meant for StikDebug, which wasn't installed, and the app checked for a debugger only once.
- **App patch (`VMViewModel.swift`):** a 1-second watcher. When any debugger is attached it runs the JIT handshake and boots Windows. It asks StikDebug by itself about 3 s after launch, and says so plainly when StikDebug is missing.
- **Mac fallback (`scripts/auto_attach_jit.sh` + LaunchAgent `local.windowsios.autojit`):** every 15 s, if the app is open and has been waiting at least 45 s, it attaches LLDB and runs `_lldb_txm_jit.py`. Tested by opening the app with no debugger: attached at 18:12:39, JIT on at 18:14:02, desktop at 157 s.
- **StikDebug on the phone:** built from `~/Developer/StikDebug` as `$STIKDEBUG_BUNDLE_ID` under your team. The App Group entitlement was removed, because free teams can't register App Groups; it only affects icon and favourites caches. You installed **LocalDevVPN** from the App Store and paired on the phone (StikDebug → Settings → Pair a Device). It runs on the phone itself, so it works on any network. **Verified:** Windows booted from the icon.
- **Signing:** `refresh_signing.sh` now keeps both apps signed (WindowsiOS until Dec 12, StikDebug until Dec 13 as of this session).

### 11. Microsoft Store downloads
- **Symptom:** signed in with a Microsoft account, but apps wouldn't download.
- **Reproduced on a clone:** `winget install --id 9NKSQGP7F2NH --source msstore` (WhatsApp) failed with `0x80004002` in `MSStoreInstallerHandler`. **Delivery Optimization (`DoSvc`)**, the Store's download engine, was disabled by the slim-down step.
- **Proved:** after starting `DoSvc`, the same command gave **"Successfully installed"** (WhatsApp 2.2647.101.0).
- **Pipeline fix:** `optimize_windows_lite.py` keeps `DoSvc` (Automatic, delayed) and adds `DODownloadMode=0` (HTTP from Microsoft, no peer-to-peer). `opt_hive_arm64.c` no longer disables it, and `build/opt_hive_arm64.exe` was rebuilt. `wuauserv`, `UsoSvc` and `WaaSMedicSvc` stay off.
- **Phone fix (you ran it in Terminal (Admin)):** `sc.exe config DoSvc start= delayed-auto; reg add HKLM\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization /v DODownloadMode /t REG_DWORD /d 0 /f; Start-Service DoSvc`. **Verified:** Store installs work.
- **Note:** the Mac's stored `work/windows11_lite.img` still has `DoSvc` disabled. Rebuild with the scripts, rather than repacking that file, before copying a new image to the phone.

### 12. Published to GitHub
- **Personal values out of git:** your UDID, team ID and bundle IDs moved into the gitignored `local.env` and `ios/Signing.local.xcconfig`. The LaunchAgents were renamed `local.windowsios.refresh` and `local.windowsios.autojit`. The branch history was rewritten so those values aren't in old commits either; checked, 0 matches.
- **Your fork:** [michaeljameskaabe-maker/windowsios](https://github.com/michaeljameskaabe-maker/windowsios). Branch [`iphone-duo-setup`](https://github.com/michaeljameskaabe-maker/windowsios/tree/iphone-duo-setup) has been pushed, and `main` was fast-forwarded to the same commit, so the fork's front page shows this work.
- **Upstream pull request:** [ammaarreshi/WindowsiOS #11](https://github.com/ammaarreshi/WindowsiOS/pull/11), open with no conflicts. Five focused commits:
  1. Provisioning: installing from an ISO, the NetKVM step, the Delivery Optimization fix, and a `make win-tools` build rule.
  2. The PL031 local-time clock.
  3. The `launch_on_duo.sh` device lookup.
  4. Booting from the icon.
  5. Disk growth.

  Your signing, bundle IDs, account name, icon, helper agents and this runbook were left out. The PR branch `upstream-fixes` is a worktree at `~/Developer/WindowsiOS-upstream`. Remove it after the PR closes with `git worktree remove ../WindowsiOS-upstream`.
- **Scheduled check:** a one-time cloud routine runs on **Mon Dec 7, 2026 at 9:00 AM EST**. It reads the PR's reviews, comments and merge status through GitHub's public API (read-only: it never comments or pushes) and emails a summary of anything new to your Gmail. [View or change the routine](https://claude.ai/code/routines/trig_01SGviN7tztswGLjywnvRyXx). To check by hand anytime, run the `gh pr view` command below.

```bash
git push                                   # update the iphone-duo-setup branch on your fork
git push fork iphone-duo-setup:main        # also update the fork's front page (main)
gh pr view 11 --repo ammaarreshi/WindowsiOS --comments   # check the PR status and review comments
```

---

## Changes to the repo

| File | Change |
|---|---|
| `ios/project.yml` | Automatic signing, team `$WINIOS_TEAM_ID`, bundle `$WINIOS_BUNDLE_ID`, app icon `AppIcon` |
| `ios/Sources/Assets.xcassets` | **New.** App icon set (Default, Dark, Tinted; 1024 × 1024) |
| `scripts/winsrc.py` | **New.** ESD/ISO media abstraction |
| `scripts/provision_windows_arm64.py` | Uses `winsrc`, 9.6 GB installer disk, account Mike |
| `scripts/optimize_windows_lite.py` | Uses `winsrc`, account Mike, keeps Delivery Optimization (HTTP-only) |
| `tools/opt_hive_arm64.c` | No longer disables `DoSvc` |
| `ios/Sources/VMViewModel.swift` | JIT watcher: boots as soon as any debugger attaches; asks StikDebug automatically |
| `scripts/auto_attach_jit.sh` | **New.** Mac fallback JIT attach (LaunchAgent `local.windowsios.autojit`) |
| `scripts/inject_netkvm.py` | **New.** NetKVM injection (DISM attempt plus DevicePath/RunOnce fallback) |
| `scripts/launch_on_duo.sh` | Reads `result.deviceIdentifier`; no hard-coded device |
| `scripts/refresh_signing.sh` | **New.** Signing auto-refresh for WindowsiOS and StikDebug |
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

- **Booting from the icon needs StikDebug's helpers.** LocalDevVPN must be switched on, and the pairing file stays valid only until you change or reset your iPhone passcode. After a passcode change, pair again in StikDebug → Settings → Pair a Device.
- **Free signing lasts 7 days, for both apps.** The LaunchAgent handles it, but it needs the Mac logged in and, before the 7 days run out, the phone reachable with Windows shut down and both apps closed. The $99/year Apple Developer Program gives 1-year profiles instead.
- **Free Apple IDs allow 3 sideloaded apps at once;** WindowsiOS and StikDebug use 2.
- **Store apps don't update by themselves.** Use Store → Library → Get updates, or `winget upgrade --all`.
- **Build 26300 is newer than what upstream verified (26100).** Everything booted, but offline DISM servicing doesn't work from the ISO's Windows PE.
- **Security is reduced:** Windows Defender and Windows Update are off. That's upstream's memory-saving design.
- **Windows isn't activated.** It keeps working; to activate, enter a valid Windows 11 Pro key in Settings → System → Activation.
- **Don't open the app while copying a new `windows11.hvsparse` to the phone.** It would start unpacking a half-copied file.
