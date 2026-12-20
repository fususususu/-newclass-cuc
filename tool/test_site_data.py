import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import site_data as site


ROOT = Path(__file__).resolve().parents[1]


def package(name):
    return {'name': name, 'size': 4096, 'sha256': 'a' * 64}


def manifest(version):
    return {'versionName': version, 'versionCode': 21, 'publishedAt': '2026-12-15T12:00:00+08:00',
            'notes': '### 课表\n\n- 新功能 <a href="https://example.org">测试</a>'}


def release(tag, packages, manifest_name, asset_id):
    return {'tag_name': tag, 'draft': False, 'assets': [
        {'id': asset_id, 'name': manifest_name, 'size': 512, 'state': 'uploaded'},
        *[{'state': 'uploaded', 'name': name, 'size': 4096, 'digest': 'sha256:' + 'a' * 64}
          for name in packages],
    ]}


class GithubTests(unittest.TestCase):
    @patch.object(subprocess, 'run')
    def test_only_optional_404_counts_as_absent(self, run):
        run.return_value = subprocess.CompletedProcess([], 1, b'', b'gh: Not Found (HTTP 404)')
        self.assertIsNone(site.github('tags/ios-unsigned', optional=True))
        with self.assertRaises(RuntimeError):
            site.github('tags/ios-unsigned')
        run.return_value = subprocess.CompletedProcess([], 1, b'', b'gh: Error (HTTP 503)')
        with self.assertRaises(RuntimeError):
            site.github('tags/ios-unsigned', optional=True)
        run.return_value = subprocess.CompletedProcess([], 0, b'null', b'')
        with self.assertRaises(ValueError):
            site.github('tags/ios-unsigned', optional=True)


class WebsiteTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.output = Path(temp.name) / 'site.json'
        self.responses = {
            'tags/latest': release('latest', [site.APK], 'version.json', 1),
            'assets/1': {**manifest('1.6.0'), **package(site.APK), 'apk': site.APK, 'history': []},
            'tags/ios-unsigned': release('ios-unsigned', [site.IPA, site.EXTENDED], 'ios.json', 2),
            'assets/2': {**manifest('1.5.0'), 'assets': [package(site.IPA), package(site.EXTENDED)]},
        }
        mock = patch.object(site, 'github', side_effect=lambda path, **kw: self.responses[path])
        mock.start()
        self.addCleanup(mock.stop)

    def snapshot(self):
        site.publish(self.output)
        return json.loads(self.output.read_text(encoding='utf-8'))

    def test_independent_versions_and_only_declared_assets(self):
        self.responses['assets/2']['assets'].pop()
        data = self.snapshot()
        self.assertEqual(data['android']['versionName'], '1.6.0')
        self.assertNotIn('history', data['android'])
        self.assertEqual(data['ios']['versionName'], '1.5.0')
        self.assertEqual(data['ios']['publishedAt'], '2026-12-15T04:00:00Z')
        self.assertEqual(data['ios']['assets'], [package(site.IPA)])
        self.assertTrue(data['content']['faq'])
        self.assertTrue(data['content']['features'])

    def test_initial_android_only(self):
        self.responses['tags/ios-unsigned'] = None
        self.assertIsNone(self.snapshot()['ios'])
        with self.assertRaises(ValueError):
            site.publish(self.output, require_ios=True)

    def test_later_missing_ios_does_not_erase_previous_release(self):
        self.snapshot()
        before = self.output.read_bytes()
        self.responses['tags/ios-unsigned'] = None
        with self.assertRaises(ValueError):
            site.publish(self.output)
        self.assertEqual(self.output.read_bytes(), before)

    def test_reject_partial_or_inconsistent_upload_without_overwriting(self):
        self.snapshot()
        before = self.output.read_bytes()
        actual = self.responses['tags/ios-unsigned']['assets'][-1]
        for change in [{'state': 'starter'}, {'size': 42}, {'digest': 'sha256:' + '0' * 64}]:
            with self.subTest(change=change), patch.dict(actual, change):
                with self.assertRaises((KeyError, ValueError)):
                    site.publish(self.output)
                self.assertEqual(self.output.read_bytes(), before)

    def test_reject_invalid_fields(self):
        for change in [{'apk': 'https://example.org'}, {'size': True}, {'sha256': 'bad'},
                       {'versionCode': 0}, {'versionName': '../x'}, {'publishedAt': '2026-01-01'}]:
            with self.subTest(change=change), patch.dict(self.responses['assets/1'], change):
                with self.assertRaises(ValueError):
                    site.publish(self.output)
        self.responses['tags/latest']['draft'] = True
        with self.assertRaises(ValueError):
            site.publish(self.output)
        data = json.loads(site.CONTENT.read_text(encoding='utf-8'))
        data['features'][0]['icon'] = 'https://example.org'
        with self.assertRaises(ValueError):
            site.content(data)

    def test_full_changelog_uses_v4_mirror(self):
        page = (ROOT / 'website' / 'index.html').read_text(encoding='utf-8')
        self.assertIn('href="https://v4.gh-proxy.org/https://raw.githubusercontent.com/adnogpu/newclass/main/CHANGELOG.md"', page)

    def test_edge_and_page_with_mocked_fetch(self):
        self.snapshot()
        subprocess.run(['node', '--input-type=module', '-e', NODE_TEST, str(self.output)],
                       cwd=ROOT / 'website', check=True, timeout=15)


