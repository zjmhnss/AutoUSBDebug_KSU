#!/usr/bin/env python3
"""Package AutoUSBDebug_KSU into a flashable SukiSU / KernelSU / Magisk module zip."""

import os
import re
import time
import zipfile

ROOT = os.path.dirname(os.path.abspath(__file__))
EXEC_FILES = {
    'META-INF/com/google/android/update-binary',
    'customize.sh',
    'service.sh',
    'daemon.sh',
    'action.sh',
    'uninstall.sh',
}
EXCLUDE_NAMES = {
    '.git',
    '.gitattributes',
    '.gitignore',
    'LICENSE',
    'README.md',
    'build.py',
    '__pycache__',
}


def read_version() -> str:
    prop_path = os.path.join(ROOT, 'module.prop')
    with open(prop_path, 'r', encoding='utf-8') as f:
        for line in f:
            if line.startswith('version='):
                ver = line.split('=', 1)[1].strip()
                return re.sub(r'[^A-Za-z0-9._-]', '_', ver)
    return 'v1.0.0'


def main() -> None:
    version = read_version()
    out_zip = os.path.join(ROOT, f'AutoUSBDebug_KSU_{version}.zip')
    now = time.localtime()[:6]
    count = 0

    with zipfile.ZipFile(out_zip, 'w', compression=zipfile.ZIP_DEFLATED) as zf:
        for cur_root, dirs, fnames in os.walk(ROOT):
            dirs[:] = sorted(d for d in dirs if d not in EXCLUDE_NAMES)
            for fn in sorted(fnames):
                if fn in EXCLUDE_NAMES or fn.endswith('.zip'):
                    continue
                full = os.path.join(cur_root, fn)
                rel = os.path.relpath(full, ROOT).replace(os.sep, '/')
                zi = zipfile.ZipInfo(rel, date_time=now)
                zi.create_system = 3
                mode = 0o100755 if rel in EXEC_FILES else 0o100644
                zi.external_attr = (mode & 0xFFFF) << 16
                with open(full, 'rb') as rf:
                    data = rf.read().replace(b'\r\n', b'\n')
                zf.writestr(zi, data)
                count += 1

    print(f'Packaged {count} files -> {out_zip} ({os.path.getsize(out_zip)} bytes)')


if __name__ == '__main__':
    main()
