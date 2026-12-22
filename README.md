# Windows Driver Pack for Xiaomi Pad 6 (`pipa`)

This repository contains Windows 11 ARM64 drivers, source code, and platform support files for the **Xiaomi Pad 6 (`pipa`, Snapdragon 870 / SM8250-AC)**, sourced from **[@nishant713](https://github.com/nishant713)**'s **[woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2)**.

> [!NOTE]
> - Drivers are built, cataloged, and **test-signed** automatically via GitHub Actions ([`build-drivers.yml`](.github/workflows/build-drivers.yml)).
> - Because these packages are test-signed (not Microsoft WHQL signed), enable test signing (`bcdedit /set testsigning on`) and install `Cert/pipa_test_cert.cer` (`Cert/install_cert.cmd` online, or `Cert/pipa_test_cert_ca.reg` for offline `OFFSW` registry hive injection) before loading.
> - Proprietary Qualcomm Kona BSP binaries are not redistributed here; see [WOA-Project/windows_silicon_qcom_kona](https://github.com/WOA-Project/windows_silicon_qcom_kona) for silicon base drivers.
> - `Drivers/Audio/pipa-audio` is based on [lgs3137/windows_oem_xiaomi_elish](https://github.com/lgs3137/windows_oem_xiaomi_elish) and retains the `BSD-2-Clause-Patent` license; firmware blobs (`adsp.*`, `aw88230_2113_pipa.bin`) must be supplied from your own device.

## Included Drivers & Components

| Path | Purpose | Source / Credit |
| --- | --- | --- |
| `Drivers/Audio/pipa-audio` | 4x AW88261 speakers via ADSP TDM (`PIPA\PIPAAUDIO`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) & [lgs3137/windows_oem_xiaomi_elish](https://github.com/lgs3137/windows_oem_xiaomi_elish) |
| `Drivers/Backlight/ktz8866` | KTZ8866 backlight controller (`ACPI\PIPA8866`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Drivers/Battery/pipabatt` | PM8150B fuel gauge battery miniclass (`PIPA\PM8150B_BATT`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Drivers/Bluetooth/pipabt` | QCA6390 Bluetooth UART probe (`ACPI\QCOM2571`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Drivers/Camera/pipacam` | Front camera (`hi846`, `ROOT\PIPACAM` / `ACPI\PIPA_CAM`) + virtual camera (`pipavcam.dll`) & viewer tools | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Drivers/Graphics/pipagpu` | Boot-start GPU power/clock/SMMU/zap helper (`pipagpu.sys`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Drivers/Power/pipapwr` | QCA6390 radio power, BT HCI UART bus, Wi-Fi SMMU & audio PDO (`ACPI\PIPA6390`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Drivers/Touch/nt36532spi` | Novatek NT36532 SPI touchscreen (`ACPI\QCOM250F`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Platform/Drivers/SOC/PEP` | Open-source SM8250 Power Engine Plugin (`qcpep8250`) + build scripts | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) & [NikkaGames/QualcommPEP](https://github.com/NikkaGames/QualcommPEP) |
| `Cert` | Public test-signing certificate (`pipa_test_cert.cer`), offline CA reg, and installer | Generated per CI build |

## Automated Build & Signing (GitHub Actions)

The workflow [`build-drivers.yml`](.github/workflows/build-drivers.yml) runs on `windows-2022` and:
1. Compiles all ARM64 kernel drivers (`.sys`), user-mode camera tools (`pipavcam.dll`, `pipavcam_setup.exe`, `pipacam_view.exe`, `vcamtest.exe`), and stamps all `.inf` files.
2. Generates SHA-256 catalogs (`.cat`) via `Inf2Cat` and test-signs all `.sys`, `.cat`, `.dll`, and `.exe` outputs with `SignTool`.
3. Exports the matching public certificate (`Cert/pipa_test_cert.cer`, `Cert/pipa_test_cert_ca.reg`).
4. Commits the compiled/signed packages to `main` and publishes `pipa-drivers-arm64.zip` (+ `.sha256`) to **GitHub Releases**.

You can also trigger it manually via **Actions → Build and Sign Xiaomi Pad 6 ARM64 Drivers → Run workflow**, with an optional `sync_upstream` checkbox to pull the newest commits from `nishant713/woa-pipa-v2` before building.

## Credits

- **[@nishant713](https://github.com/nishant713)** — Author of [woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) and the custom `pipa` drivers (`ktz8866`, `nt36532spi`, `pipabatt`, `pipabt`, `pipapwr`, `pipagpu`, `pipa-audio`, `pipacam`) and SM8250 PEP port. Huge thanks to [@nishant713](https://github.com/nishant713)!
- **[lgs3137](https://github.com/lgs3137)** — [windows_oem_xiaomi_elish](https://github.com/lgs3137/windows_oem_xiaomi_elish) audio driver (`BSD-2-Clause-Patent`) and CI build reference.
- **[Nika Okromtchedlishvili](https://github.com/NikkaGames)** — [QualcommPEP](https://github.com/NikkaGames/QualcommPEP) open-source Qualcomm PEP.
- **[Project-Aloha](https://github.com/Project-Aloha)** — Repository structure and reference ([windows_oem_xiaomi_nabu](https://github.com/Project-Aloha/windows_oem_xiaomi_nabu)).
- **[Project Silicium](https://github.com/Project-Silicium)** & **[WOA-Project](https://github.com/WOA-Project)** — Mu-Silicium UEFI and Kona silicon drivers.

## Resources

- [Installation Guide & Status (`Port-Windows-11-Xiaomi-Pad-6`)](https://github.com/SILENT-KERNEL404/Port-Windows-11-Xiaomi-Pad-6)

## Copyright, License & Disclaimer

Please see [LICENSE.md](LICENSE.md) and component license headers (`Drivers/Audio/pipa-audio/README.md`).

## Cloning manually

For preserving line endings and binary identity when signed `.cat` files are added:

```bash
git clone -c core.autocrlf=false https://github.com/SILENT-KERNEL404/windows_oem_xiaomi_pipa
```
