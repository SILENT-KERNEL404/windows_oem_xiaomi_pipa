#!/usr/bin/env python3
"""Assemble a Nabu-style full Windows 11 ARM64 driver pack for Xiaomi Pad 6 (pipa).

Combines:
- Custom built & test-signed Xiaomi Pad 6 OEM drivers from this repository (`components/Devices/Pipa`)
- Official Qualcomm QC8250 (Kona) SoC base drivers (`components/QC8250`, excluding unsafe/conflicting packages)
- Generic ANYSOC desktop & USB support packages + AppX Frameworks (`components/ANYSOC`, `apps/IPA/Frameworks`)
- Project Aloha DriverUpdater (`tools/DriverUpdater`) + `definitions/Desktop/ARM64/{Internal,PE}/pipa.xml`
- OfflineUpdater.cmd / OnlineUpdater.cmd with automated test-cert handling

Outputs a `.7z` archive (`XiaomiPad6-Drivers-v<ver>-Desktop.7z`) + `.sha256`.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

FORBIDDEN_INFS = {
    "qcspi8250.inf",
    "qcpep.wd8250.inf",
    "qcpep.wp8250.inf",
    "qcppmsettings8250.inf",
    "qcsmmu8250.inf",
    "qcdx8250.inf",
    "qcdx_ffu8250.inf",
    "qdcmlib8250.inf",
    "qcwlan8250.inf",
    "qcbtfmuart8250.inf",
    "qcbattmngr8250.inf",
    "qcbattminiclass8250.inf",
    "qcimprovetouch8250.inf",
    "qcsensors8250.inf",
}

OFFLINE_UPDATER_CMD = """@echo off
(NET FILE||(powershell -NoProfile -Command "Start-Process '%~f0' -Verb runAs" & EXIT /B))>NUL 2>&1
pushd "%~dp0" && cd /d "%~dp0"

set "DrivePath="
for /f %%a in ('powershell -NoProfile -Command "Get-Volume | Where-Object { $_.FileSystemLabel -eq 'WINPIPA' -and $_.DriveLetter } | Select-Object -First 1 -ExpandProperty DriveLetter"') do set "DrivePath=%%a:"
if not "%DrivePath%"=="" goto checkdrive
for /f %%a in ('powershell -NoProfile -Command "Get-Volume | Where-Object { $_.FileSystemLabel -eq 'MainOS' -and $_.DriveLetter } | Select-Object -First 1 -ExpandProperty DriveLetter"') do set "DrivePath=%%a:"
if not "%DrivePath%"=="" goto checkdrive

echo Automatic WINPIPA detection failed! Enter the Drive Letter of your Windows partition manually.
:sdisk
set /P DrivePath=Enter Drive letter of WINPIPA (should be X:): 
if "%DrivePath%"=="" goto sdisk
if not "%DrivePath:~1,1%"==":" set "DrivePath=%DrivePath%:"

:checkdrive
if not exist "%DrivePath%\\Windows\\" (
    echo Error! Selected Disk "%DrivePath%" does not contain a Windows installation!
    pause
    exit /b 1
)

echo Target Windows partition: %DrivePath%
echo [1/4] Trusting Xiaomi Pad 6 test-signing certificate on host...
if exist ".\\Cert\\pipa_test_cert.cer" (
    certutil -addstore -f Root ".\\Cert\\pipa_test_cert.cer" >nul 2>&1
    certutil -addstore -f TrustedPublisher ".\\Cert\\pipa_test_cert.cer" >nul 2>&1
)

echo [2/4] Running DriverUpdater for Xiaomi Pad 6 (pipa)...
set "DU_ARCH=%PROCESSOR_ARCHITECTURE%"
if /I "%PROCESSOR_ARCHITECTURE%"=="x86" if defined PROCESSOR_ARCHITEW6432 set "DU_ARCH=%PROCESSOR_ARCHITEW6432%"
if not exist ".\\tools\\DriverUpdater\\%DU_ARCH%\\DriverUpdater.exe" set "DU_ARCH=AMD64"
".\\tools\\DriverUpdater\\%DU_ARCH%\\DriverUpdater.exe" -r . -d .\\definitions\\Desktop\\ARM64\\Internal\\pipa.xml -p %DrivePath%

echo [3/4] Ensuring all custom pipa OEM drivers are installed cleanly (/ForceUnsigned fallback)...
dism /English /Image:%DrivePath%\\ /Add-Driver /Driver:".\\components\\Devices\\Pipa" /Recurse /ForceUnsigned

