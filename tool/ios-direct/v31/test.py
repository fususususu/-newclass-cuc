# Offline interpreter for this workflow's action subset. Network actions only use synthetic HTML.
from pathlib import Path
import plistlib,urllib.parse as u,base64,re,json,sys
workflow=plistlib.loads(Path('Xiehe-Campus-V31.shortcut').read_bytes())
actions=workflow['WFWorkflowActions']
login='http://10.134.240.60/default2.aspx'
sample=Path('../../../test/zhengfang_parser_test.dart').read_text('utf8').split("'''")[1]
def test(mode='ok',offset=0,password='Q+x=&%+?%2B',charset='gb18030',changes=0,withname=True,image=None,callback=None,home=False,fixture=None,menu=None):
 answers=iter(['00001000',password,'ab12']);values={};initial='x'*offset
 state='A'*43+'+/==='
 hidden='<input type="hidden" name="__VIEWSTATE" value="'+state+'" />'
 raw=(initial+'测试'+hidden+'登录页').encode('gbk')
 calls=[];seen=False;preview=False;skip=False;code='';result=''
 def render(v):
  if isinstance(v,str):return v
  if v.get('WFSerializationType')=='WFTextTokenAttachment':return values[v['Value'].get('OutputUUID') or v['Value']['VariableName']]
  assert v['WFSerializationType']=='WFTextTokenString'
  body=v['Value'];s=body['string'];out=''
  for i,c in enumerate(s):
   if c!='\ufffc':out+=c;continue
   ref=body['attachmentsByRange']['{'+str(i)+', 1}']
   if ref['Type']=='Variable':out+=values[ref['VariableName']];continue
   assert ref['Type']=='ActionOutput'
   raw=values[ref['OutputUUID']]
   out+=raw.decode('ascii') if type(raw)==bytes else raw
  return out
 i=0;levels=[];pics=0;rounds=0
 while i<len(actions):
  entry=actions[i];i+=1
  p=entry['WFWorkflowActionParameters'];k=entry['WFWorkflowActionIdentifier'].removeprefix('is.workflow.actions.')
  if k=='repeat.count':
   if p['WFControlFlowMode']==0:loop=i;rounds=p['WFRepeatCount']
   else:
    assert not levels
    rounds-=1
    if rounds:i=loop
   continue
  if k=='conditional':
   flow=p['WFControlFlowMode']
   if flow==0:
    assert p['WFCondition'] in (100,101)
    levels.append(False if not all(levels) else bool(render(p['WFInput']['Variable']))==(p['WFCondition']==100))
   elif flow==1:levels[-1]=not levels[-1]
   else:levels.pop()
   continue
  if not all(levels):continue
  val=None
  if k=='alert':code=p['WFAlertActionTitle'].split()[-1]
  elif k=='exit':break
  elif k=='downloadurl':
   url=render(p['WFURL']);method=p['WFHTTPMethod'];calls.append((url,method))
   assert u.urlsplit(url).netloc=='10.134.240.60'
   if method=='GET' and url==login:val=raw if mode!='no-state' else b'empty'
   elif method=='GET' and '/CheckCode.aspx?t=' in url:
    pics+=1;val=(image(pics) if image else b'GIF89a'+str(pics).encode()) if mode!='invalid-img' else b'<!doctype html>'
   elif method=='POST':
    assert url==login and preview and p['WFHTTPBodyType']=='File'
    headers={render(a['WFKey']):render(a['WFValue']) for a in p['WFHTTPHeaders']['Value']['WFDictionaryFieldValueItems']}
    assert headers=={'Content-Type':'application/x-www-form-urlencoded','Referer':login}
    body=render(p['WFRequestVariable'])
    expected={'__VIEWSTATE':state,'txtUserName':'00001000','TextBox2':password,'txtSecretCode':'ab12','RadioButtonList1':'学生','Button1':'','hidPdrs':'','hidsc':''}
    assert u.parse_qsl(body,encoding='gbk',keep_blank_values=True)==list(expected.items())
    assert '%D1%A7%C9%FA' in body
    link=menu or '<a href="xskbcx.aspx?xh=00001000&xm=%D5%C5%C8%FD&gnmkdm=N121603">课表</a>'
    val=({'bad-login':'验证码错误','bad-password':'密码不正确','unknown':'登录未完成'}.get(mode) or initial+'欢迎'+(link if withname else 'xs_main.aspx')).encode(charset)
    seen=True
   elif '/xs_main.aspx?' in url:
    assert seen and not withname and method=='GET' and url==login.replace('default2.aspx','xs_main.aspx?xh=00001000')
    val=(initial+{'home-login':'txtSecretCode','home-denied':'请重新登录'}.get(mode,link if home else '安全退出')).encode(charset)
   else:
    assert seen and method=='GET' and url=='http://10.134.240.60/xskbcx.aspx?xh=00001000'+('&xm=%D5%C5%C8%FD' if withname or home else '')+'&gnmkdm=N121603',url
    assert [render(a['WFValue']) for a in p['WFHTTPHeaders']['Value']['WFDictionaryFieldValueItems']]==['http://10.134.240.60/xs_main.aspx?xh=00001000']
    val=(initial+hidden+{'expired':'txtSecretCode','denied':'无权访问','empty':'课程表为空'}.get(mode,fixture or sample)).encode(charset)
  elif k=='number.random':val=str(10000000+pics)
  elif k=='previewdocument':
   val=render(p['WFInput'])
   assert val==(image(pics) if image else b'GIF89a'+str(pics).encode())
   preview=True
  elif k=='ask' and '验证码' in p['WFAskActionPrompt']:
   assert preview
   val=callback(None,pics) if callback else '0' if pics<=changes else ('!' if mode=='cancel' else 'ab12')
  elif k=='setvariable':values[p['WFVariableName']]=render(p['WFInput'])
  elif k=='base64encode':
   v=render(p['WFInput'])
   val=base64.b64encode(v).decode() if p['WFEncodeMode']=='Encode' else base64.b64decode(v,validate=True)
  elif k=='ask':val=next(answers)
  elif k=='text.match':
   matches=re.findall(p['WFMatchTextPattern'].replace('\\z','\\Z'),render(p['text']))
   assert len(matches)<=1
   val=''.join(matches)
  elif k=='urlencode':val=u.quote(render(p['WFInput']),safe="&=+?#")
  elif k=='text.replace':val=render(p['WFInput']).replace(p['WFReplaceTextFind'],p['WFReplaceTextReplace'])
  elif k=='gettext':val=render(p['WFTextActionText'])
  elif k=='openurl':
   assert render(p['WFInput'])=='https://cuc-ios70-0102.pages.dev/receive'
  elif k=='setclipboard':
   assert p['WFLocalOnly'] and render(p['WFInput']).startswith('CUC31:')

   result='https://cuc-ios70-0102.pages.dev/receive#v1='+render(p['WFInput'])[6:];parts=u.urlsplit(result);assert parts.scheme=='https' and not parts.query and parts.fragment.startswith('v1=')
   b=base64.b64decode(parts.fragment[3:],validate=True)
   assert b'__VIEWSTATE' not in b and b'00001000' not in b and password.encode() not in b
   assert b.count(b'</table>')==2
  else:raise AssertionError(k)
  values[p['UUID']]=val
 assert len(set(url for url,m in calls if 'CheckCode.aspx' in url))==pics
 if mode=='ok':
  assert sum('/xs_main.aspx?' in url for url,m in calls)==int(not withname)
  assert sum('/xskbcx.aspx?' in url for url,m in calls)==1
  assert pics==changes+1 and result
 if mode=='limit':assert pics==5 and all(m!='POST' for url,m in calls)
 assert sum(m=='POST' for _,m in calls)<=1
 if mode!='ok':assert not result
 return code,result
if __name__=='__main__':
 urls=[]
 for c in ['gb18030','utf8']:
  for i in range(3):
   _,r=test('ok',i,charset=c,changes=i*2);urls.append(r)
   test('ok',i,charset=c,changes=i,withname=False)
 for mode,expected in [('bad-login','07A'),('bad-password','07B'),('unknown','07'),('no-state','01'),('expired','06A'),('denied','06B'),('empty','06C'),('cancel','05'),('invalid-img','09')]:
  code=test(mode)[0];print(mode,code);assert code==expected
 assert test('not-ascii',password='模拟含中文')[0]=='04'
 assert test('limit',changes=5)[0]=='10'
 Path('cases.json').write_text(json.dumps(urls),'utf8')
 print('PASS: 12 positive cases, 11 negative cases; changed pictures, GBK/UTF-8, same-session request sequence, no second submission')
