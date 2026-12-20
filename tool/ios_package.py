"""Package a Flutter device build without invoking the App Store export step."""

import argparse
import hashlib
import json
import plistlib
import re
import subprocess
import zipfile
from datetime import datetime, timezone
from pathlib import Path

STANDARD = 'newclass-unsigned.ipa'
EXTENDED = 'newclass-extended-unsigned.ipa'
BUNDLE = 'com.adnogpu.newclass'
EXTENSIONS = {'WidgetExtension', 'ShareExtension'}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def inspect_ipa(path, version, build):
    extended = path.name == EXTENDED
    root = 'Payload/Runner.app/'
    with zipfile.ZipFile(path) as archive:
        names = set(archive.namelist())
        check(archive.testzip() is None and len(names) == len(archive.infolist()), 'Invalid ZIP')
        for name in names:
            check(name.startswith('Payload/') and '..' not in name.split('/'), 'Unexpected path')
            check(not name.endswith(('.mobileprovision', '.p12', '.jks', '.p8', '.env', 'key.properties')), 'Unexpected signing file')
        check(root + '_CodeSignature/CodeResources' not in names, 'Runner is signed')
        plugins = {n.split('/')[3] for n in names if n.startswith(root + 'PlugIns/') and len(n.split('/')) > 4}
        expected = {name + '.appex' for name in EXTENSIONS} if extended else set()
        check(plugins == expected, 'Wrong extensions')
        for name in ['Runner', *(sorted(EXTENSIONS) if extended else [])]:
            base = root if name == 'Runner' else root + 'PlugIns/' + name + '.appex/'
            info = plistlib.loads(archive.read(base + 'Info.plist'))
            bundle = BUNDLE if name == 'Runner' else BUNDLE + '.' + name
            check(info['CFBundleIdentifier'] == bundle, 'Unexpected bundle identifier')
            check(info['CFBundleShortVersionString'] == version and info['CFBundleVersion'] == str(build), 'Version mismatch')
            check(info['CFBundleSupportedPlatforms'] == ['iPhoneOS'], 'Not a device build')
            check(archive.getinfo(base + name).external_attr >> 16 & 0o111, 'Missing executable permission')
        for framework in ('App', 'Flutter'):
            check(root + f'Frameworks/{framework}.framework/{framework}' in names, 'Missing framework')
        check(root + 'Frameworks/App.framework/flutter_assets/assets/campus_map.webp' in names, 'Missing campus map')
    return {'name': path.name, 'size': path.stat().st_size, 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}


def package(extended, output):
    payload = Path('build/ios-package/Payload')
    payload.mkdir(parents=True)
    app = payload / 'Runner.app'
    subprocess.run(['ditto', '--norsrc', 'build/ios/iphoneos/Runner.app', app], check=True)
    binaries = [app / 'Runner', *(app / 'Frameworks' / f'{n}.framework' / n for n in ('App', 'Flutter'))]
    if extended:
        binaries.extend(app / 'PlugIns' / f'{name}.appex' / name for name in EXTENSIONS)
    for binary in binaries:
        subprocess.run(['xcrun', 'lipo', binary, '-verify_arch', 'arm64'], check=True)
    check(subprocess.run(['codesign', '-d', app], capture_output=True).returncode != 0, 'Unexpected distribution signature')
    subprocess.run(['ditto', '-c', '-k', '--norsrc', '--keepParent', payload, output], check=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('mode', choices=['standard', 'extended', 'publish', 'check'])
    parser.add_argument('build', type=int)
    parser.add_argument('--out', type=Path, default=Path('build/ios-release'))
    args = parser.parse_args()
    version = re.search(r'^version: (\d+\.\d+\.\d+)\+', Path('pubspec.yaml').read_text('utf8'), re.M)[1]
    args.out.mkdir(parents=True, exist_ok=True)
    if args.mode in ('standard', 'extended'):
        output = args.out / (EXTENDED if args.mode == 'extended' else STANDARD)
        package(args.mode == 'extended', output)
        print(inspect_ipa(output, version, args.build))
        return
    assets = [inspect_ipa(args.out / STANDARD, version, args.build)]
    if (args.out / EXTENDED).is_file():
        assets.append(inspect_ipa(args.out / EXTENDED, version, args.build))
    if args.mode == 'check':
        metadata = json.loads((args.out / 'ios.json').read_bytes())
        check(metadata['assets'] == assets and metadata['versionCode'] == args.build and metadata['versionName'] == version, 'Incorrect release metadata')
        print(assets)
        return
    changes = subprocess.check_output(['python3', 'tool/release_notes.py', version]).decode('utf8').strip()
    warning = '未签名 IPA，仅供可自行签名的用户使用。普通 iOS 用户暂时无法直接安装。'
    notes = f'{warning}\n\n适用于 iOS 15 及以上。未上架 App Store，没有 Apple 分发签名，每次更新均需重新签名。标准版只含主应用。'
    if len(assets) > 1:
        notes += '增强版含桌面组件和分享扩展，需为主应用、扩展分别签名并配置相同的 App Group。'
    notes += ('\n\n已通过真机目标编译和模拟器自动化测试。尚未使用真实 iPhone 自签安装或学校账号验证。'
              '教务验证码需手动输入，后台刷新时间由 iOS 决定。以下为项目更新记录，部分功能仅适用于 Android。\n\n') + changes
    metadata = dict(versionName=version, versionCode=args.build,
                    publishedAt=datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'), notes=notes, assets=assets)
    (args.out / 'ios.json').write_text(json.dumps(metadata, ensure_ascii=False, indent=2) + '\n', 'utf8')
    (args.out / 'SHA256SUMS').write_text(''.join(f"{a['sha256']}  {a['name']}\n" for a in assets), 'utf8')
    (args.out / 'release.md').write_text(notes + '\n', 'utf8')


if __name__ == '__main__':
    main()