echo [4/4] Injecting test-signing CA into offline tablet registry (%DrivePath%\\Windows\\System32\\config\\SOFTWARE)...
if exist ".\\Cert\\pipa_test_cert_ca.reg" (
    reg unload HKLM\\OFFSW >nul 2>&1
    reg load HKLM\\OFFSW "%DrivePath%\\Windows\\System32\\config\\SOFTWARE" >nul 2>&1
    if not errorlevel 1 (
        reg import ".\\Cert\\pipa_test_cert_ca.reg"
        reg unload HKLM\\OFFSW
    ) else (
        echo Warning: Could not load offline SOFTWARE hive; run Cert\\install_cert.cmd inside Windows or verify hives.
    )
)

echo.
echo ============================================================================
echo Driver installation finished for %DrivePath%!
echo Before first boot, ensure test signing is enabled on the tablet EFI BCD:
echo   bcdedit /store ^<ESP_DRIVE^>:\\EFI\\Microsoft\\Boot\\BCD /set {default} testsigning on
echo   bcdedit /store ^<ESP_DRIVE^>:\\EFI\\Microsoft\\Boot\\BCD /set {default} nointegritychecks on
echo.
echo Note on external firmware (not redistributed in this pack):
echo   - Touch FW: C:\\Windows\\System32\\drivers\\nt36532_csot.bin / nt36532_tianma.bin
echo   - BT FW:    C:\\Windows\\System32\\drivers\\htbtfw20.tlv / htnv20.bin
echo   - Audio FW: adsp.* + aw88230_2113_pipa.bin
echo ============================================================================
pause
"""

ONLINE_UPDATER_CMD = """@echo off
(NET FILE||(powershell -NoProfile -Command "Start-Process '%~f0' -Verb runAs" & EXIT /B))>NUL 2>&1
pushd "%~dp0" && cd /d "%~dp0"

echo [1/3] Installing Xiaomi Pad 6 test-signing certificate into local machine stores...
if exist ".\\Cert\\pipa_test_cert.cer" (
    certutil -addstore -f Root ".\\Cert\\pipa_test_cert.cer"
    certutil -addstore -f TrustedPublisher ".\\Cert\\pipa_test_cert.cer"
)

echo [2/3] Running DriverUpdater (Online mode) for Xiaomi Pad 6 (pipa)...
set "DU_ARCH=%PROCESSOR_ARCHITECTURE%"
if /I "%PROCESSOR_ARCHITECTURE%"=="x86" if defined PROCESSOR_ARCHITEW6432 set "DU_ARCH=%PROCESSOR_ARCHITEW6432%"
if not exist ".\\tools\\DriverUpdater\\%DU_ARCH%\\DriverUpdater.exe" set "DU_ARCH=AMD64"
".\\tools\\DriverUpdater\\%DU_ARCH%\\DriverUpdater.exe" -r . -d .\\definitions\\Desktop\\ARM64\\Internal\\pipa.xml

echo [3/3] Staging all custom pipa OEM drivers via PnPUtil...
pnputil /add-driver ".\\components\\Devices\\Pipa\\*.inf" /subdirs /install

