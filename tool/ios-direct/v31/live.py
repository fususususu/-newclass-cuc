from playwright.sync_api import sync_playwright,expect
import json,hashlib
from pathlib import Path
base="https://cuc-ios70-0102.pages.dev/"
raw='CUC31:'+json.loads(Path('cases.json').read_text('utf8'))[0].split('#v1=')[1]
with sync_playwright() as pw:
 for engine in [pw.webkit,pw.chromium]:
  b=engine.launch()
  p=b.new_page(viewport={"width":375,"height":812},is_mobile=True,has_touch=True,accept_downloads=True,user_agent="Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) Version/18.6 Mobile Safari/604.1")
  p.set_default_timeout(45000); expect.set_options(timeout=45000)
  errors=[]
  p.on('pageerror',lambda e: errors.append(str(e)[:100]))
  p.add_init_script("Object.defineProperty(navigator, 'clipboard', {value:{readText:async()=>{if(!window.demo)throw Error('denied');return window.demo}}})")
  r=p.goto(base+'direct')
  print(engine.name,r.status,r.headers.get('cf-ray'),p.title(),flush=True)
  assert '打开方式' in p.inner_text('body')
  assert p.evaluate('document.documentElement.scrollWidth <= innerWidth')
  with p.expect_download() as d:p.click('a[download]')
  assert Path(d.value.path()).read_bytes()==Path('../../../pwa/Xiehe-Campus-V31.shortcut').read_bytes()
  p.goto(base+'receive')
  p.evaluate('s=>window.demo=s','invalid')
  p.click('#paste')
  p.wait_for_selector('#status:not(:empty)')
  if engine.name=='webkit':
   p.evaluate('s=>window.demo=s',None)
   p.click('#paste')
   p.fill('#text',raw)
   p.click('#read')
  else:
   p.evaluate('s=>window.demo=s',raw)
   p.click('#paste')
  p.wait_for_selector('#useTable')
  assert '34 次课' in p.inner_text('#summary') and '#' not in p.url
  p.select_option('#importTerm',label='2026-2027学年第2学期')
  expect(p.locator("#weekOne")).to_have_value("2027-02-22")
  p.click('#useTable')
  expect(p.locator('#status')).to_contain_text('34 次课')
  p.reload()
  p.wait_for_selector('#list button')
  print('fresh signed file + synthetic transfer + term + save/reload OK',errors,flush=True)
  assert not errors
  b.close()
