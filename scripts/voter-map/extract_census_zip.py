#!/usr/bin/env python3
"""Extract a Census shapefile zip into its own new, empty folder.

    python3 -I scripts/voter-map/extract_census_zip.py <zip> <dest folder>

The zip is untrusted data. Only plain member names (no folders, no absolute paths, no "..", no links) that end in
.shp, .shx, .dbf, .prj, .cpg or .xml are accepted; anything else stops the extraction before a byte is written.
The destination must not exist or must be empty. If it already holds exactly this zip's members with the same
sizes and CRC-32 values, nothing is written and the script reports that it reused it.
Python standard library only.
"""

import argparse
import os
import stat
import sys
import zipfile
import zlib

ALLOWED_SUFFIXES = (".shp", ".shx", ".dbf", ".prj", ".cpg", ".xml")
MAX_MEMBER_BYTES = 512 * 1024 * 1024


def checked_members(archive):
    members = []
    for info in archive.infolist():
        name = info.filename
        if info.is_dir():
            raise SystemExit(f"refusing folder member: {name!r}")
        if not name or "/" in name or "\\" in name or name.startswith(".") or ".." in name:
            raise SystemExit(f"refusing member name: {name!r}")
        if os.path.isabs(name) or ":" in name or "\x00" in name:
            raise SystemExit(f"refusing member name: {name!r}")
        if not name.lower().endswith(ALLOWED_SUFFIXES):
            raise SystemExit(f"refusing member type: {name!r}")
        mode = (info.external_attr >> 16) & 0xFFFF
        if mode and not (stat.S_ISREG(mode) or stat.S_IFMT(mode) == 0):
            raise SystemExit(f"refusing non-regular member (link or device): {name!r}")
        if info.file_size > MAX_MEMBER_BYTES:
            raise SystemExit(f"refusing oversized member: {name!r} ({info.file_size} bytes)")
        members.append(info)
    names = [info.filename for info in members]
    if len(set(names)) != len(names):
        raise SystemExit("refusing zip with duplicate member names")
    return members


def crc32_of(path):
    crc = 0
    with open(path, "rb") as handle:
        while True:
            chunk = handle.read(1 << 20)
            if not chunk:
                return crc & 0xFFFFFFFF
            crc = zlib.crc32(chunk, crc)


def matches_existing(dest, members):
    present = sorted(os.listdir(dest))
    if present != sorted(info.filename for info in members):
        return False
    for info in members:
        path = os.path.join(dest, info.filename)
        if os.path.islink(path) or not os.path.isfile(path):
            return False
        if os.path.getsize(path) != info.file_size or crc32_of(path) != info.CRC:
            return False
    return True


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("zip_path")
    parser.add_argument("dest")
    args = parser.parse_args(argv)

    dest = os.path.abspath(args.dest)
    with zipfile.ZipFile(args.zip_path) as archive:
        members = checked_members(archive)
        if os.path.lexists(dest):
            if os.path.islink(dest) or not os.path.isdir(dest):
                raise SystemExit(f"destination is not a folder: {dest}")
            if os.listdir(dest):
                if matches_existing(dest, members):
                    print(f"reused {dest} ({len(members)} members already match the zip)")
                    return 0
                raise SystemExit(f"destination is not empty and does not match the zip: {dest}")
        else:
            os.makedirs(dest)
        for info in members:
            target = os.path.join(dest, info.filename)
            with archive.open(info) as source, open(target, "xb") as out:
                written = 0
                while True:
                    chunk = source.read(1 << 20)
                    if not chunk:
                        break
                    written += len(chunk)
                    if written > info.file_size:
                        raise SystemExit(f"member larger than its header says: {info.filename!r}")
                    out.write(chunk)
            os.chmod(target, 0o644)
        print(f"extracted {len(members)} members into {dest}")
        for info in members:
            print(f"  {info.filename}  {info.file_size} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
