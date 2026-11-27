"""Write the Zig wrapper manifest from the packaged archives."""

import argparse
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


def write_manifest(file, prefix, archives):
    entries = []
    versions = set()
    with TemporaryDirectory() as cache:
        env = {**os.environ, "ZIG_GLOBAL_CACHE_DIR": cache}
        for archive in archives:
            _, version, suffix = archive.name.removesuffix(".tar.xz").split("-", 2)
            versions.add(version)
            fetched = subprocess.run(["zig", "fetch", archive], env=env, capture_output=True, text=True)
            if fetched.returncode:
                raise SystemExit(fetched.stderr.strip() or f"zig fetch failed for {archive}")
            for line in fetched.stderr.splitlines():
                if "failed to delete temporary directory" not in line:
                    print(line, file=sys.stderr)
            name = "angle_" + suffix.replace("-", "_")
            entries.append(f"""        .{name} = .{{
            .url = "{prefix}{archive.name}",
            .hash = "{fetched.stdout.strip()}",
            .lazy = true,
        }},
""")

    if len(versions) != 1:
        raise SystemExit("The ANGLE archives must all have the same version")
    version = versions.pop()
    file.write_text(f"""// Written by scripts/zon.py for each release.
.{{
    .name = .angle,
    .version = "{version}",
    .fingerprint = 0x81450980666d64, // Changing this has security and trust implications.
    .minimum_zig_version = "0.17.1",
    .dependencies = .{{
{"".join(entries)}    }},
    .paths = .{{ "build.zig", "build.zig.zon", "README.md", "LICENSE" }},
}}
""", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file", type=Path)
    parser.add_argument("url_prefix")
    parser.add_argument("archives", nargs="+", type=Path)
    args = parser.parse_args()
    write_manifest(args.file, args.url_prefix, args.archives)
