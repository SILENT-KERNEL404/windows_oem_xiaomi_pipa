# Windows Full Driver Pack for Xiaomi Pad 6 (`pipa`)

This repository builds, signs, and packages Windows 11 ARM64 drivers for the **Xiaomi Pad 6 (`pipa`, Snapdragon 870 / SM8250-AC)**, providing **both**:
1. **Full Nabu-style Desktop Driver Pack (`XiaomiPad6-Drivers-v<ver>-Desktop.7z`)** — Complete offline/online board support package combining:
   - Custom Xiaomi Pad 6 (`pipa`) OEM drivers compiled from **[@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2)**
   - Qualcomm `QC8250` (Kona) SoC base drivers from **[WOA-Project/windows_silicon_qcom_kona](https://github.com/WOA-Project/windows_silicon_qcom_kona)** (curated safely for `pipa` in [`definitions/Desktop/ARM64/Internal/pipa.xml`](definitions/Desktop/ARM64/Internal/pipa.xml))
   - Generic `ANYSOC` components, `BypassNRO`, AppX Frameworks, and `DriverUpdater.exe` from **[Project-Aloha/windows_xiaomi_platforms](https://github.com/Project-Aloha/windows_xiaomi_platforms)**
   - Automated `OfflineUpdater.cmd` and `OnlineUpdater.cmd` installers
2. **Lightweight OEM Pack (`pipa-drivers-arm64.zip`)** — ~1 MB archive containing only the built & test-signed Xiaomi Pad 6 OEM drivers, camera user-mode tools, and certificate files.

> [!IMPORTANT]
> - Custom Xiaomi Pad 6 OEM drivers are built and **test-signed** by GitHub Actions; `bcdedit /set {default} testsigning on` is required on the tablet's EFI BCD, and `OfflineUpdater.cmd` automatically trusts/injects `Cert/pipa_test_cert_ca.reg`.
> - Unsafe/conflicting Kona SoC drivers (`qcspi8250`, stock `qcpep.wd8250`, `qcppmsettings8250`, `qcsmmu8250`, `qcdx8250`, `qcwlan8250`, `qcbtfmuart8250`, `qcbatt*`, cellular/modem/GPS/FM) are explicitly excluded from `pipa.xml` to prevent TLMM hangs and boot failures on `pipa`.
> - Device firmware blobs (`nt36532_*.bin`, `htbtfw20.tlv`/`htnv20.bin`, `adsp.*`, `aw88230_2113_pipa.bin`, `bd_pipa255.elf`) are not redistributed; extract them from your own tablet/stock ROM.

## Included Custom OEM Drivers (`Devices/Pipa`)

| Path | Purpose | Hardware ID / Notes |
| --- | --- | --- |
| `Drivers/Audio/pipa-audio` | 4x AW88261 speakers via ADSP TDM | `PIPA\PIPAAUDIO` (`pipa-audio.sys`, BSD-2-Clause-Patent) |
| `Drivers/Backlight/ktz8866` | KTZ8866 backlight controller | `ACPI\PIPA8866` |
| `Drivers/Battery/pipabatt` | PM8150B fuel gauge via SPMI | `PIPA\PM8150B_BATT` |
| `Drivers/Bluetooth/pipabt` | QCA6390 Bluetooth UART probe | `ACPI\QCOM2571` |
| `Drivers/Camera/pipacam` | Front camera (`hi846`) + `pipavcam.dll` virtual camera (auto-rotation & idle-stop fix) & viewer tools | `ROOT\PIPACAM`, `ACPI\PIPA_CAM` |
| `Drivers/Charging/pipachg` | PM8150B USB 5 V input current limit driver (up to 2 A) | `pipachg.sys` |
| `Drivers/Graphics/pipagpu` | Boot-start GPU/MMU power/clock helper | `pipagpu.sys` |
| `Drivers/Power/pipadvfs` | SM8250 EPSS CPU + L3 frequency governor & `dvfs_mode.cmd` | `pipadvfs.sys` |
| `Drivers/Power/pipapwr` | QCA6390 radio power, UART6 BT HCI bus, audio/battery child enumerator | `ACPI\PIPA6390` |
| `Drivers/Sensors/pipasensors` | SLPI + FastRPC + QMI HID sensors (auto-rotate, ambient light) | `ROOT\PIPASNS` (`dby-sensors.sys`, BSD-2-Clause-Patent) |
| `Drivers/Touch/nt36532spi` | Novatek NT36532 GENI SPI touchscreen | `ACPI\QCOM250F` |
| `Platform/Drivers/SOC/PEP` | Open-source SM8250 Power Engine Plugin (`qcpep8250`) | `ACPI\QCOM2519` |
| `Cert` | Test-signing certificate (`pipa_test_cert.cer`), offline CA reg (`pipa_test_cert_ca.reg`), `install_cert.cmd` | Generated per CI build |

## Automated Build & Release Pipeline

1. **`build` (`windows-2022`)**: Compiles all ARM64 drivers + camera user-mode tools, generates SHA-256 catalogs (`Inf2Cat`), test-signs all binaries (`SignTool`), and produces `pipa-drivers-arm64.zip`.
2. **`pack-full` (`ubuntu-24.04`)**: Fetches curated `QC8250`, `ANYSOC`, `BypassNRO`, AppX Frameworks, and `DriverUpdater.exe`, validates every INF/AppX entry in [`definitions/Desktop/ARM64/Internal/pipa.xml`](definitions/Desktop/ARM64/Internal/pipa.xml) and [`definitions/Desktop/ARM64/PE/pipa.xml`](definitions/Desktop/ARM64/PE/pipa.xml), blocks blacklisted Kona packages, and archives `XiaomiPad6-Drivers-v<ver>-Desktop.7z`.
3. **`publish`**: Commits built `Pipa` OEM packages to `main` (`[skip ci]`) and publishes both `XiaomiPad6-Drivers-v<ver>-Desktop.7z` and `pipa-drivers-arm64.zip` (+ `.sha256`) to **GitHub Releases**.

## Installation Quickstart (Like Nabu)

1. Download **`XiaomiPad6-Drivers-v*-Desktop.7z`** from [Releases](../../releases/latest) and extract it.
2. Connect Xiaomi Pad 6 in Mass Storage mode (`WINPIPA`), then run **`OfflineUpdater.cmd`** as Administrator.
3. Follow the complete partitioning, UEFI, firmware, and Windows 11 installation walkthrough in **[`SILENT-KERNEL404/Port-Windows-11-Xiaomi-Pad-6`](https://github.com/SILENT-KERNEL404/Port-Windows-11-Xiaomi-Pad-6)**.

## Credits

- **[@nishant713](https://github.com/nishant713)** — [woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) custom drivers & SM8250 bring-up
- **[WOA-Project](https://github.com/WOA-Project)** — [windows_silicon_qcom_kona](https://github.com/WOA-Project/windows_silicon_qcom_kona) & `BypassNRO`
- **[Project-Aloha](https://github.com/Project-Aloha)** — [windows_xiaomi_platforms](https://github.com/Project-Aloha/windows_xiaomi_platforms), `DriverUpdater`, and Nabu BSP structure
- **[lgs3137](https://github.com/lgs3137)** — [windows_oem_xiaomi_elish](https://github.com/lgs3137/windows_oem_xiaomi_elish) audio driver (`BSD-2-Clause-Patent`)
- **[Nika Okromtchedlishvili](https://github.com/NikkaGames)** — [QualcommPEP](https://github.com/NikkaGames/QualcommPEP)
- **[Project Silicium](https://github.com/Project-Silicium)** — Mu-Silicium & Silicium-ACPI
