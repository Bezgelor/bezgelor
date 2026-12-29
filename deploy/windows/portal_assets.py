"""Install the pinned portal tools on native x86-64 runners using system TLS."""
import base64
import hashlib
import io
import os
from pathlib import Path
import subprocess
import tarfile


def download(url):
    return subprocess.check_output([
        "curl", "--fail", "--silent", "--show-error", "--location",
        "--proto", "=https", "--retry", "3", url,
    ])


def install():
    windows = os.name == "nt"
    target = "windows-x64.exe" if windows else "linux-x64"
    checksum = ("27e14fd9c0872281464da9c0991709e0f7cadedc60e4acfac371299246d54669" if windows
                else "5eeee66ea237eae9a160fa3314fd0cf76ab993551a99fafb16fa1db6c6b90289")
    tailwind = download("https://github.com/tailwindlabs/tailwindcss/releases/download/"
                        f"v4.1.12/tailwindcss-{target}")
    if hashlib.sha256(tailwind).hexdigest() != checksum:
        raise ValueError("Unexpected Tailwind 4.1.12 release asset")

    package = "win32-x64" if windows else "linux-x64"
    integrity = ("nOT2vZNw6hJ+z43oP1SPea/G/6AbN6X+bGNhNuq8NtRHy4wsMhw765IKLNmnjek7GvjWBYQ8Q5VBoYTFg9y1UQ==" if windows
                 else "6e0cvXwzOnVWJHq+mskP8DNSrKBr1bULBvnFLpc1KY+d+irZSgZ02TGse5FsafKS5jg2e4pbvK6TPXaF/A6+CA==")
    bundle = download(f"https://registry.npmjs.org/@esbuild/{package}/-/{package}-0.25.4.tgz")
    if hashlib.sha512(bundle).digest() != base64.b64decode(integrity):
        raise ValueError("Unexpected esbuild 0.25.4 package")
    with tarfile.open(fileobj=io.BytesIO(bundle), mode="r:gz") as archive:
        esbuild = archive.extractfile("package/esbuild.exe" if windows else "package/bin/esbuild").read()

    for name, content in [(f"tailwind-{target}", tailwind), (f"esbuild-{package}", esbuild)]:
        binary = Path("_build") / name
        binary.write_bytes(content)
        binary.chmod(0o755)


if __name__ == "__main__":
    install()
