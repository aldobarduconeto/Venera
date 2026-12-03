"""Build the Windows release and package it with Inno Setup."""

from pathlib import Path
import os
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parent.parent


def app_version() -> str:
    pubspec = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
    match = re.search(r"^version:\s*([^+\s]+)", pubspec, re.MULTILINE)
    if not match:
        raise RuntimeError("Could not read the application version from pubspec.yaml")
    return match.group(1)


def main() -> None:
    version = app_version()
    flutter_build = ["flutter", "build", "windows", "--release"]
    if os.name == "nt":
        # Flutter is exposed as flutter.bat on Windows; execute it via cmd.exe.
        flutter_build = ["cmd", "/c", *flutter_build]
    subprocess.run(flutter_build, cwd=ROOT, check=True)

    template = (ROOT / "windows" / "build.iss").read_text(encoding="utf-8")
    script = template.replace("{{version}}", version).replace("{{root_path}}", str(ROOT))
    compiler = shutil.which("ISCC.exe") or shutil.which("iscc")
    if not compiler:
        fallback = Path(r"C:\Program Files (x86)\Inno Setup 6\ISCC.exe")
        if fallback.exists():
            compiler = str(fallback)
    if not compiler:
        raise RuntimeError("Inno Setup 6 compiler (ISCC.exe) was not found")

    with tempfile.NamedTemporaryFile("w", suffix=".iss", encoding="utf-8", delete=False) as file:
        file.write(script)
        generated_script = Path(file.name)
    try:
        subprocess.run([compiler, str(generated_script)], cwd=ROOT, check=True)
    finally:
        generated_script.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