NODE_TEST = r'''
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
const source = readFileSync('edge-functions/api/site.js', 'utf8');
const { onRequest } = await import('data:text/javascript,' + encodeURIComponent(source));
const body = readFileSync(process.argv[1], 'utf8');
const data = JSON.parse(body);
let now = Date.now(), saved, calls = 0;
Date.now = () => now;
globalThis.caches = { open: async () => ({
  match: async key => { assert.equal(key.url, 'https://newclass.afsmc.cn/api/site'); return saved?.clone(); },
  put: async (key, response) => { saved = response; },
}) };
globalThis.fetch = async (url, options) => {
  calls++;
  assert.equal(url, 'https://v4.gh-proxy.org/https://raw.githubusercontent.com/adnogpu/newclass/website-data/site.json');
  assert.equal(options.redirect, 'error');
  return new Response(body);
};
const request = new Request('https://newclass.afsmc.cn/api/site?source=ignore');
const call = () => onRequest({request});
assert.equal((await onRequest({request: new Request(request, {method: 'POST'})})).status, 405);
assert.deepEqual(await (await call()).json(), data);
assert.equal((await call()).status, 200);
assert.equal(calls, 1);
now += 61000;
globalThis.fetch = async () => new Response('{}');
assert.deepEqual(await (await call()).json(), data);
now += 86400000;
assert.equal((await call()).status, 503);
globalThis.fetch = async () => { throw new Error('offline'); };
assert.equal((await call()).status, 503);
globalThis.fetch = async () => new Response(JSON.stringify({...data, ios: null}));
assert.equal((await call()).status, 200);

const nodes = new Map();
function node() {
  return { children: [], addEventListener() {}, setAttribute() {},
    append(...children) { this.children.push(...children); },
    replaceChildren(...children) { this.children = children; },
    set innerHTML(value) { throw new Error('Unexpected HTML injection'); },
  };
}
function find(key) { if (!nodes.has(key)) nodes.set(key, node()); return nodes.get(key); }
const document = {querySelectorAll: () => [], querySelector: find, createElement: node, createElementNS: node};
const context = {document, fetch: async () => ({ok: false})};
runInNewContext(readFileSync('site.js', 'utf8'), context);
data.content.intro = '<script>example</script>';
data.ios.assets.push({name: 'https://example.org/other.ipa'});
context.applySite(data);
assert.equal(find('.intro').textContent, data.content.intro);
assert.equal(find('.ios-links').children.length, 2);
assert.equal(find('#extended-note').hidden, false);
assert.equal(find('.ios-links').children[1].href, 'https://github.com/adnogpu/newclass/releases/download/ios-unsigned/newclass-extended-unsigned.ipa');
data.ios.assets.length = 1;
context.applySite(data);
assert.equal(find('.ios-links').children.length, 1);
assert.equal(find('#extended-note').hidden, true);
context.applySite({...data, ios: null});
assert.equal(find('.ios').hidden, true);
assert.equal(find('.ios-links').children.length, 0);
'''


if __name__ == '__main__':
    unittest.main()
