# SPDX-License-Identifier: MIT
"""Install project bootloader and latest project firmware on FNIRSI DLA-16 Plus or DLA-32 Plus, case closed.

usage: python dla_install_bootloader.py --model 16
       python dla_install_bootloader.py --model 32

Script downloads every file it needs, checks them, asks before it writes, then installs bootloader and firmware.
Analyzer that has project bootloader already gets only firmware. Run script again after any interruption.

--prepare-only  download and check files, do not touch analyzer
--yes           do not ask before writing
--folder DIR    folder for downloaded files (default: dla_files)

On Windows script works with WinUSB driver and with WCH's driver, which FNIRSI's program installs. Close bitoscope
and FNIRSI's program first.

Needs Python 3.10 or later and: pip install pyusb libusb-package
"""
import argparse
import hashlib
import importlib.util
import io
import json
import os
import re
import subprocess
import sys
import urllib.request
import zipfile
from dataclasses import dataclass

REPOSITORY = "megabyte1024/fnirsi-dla-firmware"
FILE_BY_HASH = f"https://api.github.com/repos/{REPOSITORY}/git/blobs/"
LATEST_RELEASE = f"https://api.github.com/repos/{REPOSITORY}/releases/latest"
README = f"https://github.com/{REPOSITORY}#readme"
FNIRSI_ZIP = ("http://www.fnirsi.com.cn/uploads/file1/20260829/"
              "f42fd117cf13ef3b8f8c60af582a3fb01787975944503.zip")
DOWNLOAD_TIMEOUT_S = 60
DOWNLOAD_ATTEMPTS = 3
DOWNLOAD_LIMIT = 16 * 1024 * 1024


@dataclass(frozen=True)
class Download:
    name: str
    url: str
    sha256: str
    zipped: bool = False


COMMON_FILES = (
    Download("dla_flash.py", FILE_BY_HASH + "af151fdef62c0579cc1f04c02c412c7142b322a2",
             "85cc02295bedb89c8c0e173e2796a10c1920977acac33cae07d6d51891f87805"),
    Download("dla_pack.py", FILE_BY_HASH + "6266726af925d6633088e3686a1333ce6c4157b5",
             "eb82d469400863616583f47f25f8a08ed1f2e7b1f2234f8f60349b48471e4ead"),
    Download("dla_installer.bin", f"https://github.com/{REPOSITORY}/releases/download/v0.93/dla_installer.bin",
             "ba94fc4fe65345187515d0a04cc926b92bda10efc6e7dae4067da76a6e60f620"),
)
FNIRSI_FILES = {
    16: Download("DLA32_V1.1_26052116.bin", FNIRSI_ZIP,
                 "ffabe34478ef69a8b7108b7f1862a7c203f4b71744d4812d8397d812ce30aa4a", zipped=True),
    32: Download("DLA32_V1.1_26052132.bin", FNIRSI_ZIP,
                 "c5a630ef268f9fdd3abba0fdd39b320954a69a78d24e2cc5d1a5dbfbcb2d808e", zipped=True),
}

WARNING = """
This replaces FNIRSI's bootloader for good. FNIRSI's firmware can be installed again later.
Installing through FNIRSI's bootloader has never been tried on real analyzer. If it fails, repair needs
case open (SW4 bridged). Writing takes about 5 minutes: do not unplug analyzer meanwhile.
"""


class InstallError(Exception):
    pass


def missing_packages():
    return [package for module, package in (("usb", "pyusb"), ("libusb_package", "libusb-package"))
            if importlib.util.find_spec(module) is None]


def open_url(url):
    headers = {"User-Agent": "dla-install-bootloader"}
    if url.startswith(FILE_BY_HASH):
        headers["Accept"] = "application/vnd.github.raw+json"
    request = urllib.request.Request(url, headers=headers)
    for attempt in range(1, DOWNLOAD_ATTEMPTS + 1):
        try:
            with urllib.request.urlopen(request, timeout=DOWNLOAD_TIMEOUT_S) as answer:
                return answer.read(DOWNLOAD_LIMIT)
        except OSError:
            if attempt == DOWNLOAD_ATTEMPTS:
                raise


def has_checksum(data, sha256):
    return hashlib.sha256(data).hexdigest() == sha256


def present(path, sha256):
    try:
        with open(path, "rb") as handle:
            return has_checksum(handle.read(), sha256)
    except FileNotFoundError:
        return False


def unzipped(item, data):
    try:
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            for member in archive.namelist():
                if member.rsplit("/", 1)[-1] == item.name:
                    return archive.read(member)
    except zipfile.BadZipFile as error:
        raise InstallError(f"{item.name}: {item.url} is no ZIP file ({error})") from error
    raise InstallError(f"{item.name}: not found in {item.url}")


def fetched(name, url):
    try:
        return open_url(url)
    except OSError as error:
        raise InstallError(f"cannot download {name} from {url}: {error}") from error


def fetch(item, folder):
    path = os.path.join(folder, item.name)
    if present(path, item.sha256):
        print(f"  {item.name}: already here")
        return path
    print(f"  {item.name}: downloading ...", flush=True)
    data = fetched(item.name, item.url)
    if item.zipped:
        data = unzipped(item, data)
    if not has_checksum(data, item.sha256):
        raise InstallError(f"{item.name}: checksum of download is wrong; file not kept")
    with open(path, "wb") as handle:
        handle.write(data)
    return path


