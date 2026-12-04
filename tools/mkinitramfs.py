#!/usr/bin/env python3
"""Package a directory tree as an initramfs the Linux kernel can unpack.

macOS ships no cpio, so this writes the newc format directly. It is about forty
lines of header packing and it means the guest image can be built on the same
machine as the host binary, with no container or Linux tooling involved.

    tools/mkinitramfs.py -o build/guest/initramfs.cpio.gz \
        --dirs /proc /sys /dev /mnt/host \
        --file build/guest/init:/init

The output is gzip compressed, which is what VZLinuxBootLoader's
initialRamdiskURL expects.
"""

from __future__ import annotations

import argparse
import gzip
import io
import os
import stat
import sys

MAGIC = b"070701"
S_IFDIR = stat.S_IFDIR | 0o755
S_IFREG = stat.S_IFREG | 0o755
S_IFLNK = stat.S_IFLNK | 0o777


def entry(name: str, mode: int, data: bytes, ino: int) -> bytes:
    """One newc record: a 110-byte ASCII header, the name, then the payload,
    both padded to a four byte boundary."""
    encoded = name.encode() + b"\0"
    fields = [
        ino, mode, 0, 0, 1, 0,          # ino, mode, uid, gid, nlink, mtime
        len(data), 0, 0, 0, 0,          # filesize, devmajor, devminor, rdev*
        len(encoded), 0,                # namesize, check
    ]
    header = MAGIC + b"".join(f"{value:08X}".encode() for value in fields)
    out = header + encoded
    out += b"\0" * (-len(out) % 4)
    out += data
    out += b"\0" * (-len(data) % 4)
    return out


def build(dirs: list[str], files: list[tuple[str, str]]) -> bytes:
    buf = io.BytesIO()
    ino = 1

    buf.write(entry(".", S_IFDIR, b"", ino))
    ino += 1

    # parents before children, so the kernel never creates a file in a
    # directory that does not exist yet
    for path in sorted(dirs):
        parts = [p for p in path.strip("/").split("/") if p]
        for depth in range(1, len(parts) + 1):
            name = "/".join(parts[:depth])
            buf.write(entry(name, S_IFDIR, b"", ino))
            ino += 1

    for host_path, arcname in files:
        if os.path.islink(host_path):
            # a rootfs is full of symlinks (busybox applets); the archive stores
            # the target, not a copy of the file it points at
            data = os.readlink(host_path).encode()
            mode = S_IFLNK
        else:
            with open(host_path, "rb") as handle:
                data = handle.read()
            mode = S_IFREG
        buf.write(entry(arcname.strip("/"), mode, data, ino))
        ino += 1

    buf.write(entry("TRAILER!!!", 0, b"", 0))
    return buf.getvalue()


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("-o", "--output", required=True)
    parser.add_argument("--dirs", nargs="*", default=[])
    parser.add_argument("--file", action="append", default=[],
                        metavar="HOSTPATH:ARCPATH")
    parser.add_argument("--tree", action="append", default=[],
                        metavar="HOSTDIR:ARCDIR")
    args = parser.parse_args(argv)

    files = []
    for spec in args.file:
        if ":" not in spec:
            print(f"--file wants HOSTPATH:ARCPATH, got {spec}", file=sys.stderr)
            return 2
        host_path, arcname = spec.rsplit(":", 1)
        if not os.path.exists(host_path):
            print(f"missing {host_path}", file=sys.stderr)
            return 1
        files.append((host_path, arcname))

    # a whole directory tree, for a distro rootfs
    dirs = list(args.dirs)
    for spec in args.tree:
        if ":" not in spec:
            print(f"--tree wants HOSTDIR:ARCDIR, got {spec}", file=sys.stderr)
            return 2
        host_dir, arc_dir = spec.rsplit(":", 1)
        host_dir, arc_dir = host_dir.rstrip("/"), arc_dir.strip("/")
        for root, subdirs, filenames in os.walk(host_dir):
            for name in subdirs:
                full = os.path.join(root, name)
                rel = os.path.relpath(full, host_dir)
                if not os.path.islink(full):
                    dirs.append(f"{arc_dir}/{rel}")
            for name in filenames:
                full = os.path.join(root, name)
                rel = os.path.relpath(full, host_dir)
                files.append((full, f"{arc_dir}/{rel}"))

    archive = build(dirs, files)
    with gzip.open(args.output, "wb", compresslevel=9) as out:
        out.write(archive)

    print(f"{args.output}  {len(archive)} bytes uncompressed, {os.path.getsize(args.output)} compressed")
    for host_path, arcname in files:
        print(f"  /{arcname.strip('/')}  <- {host_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
