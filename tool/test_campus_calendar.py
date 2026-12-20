import unittest
from unittest.mock import Mock

from campus_calendar import Photos, collect, parse


# Synthetic OCR lines covering the published date formats, without image files.
LINES = [
    '第一学期 2026年9月7日 至 2027年1月15日 (19周)',
    '第二学期 2027年2月22日—2027年6月25日（18周）',
    '老生入学 9月6日老生报到、9月7日开始上课',
    '9月14日普本新生报到，10月8日开始上课',
    '2月21日报到注册、2月22日开始上课',
    '国庆节(10月1-7日)、中秋节(9月25日)、元且(1月1日)',
    '清明节(4月5日)、劳动节(5月1日)、端午节(6月9日)',
    '寒假 2027年1月16日-2027年2月20日',
    '暑假 2027年6月26日-2027年8月28日(暂定)',
]


class CalendarTests(unittest.TestCase):
    def test_public_images_only(self):
        page = Photos()
        page.feed('<img src="/other"><img data-layer="photo" original-src="/a" src="/b">')
        self.assertEqual(page.urls, ['https://www.nustti.edu.cn/a'])
        with self.assertRaises(ValueError):
            page.feed('<img data-layer="photo" src="//other.example.org/not-school">')

    def test_dates(self):
        record = parse(LINES + ['10月10日补课'])
        events = {e['title']: e for e in record['events']}
        self.assertEqual(record['year'], 2026)
        self.assertEqual(events['普本新生开始上课']['date'], '2026-10-08')
        self.assertEqual(events['元旦']['date'], '2027-01-01')
        self.assertEqual(events['国庆节']['end'], '2026-10-07')
        self.assertEqual(events['补课']['kind'], 'makeup')
        self.assertTrue(events['暑假']['tentative'])
        self.assertFalse(events['寒假']['tentative'])

    def test_invalid_ocr_fails_closed(self):
        for old, new in [('19周', '18周'), ('4月5日', '4月31日'), ('2月20日', '2月23日'),
                         ('国庆节', '失真'), ('2月22日开始上课', ''), ('寒假', '暑假')]:
            with self.subTest(old=old), self.assertRaises(ValueError):
                parse([line.replace(old, new) for line in LINES])

    def test_hash_reuse_and_failed_replacement(self):
        images = {'a': b'cover', 'b': b'calendar'}
        ocr = Mock(side_effect=lambda data: LINES if data == b'calendar' else [])
        original = collect(images, ocr=ocr)
        ocr.reset_mock()
        self.assertIs(collect(images, original, ocr), original)
        ocr.assert_not_called()
        updated = collect({'new': b'other', 'b': b'calendar'}, original, ocr)
        ocr.assert_called_once_with(b'other')
        self.assertEqual(updated['calendars'], original['calendars'])
        with self.assertRaises(ValueError):
            collect({'bad': b'no calendar'}, original, ocr)
        self.assertEqual(original['images'], ['a', 'b'])
