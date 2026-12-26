#!/usr/bin/env python3
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / "scripts/nethunter-rustdesk-prepare-proot.py"


def mode(path):
    return stat.S_IMODE(os.lstat(path).st_mode)


def main():
    with tempfile.TemporaryDirectory(prefix="kali-proot-perms-") as temp:
        base = Path(temp)
        rootfs = base / "rootfs"
        manifest = base / "directory-access.json"
        dirs = [
            rootfs,
            rootfs / "var/lib/apt/lists",
            rootfs / "var/lib/dpkg",
            rootfs / "var/cache/apt",
            rootfs / "usr/bin",
            rootfs / "usr/lib",
            rootfs / "etc/credstore",
        ]
        for path in dirs:
            path.mkdir(parents=True, exist_ok=True)
            path.chmod(0o700 if path.name == "credstore" else 0o755)

        binary = rootfs / "usr/bin/ping"
        binary.write_text("preserve-file-mode-and-owner\n")
        binary.chmod(0o4755)
        link = rootfs / "usr/bin/ping-link"
        link.symlink_to(binary.name)

        before = {
            str(path): (os.lstat(path).st_uid, os.lstat(path).st_gid, mode(path))
            for path in dirs
        }
        file_before = (os.stat(binary).st_uid, os.stat(binary).st_gid, mode(binary))
        link_before = os.lstat(link).st_gid

        args = [sys.executable, str(HELPER)]
        subprocess.run(
            args + ["apply", str(rootfs), str(os.getuid()), str(os.getgid()), str(manifest)],
            check=True, capture_output=True, text=True,
        )
        assert manifest.is_file()
        subprocess.run(
            args + ["check", str(rootfs), "0", "0", str(manifest)],
            check=True, capture_output=True, text=True,
        )
        for path in dirs:
            st = os.lstat(path)
            assert st.st_gid == os.getgid(), path
            assert mode(path) & 0o070 == 0o070, path

        assert (os.stat(binary).st_uid, os.stat(binary).st_gid, mode(binary)) == file_before
        assert link.is_symlink() and os.lstat(link).st_gid == link_before

        duplicate = subprocess.run(
            args + ["apply", str(rootfs), str(os.getuid()), str(os.getgid()), str(manifest)],
            capture_output=True, text=True,
        )
        assert duplicate.returncode != 0, "existing restore manifest must never be overwritten"

        subprocess.run(
            args + ["restore", str(rootfs), str(os.getuid()), str(os.getgid()), str(manifest)],
            check=True, capture_output=True, text=True,
        )
        for path in dirs:
            st = os.lstat(path)
            assert (st.st_uid, st.st_gid, mode(path)) == before[str(path)], path
        assert (os.stat(binary).st_uid, os.stat(binary).st_gid, mode(binary)) == file_before
        assert link.is_symlink()
    print("NETHUNTER_RUSTDESK_PROOT_PERMISSION_TESTS=PASS")


if __name__ == "__main__":
    main()
