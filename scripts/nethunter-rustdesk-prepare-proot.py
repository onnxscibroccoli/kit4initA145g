#!/usr/bin/env python3
"""Grant the Termux app group write access to PRoot rootfs directories, with a reversible manifest.

Only directory group ownership and directory group rwx bits change. File ownership,
file modes, file contents, and symlinks are never changed.
"""
import json
import os
import stat
import sys


def checked_root(value):
    if not os.path.isabs(value) or value == "/" or os.path.islink(value):
        raise ValueError("rootfs must be an absolute, non-symlink directory")
    root = os.path.realpath(value)
    if not os.path.isdir(root):
        raise ValueError("rootfs directory is missing")
    return root


def directories(root):
    for current, names, _files in os.walk(root, topdown=True, followlinks=False):
        keep = []
        for name in names:
            path = os.path.join(current, name)
            try:
                if stat.S_ISDIR(os.lstat(path).st_mode):
                    keep.append(name)
            except FileNotFoundError:
                continue
        names[:] = keep
        yield current


def under_root(root, path):
    try:
        return os.path.commonpath((root, os.path.realpath(path))) == root
    except ValueError:
        return False


def check_writable(root):
    required = (
        "var/lib/apt/lists",
        "var/lib/dpkg",
        "var/cache/apt",
        "usr/bin",
        "usr/lib",
        "etc",
    )
    missing = []
    for rel in required:
        path = os.path.join(root, rel)
        if not os.path.isdir(path) or not os.access(path, os.W_OK | os.X_OK):
            missing.append(path)
    if missing:
        for path in missing:
            print(f"NOT_WRITABLE={path}")
        print("KALI_PROOT_ROOTFS_WRITABLE=FAIL")
        return 77
    print("KALI_PROOT_ROOTFS_WRITABLE=PASS (KSU/DISU root context)")
    return 0

def apply(root, target_uid, target_gid, manifest):
    if os.path.exists(manifest):
        raise FileExistsError(f"refusing to overwrite recovery manifest: {manifest}")
    if under_root(root, manifest):
        raise ValueError("recovery manifest must be outside the Kali rootfs")

    entries = []
    for path in directories(root):
        info = os.lstat(path)
        entries.append({
            "path": path,
            "uid": info.st_uid,
            "gid": info.st_gid,
            "mode": stat.S_IMODE(info.st_mode),
        })

    os.makedirs(os.path.dirname(manifest), mode=0o700, exist_ok=True)
    temporary = manifest + f".tmp.{os.getpid()}"
    with open(temporary, "x", encoding="utf-8") as stream:
        json.dump({"rootfs": root, "directories": entries}, stream, indent=2)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    os.chown(temporary, target_uid, target_gid)
    os.chmod(temporary, 0o600)
    os.replace(temporary, manifest)

    changed = 0
    for entry in entries:
        path = entry["path"]
        os.chown(path, -1, target_gid, follow_symlinks=False)
        # Add group traversal/write without changing owner bits or special bits.
        os.chmod(path, entry["mode"] | 0o070, follow_symlinks=False)
        changed += 1

    print(f"KALI_PROOT_DIRECTORY_GROUP_ACCESS=APPLIED directories={changed}")
    print("KALI_PROOT_FILES_CHANGED=0")
    print(f"RESTORE_MANIFEST={manifest}")


def restore(root, manifest):
    with open(manifest, encoding="utf-8") as stream:
        data = json.load(stream)
    if data.get("rootfs") != root or not isinstance(data.get("directories"), list):
        raise ValueError("manifest does not match this rootfs")

    restored = skipped = 0
    for entry in reversed(data["directories"]):
        path = entry["path"]
        if not under_root(root, path) or not os.path.isdir(path) or os.path.islink(path):
            skipped += 1
            continue
        os.chown(path, int(entry["uid"]), int(entry["gid"]), follow_symlinks=False)
        os.chmod(path, int(entry["mode"]), follow_symlinks=False)
        restored += 1

    print(f"KALI_PROOT_DIRECTORY_GROUP_ACCESS=RESTORED directories={restored} skipped={skipped}")
    print(f"RESTORE_MANIFEST={manifest}")
    if skipped:
        raise RuntimeError("some manifest directories no longer exist; inspect before removing the manifest")


def main():
    if len(sys.argv) != 6 or sys.argv[1] not in ("check", "apply", "restore"):
        print("usage: prepare-kali-proot.py {check|apply|restore} ROOTFS APP_UID APP_GID MANIFEST", file=sys.stderr)
        return 64
    action, root_value, uid_value, gid_value, manifest = sys.argv[1:]
    root = checked_root(root_value)
    if action == "check":
        return check_writable(root)
    if action == "apply":
        apply(root, int(uid_value), int(gid_value), manifest)
    else:
        restore(root, manifest)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(f"KALI_PROOT_PERMISSION_ERROR={type(error).__name__}: {error}", file=sys.stderr)
        raise SystemExit(1)
