from test import test,sample,actions
from itertools import product
import re
def validate(x,known):
    if isinstance(x,list):
        for v in x: validate(v,known)
    if not isinstance(x,dict):return
    if x.get('WFSerializationType')=='WFTextTokenString':
        body=x['Value']
        refs=body['attachmentsByRange']
        assert len(refs)==body['string'].count('\ufffc')
        for pos,ref in refs.items():
            i=int(re.fullmatch(r'\{(\d+), 1\}',pos)[1])
            assert body['string'].encode('utf-16-le')[2*i:2*i+2]==b'\xfc\xff'
            assert ref['Type'] in ('Variable','ActionOutput')
    if x.get('Type')=='ActionOutput':assert x['OutputUUID'] in known
    for v in x.values():validate(v,known)
known=set()
for a in actions:
    p=a['WFWorkflowActionParameters']
    validate(p,known)
    assert p['UUID'] not in known
    known.add(p['UUID'])
print('validated',len(known),'actions and variable references')
link='<a href="xskbcx.aspx?xh=00001000&xm=%D5%C5%C8%FD&gnmkdm=N121603">课表</a>'
cases=0
for offset,charset,menu in product(range(3),['utf8','gb18030'],[link,link*2,link.replace('&','&amp;')]):
    test(offset=offset,charset=charset,withname=False,home=True,menu=menu)
    cases+=1
for key,value,q,offset in product(['id','ID'],['Table1','table1','TABLE1'],['"',"'"],range(3)):
    test(offset=offset,fixture=sample.replace('id="Table1"',key+'='+q+value+q))
    cases+=1
for mode,code in [('home-login','06AH'),('home-denied','06BH')]:
    assert test(mode,withname=False)[0]==code
    cases+=1
assert test('empty-grid',fixture=sample.replace('Table1','Table10'))[0]=='06C'
assert test('large',fixture=sample.replace('时间','a'*460000))[0]=='08L'
print('PASS',cases+2,'extra cases')
