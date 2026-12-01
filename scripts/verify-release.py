#!/usr/bin/env python3
"""Verify the actual signed Release bundle, including sandbox print permission."""
import pathlib
import json
import plistlib
import subprocess
import sys
import hashlib

app = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else
                   '/tmp/ViePDF-package-build/Build/Products/Release/ViePDF.app')
expected_build = sys.argv[2] if len(sys.argv) > 2 else '33'
expected_name = sys.argv[3] if len(sys.argv) > 3 else 'ViePDF'
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
signed = subprocess.run(['codesign', '-d', '--entitlements', '-', '--xml', str(app)],
                        capture_output=True, check=True)
entitlements = plistlib.loads(signed.stdout)
signature = subprocess.run(['codesign', '-d', '-vv', str(app)],
                           capture_output=True, check=True).stderr.decode()
strict = subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)],
                        capture_output=True)
binary = app / 'Contents/MacOS' / info['CFBundleExecutable']
architectures = subprocess.check_output(['lipo', '-archs', str(binary)], text=True).split()
# Shortcut actions were removed in build 56 at the owner's request: the app
# must ship no App Intents actions.
intent_file = app / 'Contents/Resources/Metadata.appintents/extract.actionsdata'
shipped_actions = json.loads(intent_file.read_text()).get('actions', {}) if intent_file.exists() else {}
no_shortcut_actions = not shipped_actions
checks = [
    ('R01', info['CFBundleVersion'] == expected_build, 'Expected build version'),
    ('R02', strict.returncode == 0, 'Deep strict code signature'),
    ('R03', entitlements.get('com.apple.security.app-sandbox') is True, 'App Sandbox enabled'),
    ('R04', entitlements.get('com.apple.security.print') is True, 'Printing permitted in signed sandbox'),
    ('R05', entitlements.get('com.apple.security.files.user-selected.read-write') is True, 'User-selected PDF access'),
    ('R06', entitlements.get('com.apple.security.files.downloads.read-write') is True, 'Export access in Downloads'),
    ('R07', entitlements.get('com.apple.security.get-task-allow') is not True, 'Release does not permit debugger attachment'),
    ('R08', 'runtime' in signature, 'Hardened runtime enabled'),
    ('R09', architectures == ['arm64'], 'Expected Apple Silicon binary'),
    ('R10', info.get('CFBundleDisplayName') == expected_name and info.get('CFBundleName') == expected_name, 'Application display name and bundle name'),
    ('R11', info.get('CFBundleIdentifier') == 'com.local.mopdf', 'Stable bundle identity preserves existing sandbox and preferences'),
    ('R12', info.get('CFBundleExecutable') == expected_name and app.name == expected_name + '.app', 'Application bundle and executable use the new brand'),
    ('R13', no_shortcut_actions, 'No Shortcut actions ship (feature removed in build 56)'),
]
# Build 56 removed original-content editing and with it the bundled PDFium
# engine; nothing native may be loaded from Resources any more.
engine = app / 'Contents/Resources/PDFEngine'
no_bundled_engine = not engine.exists() and not any(app.rglob('libpdfium*'))
checks.append(('R14', no_bundled_engine, 'No bundled PDFium engine (feature removed in build 56)'))
for identifier, passed, detail in checks:
    print(f"{'PASS' if passed else 'FAIL'} [{identifier}] {detail}")
print(f'TOTAL {len(checks)}; PASS {sum(c[1] for c in checks)}; FAIL {sum(not c[1] for c in checks)}')
if not all(c[1] for c in checks):
    sys.exit(1)