def latest_firmware(model):
    try:
        assets = json.loads(fetched("list of releases", LATEST_RELEASE))["assets"]
        found = [asset for asset in assets if re.fullmatch(rf"dla{model}_[0-9.]+_fpga_[0-9]+\.bin", asset["name"])]
        if len(found) != 1:
            raise InstallError(f"latest release holds {len(found)} firmware files for DLA-{model}, expected 1")
        digest = re.fullmatch("sha256:([0-9a-f]{64})", found[0].get("digest") or "")
        if digest is None:
            raise InstallError(f"{found[0]['name']}: release names no SHA-256 checksum")
        return Download(found[0]["name"], found[0]["browser_download_url"], digest[1])
    except (ValueError, KeyError, TypeError) as error:
        raise InstallError(f"list of releases cannot be read ({LATEST_RELEASE})") from error


def run_script(*arguments):
    child = subprocess.Popen([sys.executable, "-B", "-u", *arguments], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    seen = bytearray()
    while piece := child.stdout.read1(4096):
        seen += piece
        print(piece.decode("utf-8", "replace").replace("\r\n", "\n"), end="", flush=True)
    child.stdout.close()
    return child.wait(), seen.decode("utf-8", "replace")


def needs_bootloader(status, model):
    other = 48 - model
    if f"DLA-{other}:" in status:
        raise InstallError(f"connected analyzer is DLA-{other}, not DLA-{model}; nothing written")
    if "FNIRSI's firmware" in status or "FNIRSI's bootloader" in status:
        return True
    if "project firmware" in status or "bootloader running (waiting for firmware)" in status:
        return False
    raise InstallError("answer of analyzer is not known; nothing written")


def packed_installer(folder, model, pack_script, installer, fnirsi_file):
    path = os.path.join(folder, f"installer_dla{model}.bin")
    code, _ = run_script(pack_script, "pack", "--mcu", installer, "--vendor", fnirsi_file, "--model", str(model),
                         "-o", path)
    if code != 0:
        raise InstallError("installer file could not be packed; nothing written")
    return path


def install(options):
    os.makedirs(options.folder, exist_ok=True)
    flash_file, pack_file, installer_file = COMMON_FILES
    model_option = ["--dla32"] if options.model == 32 else []

    print("Install scripts:")
    flash_script = fetch(flash_file, options.folder)
    pack_script = fetch(pack_file, options.folder)

    bootloader_wanted = True
    if not options.prepare_only:
        print("\nAsking analyzer what runs on it ...")
        code, status = run_script(flash_script, "status")
        if code != 0:
            raise InstallError(f"analyzer cannot be used; nothing written. Help: {README}")
        bootloader_wanted = needs_bootloader(status, options.model)

    print("\nFirmware files:")
    firmware = fetch(latest_firmware(options.model), options.folder)
    if bootloader_wanted:
        installer = packed_installer(options.folder, options.model, pack_script,
                                     fetch(installer_file, options.folder),
                                     fetch(FNIRSI_FILES[options.model], options.folder))
    if options.prepare_only:
        print(f"\nFiles are ready in {os.path.abspath(options.folder)}. Analyzer was not touched.")
        return

    if bootloader_wanted:
        print(WARNING)
        if not options.yes and input("Type yes to continue: ").strip().lower() != "yes":
            raise InstallError("nothing written")
        print("\nStep 1 of 2: bootloader")
        code, text = run_script(flash_script, "full", installer, "--force", *model_option)
        if code != 0 or "Bootloader installed" not in text:
            raise InstallError("new bootloader is not confirmed. Unplug analyzer, plug it in again and run this script "
                               "again: it finds out what is on analyzer and goes on from there. If analyzer never "
                               f"answers, see {README}, section 'Optional: project bootloader with case open'")
        print("\nStep 2 of 2: firmware")
    else:
        print("\nProject bootloader is already on analyzer: installing only firmware.")

    code, text = run_script(flash_script, "full", firmware, *model_option)
    if code != 0 or "waits in its bootloader" in text:
        raise InstallError("project bootloader is on analyzer, but firmware is not. Unplug analyzer, plug it in again "
                           "and run this script again")
    print(f"\n{os.path.basename(firmware)} is installed. Now unplug analyzer and plug it in again.\n"
          "It works with bitoscope 0.6.0 or later: https://github.com/megabyte1024/bitoscope-dist/releases")


def make_parser():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter,
                                     usage=argparse.SUPPRESS)
    parser.add_argument("--model", type=int, choices=(16, 32), required=True)
    parser.add_argument("--prepare-only", action="store_true")
    parser.add_argument("--yes", action="store_true")
    parser.add_argument("--folder", default="dla_files")
    return parser


def main(argv=None):
    options = make_parser().parse_args(argv)
    missing = missing_packages()
    if missing:
        print(f"Python packages are missing. Install them:  pip install {' '.join(missing)}")
        return 1
    try:
        install(options)
    except InstallError as error:
        print(f"\nSTOPPED: {error}.")
        return 1
    except KeyboardInterrupt:
        print("\nStopped by user. Run this script again to go on.")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
