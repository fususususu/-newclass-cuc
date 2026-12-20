"""Publish only validated public dates from the NUSTTI school calendar."""

import argparse
import hashlib
import json
import re
import time
import unicodedata
from datetime import date, datetime, timezone
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urljoin, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

SOURCE = 'https://www.nustti.edu.cn/56/list.htm'
HOLIDAYS = {'中秋节', '国庆节', '元旦', '清明节', '劳动节', '端午节'}
FULL_DATE = r'(\d{4})年(\d{1,2})月(\d{1,2})日'
RANGE = re.compile(FULL_DATE + '-' + FULL_DATE)
HOLIDAY = re.compile(r'(中秋节|国庆节|元旦|春节|清明节|劳动节|端午节)\((\d{1,2})月(\d{1,2})日?(?:-(?:(\d{1,2})月)?(\d{1,2})日?)?\)')
ACTIVITY = re.compile(r'(\d{1,2})月(\d{1,2})日(老生|普本新生|专转本新生|新生)?(报到注册|报到|开始上课|补课|调课)')


def require(ok, message):
    if not ok:
        raise ValueError(message)


def check_url(url):
    parts = urlsplit(url)
    require(parts.scheme == 'https' and parts.netloc == urlsplit(SOURCE).netloc,
            '仅允许学校官网 HTTPS 地址')
    return url


class SchoolRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return super().redirect_request(req, fp, code, msg, headers, check_url(newurl))


def fetch(url, limit):
    # Default ProxyHandler reads system proxy settings. Keep downloads in memory.
    opener = build_opener(SchoolRedirects())
    for attempt in range(3):
        try:
            with opener.open(Request(check_url(url)), timeout=25) as response:
                data = response.read(limit + 1)
                require(0 < len(data) <= limit, '文件长度异常')
                return data
        except OSError:
            if attempt == 2:
                raise
            time.sleep(2 ** attempt)


class Photos(HTMLParser):
    def __init__(self):
        super().__init__()
        self.urls = []

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == 'img' and attrs.get('data-layer') == 'photo':
            path = attrs.get('original-src') or attrs.get('src')
            require(path, '校历图片缺少地址')
            url = check_url(urljoin(SOURCE, path))
            if url not in self.urls:
                self.urls.append(url)


def download():
    page = Photos()
    page.feed(fetch(SOURCE, 2_000_000).decode('utf-8'))
    require(1 <= len(page.urls) <= 8, '校历图片数量异常')
    images = {}
    for url in page.urls:
        data = fetch(url, 12_000_000)
        require(data.startswith((b'\x89PNG\r\n\x1a\n', b'\xff\xd8\xff')), '非 PNG/JPEG 图片')
        images[hashlib.sha256(data).hexdigest()] = data
    return images


def recognize(data):
    # Imported lazily so the unchanged path and parser tests need no OCR runtime.
    from rapidocr_onnxruntime import RapidOCR
    result, _ = RapidOCR(intra_op_num_threads=2, inter_op_num_threads=1)(data)
    require(result, 'OCR 未识别到文本')
    # The week grids contain isolated numbers. The dated entries, including the
    # two vacation captions below the grids, are self-contained text lines.
    return [text for _, text, _ in result if '月' in text or '学期' in text]


def parse(lines):
    text = unicodedata.normalize('NFKC', '\n'.join(lines)).replace('元且', '元旦')
    text = re.sub(r'[至~—–－]', '-', re.sub(r'[ \t]', '', text))
    if '学期' not in text and '寒假' not in text and '暑假' not in text:
        return None  # timetable cover
    terms, events = [], []
    for line in text.splitlines():
        match = RANGE.search(line)
        if match:
            parts = list(map(int, match.groups()))
            start, end = date(*parts[:3]), date(*parts[3:])
            vacation = re.search('寒假|暑假', line)
            if vacation:
                events.append(dict(kind='vacation', title=vacation[0], date=start.isoformat(),
                                   end=end.isoformat(), tentative='暂定' in line))
            else:
                weeks = re.search(r'(\d+)周', line)
                require(weeks, '缺少学期周数')
                terms.append(dict(start=start.isoformat(), end=end.isoformat(), weeks=int(weeks[1])))
    require(len(terms) == 2, '学期不完整')
    terms.sort(key=lambda term: term['start'])
    year = date.fromisoformat(terms[0]['start']).year

    def stamp(month, day):
        return date(year + (int(month) < 8), int(month), int(day)).isoformat()

    for line in text.splitlines():
        for name, month, day, to_month, to_day in HOLIDAY.findall(line):
            event = dict(kind='holiday', title=name, date=stamp(month, day))
            if to_day:
                event['end'] = stamp(to_month or month, to_day)
            events.append(event)
        group = ''
        for month, day, audience, action in ACTIVITY.findall(line):
            if action in ('调课', '补课'):
                kind, title = 'makeup', action
            else:
                group = audience or group
                kind = 'opening' if action == '开始上课' else 'registration'
                title = group + action
            events.append(dict(kind=kind, title=title, date=stamp(month, day)))
    events.sort(key=lambda event: event['date'])
    record = dict(year=year, terms=terms, events=events)
    validate(record)
    return record


