#!/usr/bin/env python3
"""Sync driver sources and QualcommPEP from nishant713/woa-pipa-v2."""

from __future__ import annotations

import argparse
import pathlib
import shutil
import subprocess
import tempfile

UPSTREAM_URL = "https://github.com/nishant713/woa-pipa-v2.git"

DRIVER_MAP = {
    "drivers/ktz8866": "Drivers/Backlight/ktz8866",
    "drivers/nt36532spi": "Drivers/Touch/nt36532spi",
    "drivers/pipabatt": "Drivers/Battery/pipabatt",
    "drivers/pipabt": "Drivers/Bluetooth/pipabt",
    "drivers/pipachg": "Drivers/Charging/pipachg",
    "drivers/pipadvfs": "Drivers/Power/pipadvfs",
    "drivers/pipapwr": "Drivers/Power/pipapwr",
    "drivers/pipasensors": "Drivers/Sensors/pipasensors",
    "drivers/pipa-audio": "Drivers/Audio/pipa-audio",
    "drivers/pipacam": "Drivers/Camera/pipacam",
    "drivers/pipagpu": "Drivers/Graphics/pipagpu",
    "qpep": "Platform/Drivers/SOC/PEP/qpep",
}

PRESERVE_NAMES = {".gitignore"}


def copy_tree_clean(src: pathlib.Path, dst: pathlib.Path) -> None:
    dst.mkdir(parents=True, exist_ok=True)
    for item in src.iterdir():
        target = dst / item.name
        if item.is_dir():
            copy_tree_clean(item, target)
        else:
            if item.name in PRESERVE_NAMES and target.exists():
                continue
            shutil.copy2(item, target)


def patch_pipavcam(repo_root: pathlib.Path) -> None:
    vcam_cpp = repo_root / "Drivers/Camera/pipacam/vcam/pipavcam.cpp"
    if not vcam_cpp.exists():
        return
    text = vcam_cpp.read_text(encoding="utf-8")
    if "__IMFMediaStream2_INTERFACE_DEFINED__" not in text:
        needle = (
            'struct __declspec(uuid("C5BC37D6-75C7-46A1-A132-81B5F723C20F")) '
            "IMFMediaStream2 : public IMFMediaStream {\n"
            "   virtual HRESULT STDMETHODCALLTYPE SetStreamState(MF_STREAM_STATE value) = 0;\n"
            "   virtual HRESULT STDMETHODCALLTYPE GetStreamState(MF_STREAM_STATE *value) = 0;\n"
            "};"
        )
        if needle not in text:
            raise RuntimeError(f"Expected IMFMediaStream2 block not found in {vcam_cpp}")
        text = text.replace(needle, f"#ifndef __IMFMediaStream2_INTERFACE_DEFINED__\n{needle}\n#endif", 1)

    if "PIPA_VCAM_EXPORT" not in text:
        export_decl = 'extern "C" __declspec(dllexport) HRESULT WINAPI DllGetClassObject'
        if export_decl not in text:
            raise RuntimeError(f"Expected DllGetClassObject export not found in {vcam_cpp}")
        macro = (
            "#ifdef __MINGW32__\n"
            "#define PIPA_VCAM_EXPORT __declspec(dllexport)\n"
            "#else\n"
            "#define PIPA_VCAM_EXPORT\n"
            "#endif\n\n"
        )
        text = text.replace(export_decl, macro + 'extern "C" PIPA_VCAM_EXPORT HRESULT WINAPI DllGetClassObject', 1)
        text = text.replace('extern "C" __declspec(dllexport) HRESULT WINAPI ', 'extern "C" PIPA_VCAM_EXPORT HRESULT WINAPI ')

    vcam_cpp.write_text(text, encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", default=".", help="Path to target repository root")
    parser.add_argument("--upstream-dir", default="", help="Optional existing checkout of nishant713/woa-pipa-v2")
    args = parser.parse_args()

    repo_root = pathlib.Path(args.repo_root).resolve()

    with tempfile.TemporaryDirectory() as tmp:
        if args.upstream_dir:
            upstream = pathlib.Path(args.upstream_dir).resolve()
        else:
            upstream = pathlib.Path(tmp) / "woa-pipa-v2"
            subprocess.run(
                ["git", "clone", "--depth=1", UPSTREAM_URL, str(upstream)],
                check=True,
            )

        rev = subprocess.check_output(
            ["git", "-C", str(upstream), "rev-parse", "--short", "HEAD"],
            text=True,
        ).strip()
        print(f"Syncing from nishant713/woa-pipa-v2 @ {rev}")

        for src_rel, dst_rel in DRIVER_MAP.items():
            src_dir = upstream / src_rel
            if not src_dir.is_dir():
                raise FileNotFoundError(f"Missing upstream directory: {src_dir}")
            copy_tree_clean(src_dir, repo_root / dst_rel)

        # Keep pipa-audio's template INF as .inx in pkg/ so DISM /Recurse only sees the built INF
        audio_pkg = repo_root / "Drivers/Audio/pipa-audio/pkg"
        audio_inf = audio_pkg / "pipa-audio.inf"
        audio_inx = audio_pkg / "pipa-audio.inx"
        if audio_inf.exists():
            shutil.move(str(audio_inf), str(audio_inx))

        # Keep pipasensors template INF as .inx so built stamped INF stays separate
        sensors_dir = repo_root / "Drivers/Sensors/pipasensors"
        sensors_inf = sensors_dir / "dby-sensors.inf"
        sensors_inx = sensors_dir / "dby-sensors.inx"
        if sensors_inf.exists():
            shutil.move(str(sensors_inf), str(sensors_inx))

        # Sync QualcommPEP
        pep_src = upstream / "pep/QualcommPEP"
        pep_dst = repo_root / "Platform/Drivers/SOC/PEP/QualcommPEP"
        copy_tree_clean(pep_src, pep_dst)

        patch_pipavcam(repo_root)

        rev_file = repo_root / "UPSTREAM_SYNC.txt"
        rev_file.write_text(f"nishant713/woa-pipa-v2 {rev}\n", encoding="utf-8")


if __name__ == "__main__":
    main()
