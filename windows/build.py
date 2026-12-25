import argparse
from pathlib import Path
import hashlib
import mmap
import os
import re
import shutil
import struct
import subprocess
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[1]
WINDOWS_BUILD_DIR = ROOT / "build" / "windows"
WINDOWS_ICON_PATH = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
CHINESE_TRANSLATION_PATH = ROOT / "windows" / "ChineseSimplified.isl"
CHINESE_TRANSLATION_URL = (
    "https://cdn.jsdelivr.net/gh/kira-96/"
    "Inno-Setup-Chinese-Simplified-Translation@"
    "1ace6a485174288c7416d0979cc2db1f0990f95a/ChineseSimplified.isl"
)
CHINESE_TRANSLATION_SHA256 = (
    "bc76580176cba3303fb4b0edfd4c65557cc57dad09d1efc3f8d16557c0f2d694"
)


def run(command):
    executable = shutil.which(command[0])
    if executable is None:
        raise FileNotFoundError(command[0])
    subprocess.run([executable, *command[1:]], check=True, cwd=ROOT)


def read_version():
    content = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
    match = re.search(r"^version:\s*([^\s]+)", content, re.MULTILINE)
    if match is None:
        raise RuntimeError("pubspec.yaml does not contain a version field")
    version = match.group(1)
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:-rc\.[0-9]+)?\+[0-9]+", version):
        raise ValueError(f"Unsafe package version: {version}")
    return version


def require_non_empty_file(path):
    if not path.is_file():
        raise FileNotFoundError(path)
    if path.stat().st_size <= 0:
        raise RuntimeError(f"{path} is empty")


def architecture_paths(arch):
    if arch not in ("x64", "arm64"):
        raise ValueError(f"Unsupported Windows architecture: {arch}")
    runner = WINDOWS_BUILD_DIR / arch / "runner"
    suffix = "windows" if arch == "x64" else "windows-arm64"
    template = ROOT / "windows" / ("build.iss" if arch == "x64" else "build_arm64.iss")
    return runner, suffix, template


def remove_build_directory(path):
    # Resolve before recursive deletion, including junctions and symlinks.
    resolved = path.resolve()
    build_root = WINDOWS_BUILD_DIR.resolve()
    if resolved == build_root or not resolved.is_relative_to(build_root):
        raise ValueError(f"Build cleanup escapes its root: {path}")
    if path.exists():
        shutil.rmtree(path)


def clean_windows_runner_build(arch="x64"):
    runner, _, _ = architecture_paths(arch)
    remove_build_directory(runner)


def create_portable_zip(version, arch="x64", *, subtitle_test=False):
    runner, suffix, _ = architecture_paths(arch)
    release_dir = runner / "Release"
    if not release_dir.is_dir():
        raise FileNotFoundError(release_dir)

    prefix = "VeneraNext-SubtitleTest" if subtitle_test else "VeneraNext"
    package_dir = WINDOWS_BUILD_DIR / f"{prefix}-{version}-{suffix}"
    zip_path = package_dir.with_name(package_dir.name + ".zip")
    if zip_path.exists():
        zip_path.unlink()
    if package_dir.exists():
        remove_build_directory(package_dir)

    try:
        shutil.copytree(release_dir, package_dir)
        shutil.make_archive(
            str(zip_path.with_suffix("")),
            "zip",
            WINDOWS_BUILD_DIR,
            package_dir.name,
        )
        require_non_empty_file(zip_path)
        return zip_path
    finally:
        if package_dir.exists():
            remove_build_directory(package_dir)


def validate_icon_resources():
    require_non_empty_file(WINDOWS_ICON_PATH)


def ensure_chinese_translation():
    if CHINESE_TRANSLATION_PATH.exists():
        return

    request = Request(
        CHINESE_TRANSLATION_URL,
        headers={"User-Agent": "VeneraNext-Windows-Build"},
    )
    with urlopen(request, timeout=30) as response:
        content = response.read()
    if not content:
        raise RuntimeError("Downloaded ChineseSimplified.isl is empty")
    digest = hashlib.sha256(content).hexdigest()
    if digest != CHINESE_TRANSLATION_SHA256:
        raise RuntimeError(
            "Downloaded ChineseSimplified.isl failed SHA256 verification: "
            f"{digest}"
        )

    temporary_path = CHINESE_TRANSLATION_PATH.with_suffix(".isl.tmp")
    temporary_path.write_bytes(content)
    temporary_path.replace(CHINESE_TRANSLATION_PATH)