echo.
echo Done! Ensure test signing is enabled (bcdedit /set testsigning on) and reboot.
pause
"""


def write_crlf(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(text.replace("\r\n", "\n").replace("\n", "\r\n").encode("utf-8"))


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while chunk := f.read(1024 * 1024):
            h.update(chunk)
    return h.hexdigest().lower()


def parse_manifest(xml_path: Path) -> tuple[list[tuple[str, str]], list[tuple[str, str]]]:
    tree = ET.parse(xml_path)
    root = tree.getroot()
    ns = {"iu": "http://schemas.microsoft.com/embedded/2004/10/ImageUpdate"}
    drivers: list[tuple[str, str]] = []
    appx: list[tuple[str, str]] = []

    for el in root.findall(".//iu:DriverPackageFile", ns):
        rel_dir = el.attrib["Path"].replace("$(mspackageroot)\\", "").replace("\\", "/")
        name = el.attrib["Name"]
        drivers.append((rel_dir, name))

    for el in root.findall(".//iu:PackageFile", ns):
        rel_dir = el.attrib["Path"].replace("$(mspackageroot)\\", "").replace("\\", "/")
        name = el.attrib["Name"]
        appx.append((rel_dir, name))

    return drivers, appx


def copy_dir_contents(src_dir: Path, dst_dir: Path) -> None:
    if not src_dir.is_dir():
        raise FileNotFoundError(f"Expected directory does not exist: {src_dir}")
    dst_dir.mkdir(parents=True, exist_ok=True)
    for item in src_dir.iterdir():
        target = dst_dir / item.name
        if item.is_dir():
            shutil.copytree(item, target, dirs_exist_ok=True)
        else:
            shutil.copy2(item, target)


def resolve_rel_case_insensitive(base: Path, rel: str) -> Path:
    cur = base
    for part in Path(rel).parts:
        candidate = cur / part
        if candidate.exists():
            cur = candidate
            continue
        if cur.is_dir():
            matches = [c for c in cur.iterdir() if c.name.lower() == part.lower()]
            if len(matches) == 1:
                cur = matches[0]
                continue
        raise FileNotFoundError(f"Path not found under {base}: {rel} (stopped at {cur / part})")
    return cur


def main() -> int:
    parser = argparse.ArgumentParser(description="Build Nabu-style full driver pack for pipa")
    parser.add_argument("--repo-root", required=True, type=Path)
    parser.add_argument("--pipa-zip-dir", required=True, type=Path, help="Extracted pipa-drivers-arm64.zip directory")
    parser.add_argument("--kona-dir", required=True, type=Path, help="WOA-Project/windows_silicon_qcom_kona checkout")
    parser.add_argument("--platforms-dir", required=True, type=Path, help="Project-Aloha/windows_xiaomi_platforms checkout")
    parser.add_argument("--surfaceduo-dir", required=True, type=Path, help="WOA-Project/SurfaceDuo-Drivers checkout")
    parser.add_argument("--version", required=True, help="Pack version, e.g. 2612.22-r2")
    parser.add_argument("--out-dir", required=True, type=Path)
    args = parser.parse_args()

    repo_root = args.repo_root.resolve()
    pipa_dir = args.pipa_zip_dir.resolve()
    kona_dir = args.kona_dir.resolve()
    platforms_dir = args.platforms_dir.resolve()
    surfaceduo_dir = args.surfaceduo_dir.resolve()
    out_dir = args.out_dir.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    stage = out_dir / "full-pack-stage"
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir(parents=True)

    xml_internal_src = repo_root / "definitions/Desktop/ARM64/Internal/pipa.xml"
    xml_pe_src = repo_root / "definitions/Desktop/ARM64/PE/pipa.xml"

    desktop_drivers, desktop_appx = parse_manifest(xml_internal_src)
    pe_drivers, pe_appx = parse_manifest(xml_pe_src)

    all_drivers = sorted(set(desktop_drivers + pe_drivers))
    all_appx = sorted(set(desktop_appx + pe_appx))

    # 1. Stage Pipa OEM custom built & signed drivers into components/Devices/Pipa
    pipa_dest = stage / "components/Devices/Pipa"
    copy_dir_contents(pipa_dir / "Drivers", pipa_dest / "Drivers")
    copy_dir_contents(pipa_dir / "Platform", pipa_dest / "Platform")
    copy_dir_contents(pipa_dir / "Cert", stage / "Cert")
    copy_dir_contents(pipa_dir / "Cert", pipa_dest / "Cert")

    # Stage generic BypassNRO.inf (+ .cat) from SurfaceDuo-Drivers Kona setup
    bypass_src = resolve_rel_case_insensitive(surfaceduo_dir, "components/Devices/Kona/Setup/BypassNRO/BypassNRO")
    copy_dir_contents(bypass_src, pipa_dest / "Setup/BypassNRO")

    # 2. Stage referenced QC8250 (Kona), ANYSOC, and AppX Frameworks packages
    copied_dirs: set[str] = set()
    for rel_dir, inf_name in all_drivers:
        if inf_name.lower() in FORBIDDEN_INFS:
            raise RuntimeError(f"Blacklisted INF referenced in manifest: {rel_dir}/{inf_name}")
        if rel_dir.startswith("components/Devices/Pipa"):
            continue
        if rel_dir in copied_dirs:
            continue
        copied_dirs.add(rel_dir)

        if rel_dir.startswith("components/QC8250/"):
            sub_rel = rel_dir[len("components/QC8250/"):]
            src = resolve_rel_case_insensitive(kona_dir, sub_rel)
            copy_dir_contents(src, stage / rel_dir)
        elif rel_dir.startswith("components/ANYSOC/"):
            src = resolve_rel_case_insensitive(platforms_dir, rel_dir)
            copy_dir_contents(src, stage / rel_dir)
        else:
            raise RuntimeError(f"Unexpected DriverPackageFile root in manifest: {rel_dir}")

    for rel_dir, pkg_name in all_appx:
        if rel_dir not in copied_dirs:
            copied_dirs.add(rel_dir)
            src = resolve_rel_case_insensitive(platforms_dir, rel_dir)
            copy_dir_contents(src, stage / rel_dir)

    # 3. Copy upstream docs/licenses for attribution
    for doc_name in ("LICENSE.md", "CODE_OF_CONDUCT.md"):
        p = platforms_dir / doc_name
        if p.is_file():
            shutil.copy2(p, stage / doc_name)
    for doc_name in ("LICENSE.md", "README.md"):
        p = kona_dir / doc_name
        if p.is_file():
            shutil.copy2(p, stage / "components/QC8250" / doc_name)
    if (repo_root / "README.md").is_file():
        shutil.copy2(repo_root / "README.md", stage / "README.md")

    # 4. Copy DriverUpdater (AMD64 + ARM64 from Project-Aloha/windows_xiaomi_platforms)
    for arch in ("AMD64", "ARM64"):
        src = resolve_rel_case_insensitive(platforms_dir, f"tools/DriverUpdater/{arch}")
        copy_dir_contents(src, stage / "tools/DriverUpdater" / arch)

    # 5. Copy XML definitions
    internal_dst = stage / "definitions/Desktop/ARM64/Internal/pipa.xml"
    pe_dst = stage / "definitions/Desktop/ARM64/PE/pipa.xml"
    internal_dst.parent.mkdir(parents=True, exist_ok=True)
    pe_dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(xml_internal_src, internal_dst)
    shutil.copy2(xml_pe_src, pe_dst)

    # 6. Write OfflineUpdater.cmd and OnlineUpdater.cmd
    write_crlf(stage / "OfflineUpdater.cmd", OFFLINE_UPDATER_CMD)
    write_crlf(stage / "OnlineUpdater.cmd", ONLINE_UPDATER_CMD)

    # 7. Strict validation: every manifest file exists, and zero blacklisted INFs exist anywhere in stage
    for xml_label, (drv_list, appx_list) in (
        ("Internal/pipa.xml", (desktop_drivers, desktop_appx)),
        ("PE/pipa.xml", (pe_drivers, pe_appx)),
    ):
        for rel_dir, name in drv_list:
            expected = stage / rel_dir / name
            if not expected.is_file():
                raise FileNotFoundError(f"[{xml_label}] Missing INF: {expected}")
        for rel_dir, name in appx_list:
            expected = stage / rel_dir / name
            if not expected.is_file():
                raise FileNotFoundError(f"[{xml_label}] Missing AppX: {expected}")

    for p in stage.rglob("*.inf"):
        if p.name.lower() in FORBIDDEN_INFS:
            raise RuntimeError(f"Blacklisted INF found in staged pack: {p}")

    # 8. Build 7z archive matching Nabu naming
    archive_name = f"XiaomiPad6-Drivers-v{args.version}-Desktop.7z"
    archive_path = out_dir / archive_name
    if archive_path.exists():
        archive_path.unlink()

    build_info_src = pipa_dir / "BUILD_INFO.txt"
    if build_info_src.is_file():
        shutil.copy2(build_info_src, stage / "components/Devices/Pipa/BUILD_INFO.txt")

    sha_src = pipa_dir / "SHA256SUMS.txt"
    if sha_src.is_file():
        shutil.copy2(sha_src, stage / "components/Devices/Pipa/SHA256SUMS.txt")

    manifest_summary = stage / "PACK_CONTENTS.txt"
    manifest_summary.write_text(
        "\n".join(
            [
                f"Package: {archive_name}",
                f"Desktop INFs: {len(desktop_drivers)}",
                f"PE INFs:      {len(pe_drivers)}",
                f"AppX pkgs:    {len(desktop_appx)}",
                "",
                "--- Desktop Manifest Drivers ---",
                *[f"{d}/{n}" for d, n in desktop_drivers],
            ]
        )
        + "\n",
        encoding="utf-8",
    )

    cmd = ["7z", "a", "-t7z", "-m0=lzma2", "-mx=5", "-mmt=on", str(archive_path), "."]
    subprocess.run(cmd, cwd=stage, check=True)

    archive_sha = sha256_file(archive_path)
    (out_dir / f"{archive_name}.sha256").write_text(
        f"{archive_sha}  {archive_name}\n", encoding="utf-8"
    )

    summary_out = os.environ.get("GITHUB_OUTPUT")
    if summary_out:
        with open(summary_out, "a", encoding="utf-8") as fh:
            fh.write(f"full_pack_name={archive_name}\n")
            fh.write(f"full_pack_sha256={archive_sha}\n")
            fh.write(f"full_pack_size={archive_path.stat().st_size}\n")
            fh.write(f"desktop_inf_count={len(desktop_drivers)}\n")
            fh.write(f"pe_inf_count={len(pe_drivers)}\n")

    print(
        f"Built {archive_name} ({archive_path.stat().st_size:,} bytes, "
        f"SHA256={archive_sha}, {len(desktop_drivers)} Desktop INFs, {len(pe_drivers)} PE INFs)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
