# Windows Driver Pack for Xiaomi Pad 6 (`pipa`)

This repository contains Windows 11 ARM64 drivers and platform support files for the **Xiaomi Pad 6 (`pipa`, Snapdragon 870 / SM8250-AC)**, modeled after [Project-Aloha/windows_oem_xiaomi_nabu](https://github.com/Project-Aloha/windows_oem_xiaomi_nabu).

All device drivers here are sourced from **[@nishant713](https://github.com/nishant713)**'s **[woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2)** (**GPU drivers / `pipagpu` excluded**).

> [!NOTE]
> - GPU drivers (`pipagpu` and Qualcomm DXKM binaries) are intentionally **excluded** from this repository.
> - Proprietary Qualcomm Kona BSP binaries are not redistributed here; see [WOA-Project/windows_silicon_qcom_kona](https://github.com/WOA-Project/windows_silicon_qcom_kona) for silicon base drivers.
> - These driver files are under active development and provided as source (`.c`, `.inx`, `.vcxproj`) to build with WDK / Visual Studio.

## Included Drivers & Components

| Path | Purpose | Source / Credit |
| --- | --- | --- |
| `Drivers/Backlight/ktz8866` | KTZ8866 backlight controller (`ACPI\PIPA8866`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Drivers/Touch/nt36532spi` | Novatek NT36532 SPI touchscreen (`ACPI\QCOM250F`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Drivers/Battery/pipabatt` | PM8150B fuel gauge battery miniclass (`PIPA\PM8150B_BATT`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Drivers/Bluetooth/pipabt` | QCA6390 Bluetooth UART probe (`ACPI\QCOM2571`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Drivers/Power/pipapwr` | QCA6390 radio power, BT HCI UART bus & Wi-Fi SMMU (`ACPI\PIPA6390`) | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) |
| `Platform/Drivers/SOC/PEP` | Open-source SM8250 Power Engine Plugin (`qcpep8250`) + build scripts | [@nishant713/woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) & [NikkaGames/QualcommPEP](https://github.com/NikkaGames/QualcommPEP) |

## Credits

- **[@nishant713](https://github.com/nishant713)** — Author of [woa-pipa-v2](https://github.com/nishant713/woa-pipa-v2) and the custom `pipa` drivers (`ktz8866`, `nt36532spi`, `pipabatt`, `pipabt`, `pipapwr`) and SM8250 PEP port. Huge thanks to [@nishant713](https://github.com/nishant713)!
- **[Nika Okromtchedlishvili](https://github.com/NikkaGames)** — [QualcommPEP](https://github.com/NikkaGames/QualcommPEP) open-source Qualcomm PEP.
- **[Project-Aloha](https://github.com/Project-Aloha)** — Repository structure and reference ([windows_oem_xiaomi_nabu](https://github.com/Project-Aloha/windows_oem_xiaomi_nabu)).
- **[Project Silicium](https://github.com/Project-Silicium)** & **[WOA-Project](https://github.com/WOA-Project)** — Mu-Silicium UEFI and Kona silicon drivers.

## Resources

- [Installation Guide & Status (`Port-Windows-11-Xiaomi-Pad-6`)](https://github.com/SILENT-KERNEL404/Port-Windows-11-Xiaomi-Pad-6)

## Copyright, License & Disclaimer

Please see [LICENSE.md](LICENSE.md).

## Cloning manually

For preserving line endings and binary identity when signed `.cat` files are added:

```bash
git clone -c core.autocrlf=false https://github.com/SILENT-KERNEL404/windows_oem_xiaomi_pipa
```