def normalize_installer_metadata(path, version, product_name="VeneraNext"):
    # Inno Setup 6.7 copies values into space-filled VERSIONINFO fields. SignPath
    # compares the literal strings. Keep every block and the setup payload in place.
    header = (struct.pack("<HH", 52, 0) + "VS_VERSION_INFO\0".encode("utf-16le")
              + b"\0\0" + struct.pack("<I", 0xFEEF04BD))
    with path.open("r+b") as file, mmap.mmap(file.fileno(), 0) as image:
        start = image.find(header) - 2
        if start < 0 or image.find(header, start + 3) != -1:
            raise ValueError("Expected one installer VERSIONINFO resource")
        size, = struct.unpack_from("<H", image, start)
        resource = bytearray(image[start:start + size])
        for key, expected in [("ProductName", product_name), ("ProductVersion", version),
                              ("FileVersion", version)]:
            label = (key + "\0").encode("utf-16le")
            entry = resource.find(label) - 6
            if entry < 0 or resource.count(label) != 1:
                raise ValueError(f"Expected one installer {key} field")
            length, chars, kind = struct.unpack_from("<HHH", resource, entry)
            value = (entry + 6 + len(label) + 3) & ~3
            end = value + 2 * chars
            if (kind != 1 or end != entry + length or end > len(resource) or
                    resource[value:end] != (expected.ljust(chars - 1) + "\0").encode("utf-16le")):
                raise ValueError(f"Unexpected installer {key}")
            text = (expected + "\0").encode("utf-16le")
            struct.pack_into("<H", resource, entry + 2, len(text) // 2)
            resource[value:end] = text.ljust(2 * chars, b"\0")
        image[start:start + size] = resource


def build_installer(full_version, arch="x64", *, subtitle_test=False):
    version, _, build = full_version.partition("+")
    numeric_version = version.split("-")[0] + "." + (build or "0")
    _, suffix, iss_path = architecture_paths(arch)
    iss_content = iss_path.read_bytes()
    rendered = iss_content.decode("utf-8").replace("{{version}}", version)
    rendered = rendered.replace("{{full_version}}", full_version)
    rendered = rendered.replace("{{numeric_version}}", numeric_version)
    rendered = rendered.replace("{{root_path}}", str(ROOT))
    prefix = "VeneraNext-SubtitleTest" if subtitle_test else "VeneraNext"
    installer_path = WINDOWS_BUILD_DIR / f"{prefix}-{version}-{suffix}-installer.exe"

    if installer_path.exists():
        installer_path.unlink()

    try:
        iss_path.write_text(rendered, encoding="utf-8")
        ensure_chinese_translation()
        profile = ["/DSubtitleTest"] if subtitle_test else []
        run(["iscc", *profile, str(iss_path)])
    finally:
        iss_path.write_bytes(iss_content)

    require_non_empty_file(installer_path)
    product_name = "VeneraNext Subtitle Test" if subtitle_test else "VeneraNext"
    normalize_installer_metadata(installer_path, full_version, product_name)
    return installer_path


def main(arch="x64", phase="all"):
    architecture_paths(arch)
    subtitle_test = os.environ.get("VENERA_SUBTITLE_TEST") == "true"
    if subtitle_test and arch != "x64":
        raise ValueError("The Windows subtitle test installer is available for x64")
    version = read_version()
    validate_icon_resources()
    if phase != "package":
        clean_windows_runner_build(arch)
        command = ["flutter", "build", "windows"]
        if subtitle_test:
            revision = os.environ.get("GITHUB_SHA", "uncommitted")[:12]
            command += ["--dart-define=VENERA_SUBTITLE_TEST=true", f"--dart-define=TEST_REVISION={revision}"]
        if arch == "arm64":
            command += ["--target-platform", "windows-arm64"]
        run(command)
    if phase != "compile":
        # Package the very same executable returned by the signing step.
        runner, _, _ = architecture_paths(arch)
        executable = "VeneraNextSubtitleTest.exe" if subtitle_test else "VeneraNext.exe"
        require_non_empty_file(runner / "Release" / executable)
        create_portable_zip(version.split("+")[0], arch, subtitle_test=subtitle_test)
        build_installer(version, arch, subtitle_test=subtitle_test)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Build Windows release packages")
    parser.add_argument("--arch", choices=("x64", "arm64"), default="x64")
    parser.add_argument("--phase", choices=("all", "compile", "package"), default="all")
    args = parser.parse_args()
    main(args.arch, args.phase)