def validate(record):
    year = record['year']
    require(2026 <= year <= date.today().year + 1, '学年异常')
    first, second = record['terms']
    ranges = []
    for term in (first, second):
        start, end = map(date.fromisoformat, (term['start'], term['end']))
        require(15 <= term['weeks'] <= 24 and (end - start).days // 7 + 1 == term['weeks'],
                '学期周数与起止日期不符')
        ranges.append((start, end))
    (a, b), (c, d) = ranges
    require(a.year == year and a.month in (8, 9) and b.year == c.year == d.year == year + 1
            and b.month in (1, 2) and c.month in (2, 3) and d.month in (6, 7), '学期日期异常')
    seen, holidays, openings, registrations = set(), set(), set(), set()
    vacations = {}
    for event in record['events']:
        name, kind = event['title'], event['kind']
        start = date.fromisoformat(event['date'])
        end = date.fromisoformat(event.get('end', event['date']))
        require(date(year, 8, 1) <= start <= end <= date(year + 1, 9, 30), '事件日期异常')
        require((name, start) not in seen, '重复校历事件')
        seen.add((name, start))
        if kind == 'vacation':
            require(name not in vacations and 14 <= (end - start).days <= 100, '假期异常')
            vacations[name] = start, end
        elif kind == 'holiday':
            require((end - start).days <= 14, '节日区间异常')
            holidays.add(name)
        elif kind == 'opening':
            openings.add(start)
        elif kind == 'registration':
            registrations.add(start)
        else:
            require(kind == 'makeup', '未知事件')
    require(HOLIDAYS <= holidays, '节假日识别不完整')
    require({a, c} <= openings and all(any(0 <= (start - reg).days <= 7 for reg in registrations)
                                         for start in (a, c)), '报到或上课日期异常')
    require(set(vacations) == {'寒假', '暑假'}, '寒暑假识别不完整')
    winter, summer = vacations['寒假'], vacations['暑假']
    require(b < winter[0] <= winter[1] < c and d < summer[0], '学期与假期重叠')


def collect(images, previous=None, ocr=recognize):
    previous = previous or {'version': 1, 'images': [], 'calendars': []}
    require(previous['version'] == 1, '旧数据版本不兼容')
    years = {entry['year']: entry for entry in previous['calendars']}
    for entry in years.values():
        validate(entry)
    if years and sorted(images) == previous['images']:
        return previous
    current = set()
    for digest, data in images.items():
        if digest in previous['images']:
            entry = next((e for e in years.values() if e['image'] == digest), None)
        else:
            entry = parse(ocr(data))
        if entry:
            year = entry['year']
            require(year not in current, '同一学年存在多张校历')
            current.add(year)
            years[year] = dict(entry, image=digest)
    require(current and max(current) == max(years), '未找到有效校历或学年回退')
    return dict(version=1, source=SOURCE, updated=datetime.now(timezone.utc).isoformat(),
                images=sorted(images), calendars=[years[y] for y in sorted(years)[-3:]])


def main():
    args = argparse.ArgumentParser()
    args.add_argument('output', type=Path, help='data branch calendar.json')
    target = args.parse_args().output
    previous = json.loads(target.read_text(encoding='utf-8')) if target.exists() else None
    result = collect(download(), previous)
    if result is previous:
        print('图片哈希未变化，跳过 OCR 和发布')
        return
    temp = target.with_suffix('.tmp')
    temp.write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    temp.replace(target)
    print('校验通过，最新学年', result['calendars'][-1]['year'])


if __name__ == '__main__':
    main()
