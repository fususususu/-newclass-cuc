"""Publish a small, deterministic snapshot of the two rolling GitHub releases."""

import argparse
import json
import re
import subprocess
from datetime import datetime, timezone
from pathlib import Path


CONTENT = Path(__file__).resolve().parents[1] / 'website' / 'content.json'
API = 'repos/adnogpu/newclass/releases'
APK = 'newclass.apk'
IPA = 'newclass-unsigned.ipa'
EXTENDED = 'newclass-extended-unsigned.ipa'
ICONS = {'cal', 'week', 'book', 'school', 'tune', 'clock'}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def text(value, limit):
    require(isinstance(value, str) and value.strip() and len(value) <= limit,
            'Invalid or empty text field')
    return value.strip()


def number(value):
    require(type(value) is int and 0 < value < 2**53, 'Expected a positive integer')
    return value


def content(data):
    features, faq = data['features'], data['faq']
    require(isinstance(features, list) and 1 <= len(features) <= 12, 'Invalid features')
    require(isinstance(faq, list) and 1 <= len(faq) <= 24, 'Invalid FAQ')
    require(all(item['icon'] in ICONS for item in features), 'Unknown feature icon')
    return {
        'intro': text(data['intro'], 240),
        'featureTitle': text(data['featureTitle'], 60),
        'features': [{'icon': item['icon'], 'title': text(item['title'], 60),
                      'text': text(item['text'], 400)} for item in features],
        'faq': [{'question': text(item['question'], 120),
                 'answer': text(item['answer'], 1200)} for item in faq],
    }


def github(path, *, binary=False, optional=False):
    accept = 'application/octet-stream' if binary else 'application/vnd.github+json'
    result = subprocess.run(['gh', 'api', f'{API}/{path}', '-H', f'Accept: {accept}'],
                            capture_output=True, timeout=45)
    if result.returncode:
        if optional and b'(HTTP 404)' in result.stderr:
            return None
        raise RuntimeError(f'GitHub API request failed for {path}')
    require(len(result.stdout) <= 2_000_000, 'Oversized GitHub response')
    payload = json.loads(result.stdout)
    require(isinstance(payload, dict), 'Expected a GitHub JSON object')
    return payload


def release(tag, *, optional=False):
    ios = tag == 'ios-unsigned'
    source = github(f'tags/{tag}', optional=optional)
    if source is None:
        require(optional, 'Missing required release')
        return None
    require(source['tag_name'] == tag and source['draft'] is False, 'Unpublished release')
    uploaded = {item['name']: item for item in source['assets'] if item['state'] == 'uploaded'}
    manifest = uploaded['ios.json' if ios else 'version.json']
    require(number(manifest['size']) <= 2_000_000, 'Oversized manifest')
    data = github(f"assets/{number(manifest['id'])}", binary=True)
    version = text(data['versionName'], 64)
    require(re.fullmatch(r'[0-9]+(?:\.[0-9]+){1,3}(?:[-+][a-zA-Z0-9.+-]+)?', version),
            'Invalid version name')
    date = datetime.fromisoformat(data['publishedAt'].replace('Z', '+00:00'))
    require(date.tzinfo is not None, 'Missing publication time zone')
    packages = data['assets'] if ios else [dict(data, name=data['apk'])]
    require(isinstance(packages, list), 'Invalid packages')
    assets = {}
    for item in packages:
        name = item['name']
        require(name in ((IPA, EXTENDED) if ios else (APK,)) and name not in assets,
                'Unexpected or duplicate package')
        size = number(item['size'])
        sha = item['sha256'].lower()
        require(re.fullmatch('[a-f0-9]{64}', sha), 'Invalid SHA-256')
        actual = uploaded[name]
        require(number(actual['size']) == size, f'Size mismatch for {name}')
        if actual.get('digest') is not None:
            require(actual['digest'] == f'sha256:{sha}', f'Digest mismatch for {name}')
        assets[name] = {'name': name, 'size': size, 'sha256': sha}
    require((IPA if ios else APK) in assets, 'Missing standard package')
    return {
        'versionName': version,
        'versionCode': number(data['versionCode']),
        'publishedAt': date.astimezone(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'notes': text(data['notes'], 32000),
        'assets': list(assets.values()),
    }


def publish(output, require_ios=False):
    # Only bootstrap without iOS. A transient 404 during a rolling upload must
    # not remove previously published packages from the website.
    if output.exists() and json.loads(output.read_text(encoding='utf-8'))['ios'] is not None:
        require_ios = True
    snapshot = {
        'schema': 1,
        'content': content(json.loads(CONTENT.read_text(encoding='utf-8'))),
        'android': release('latest'),
        'ios': release('ios-unsigned', optional=not require_ios),
    }
    encoded = json.dumps(snapshot, ensure_ascii=False, indent=2) + '\n'
    require(len(encoded.encode('utf-8')) <= 256 * 1024, 'Oversized snapshot')
    output.write_text(encoded, encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('--require-ios', action='store_true')
    args = parser.parse_args()
    publish(args.output, args.require_ios)
