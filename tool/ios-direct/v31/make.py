import json,base64,plistlib,re,hashlib,uuid
from pathlib import Path
cat=json.load(open('catalog.json'))
base='http://10.134.240.60'
landing='https://cuc-ios70-0102.pages.dev/receive'
A=[]
def uid(key):return str(uuid.uuid5(uuid.NAMESPACE_URL,'xiehe-local-pilot31/'+key)).upper()
def action(k,**p):
 kind='is.workflow.actions.'+k
 ident=uid(str(len(A))+'/'+k)
 a=cat[kind]
 assert k in ('conditional','repeat.count') or set(p)<=({v['Key'] for v in a.get('Parameters',[])}|{'UUID'}),(k,p.keys())
 A.append(dict(WFWorkflowActionIdentifier=kind,WFWorkflowActionParameters={'UUID':ident,**p}))
 return {'WFSerializationType':'WFTextTokenAttachment','Value':dict(Type='ActionOutput',OutputUUID=ident,OutputName=a.get('Output',{}).get('OutputName','Output'))}
def txt(*parts):
 s='';refs={}
 for v in parts:
  if isinstance(v,str):s+=v
  else:
   refs['{'+str(len(s.encode('utf-16-le'))//2)+', 1}']=v['Value']
   s+='\ufffc'
 return {'WFSerializationType':'WFTextTokenString','Value':dict(string=s,attachmentsByRange=refs)}
def fields(values):
 return dict(WFSerializationType='WFDictionaryFieldValue',Value={'WFDictionaryFieldValueItems':[{'WFItemType':0,'WFKey':txt(k),'WFValue':txt(v) if isinstance(v,str) else v} for k,v in values.items()]})
def guard(x,reason,code):
 gid=uid('test/'+code)
 action('conditional',WFControlFlowMode=0,GroupingIdentifier=gid,WFCondition=101,WFInput={'Type':'Variable','Variable':x})
 action('alert',WFAlertActionTitle='协和直登测试 · '+code,WFAlertActionMessage=reason,WFAlertActionCancelButtonShown=False)
 action('exit')
 action('conditional',WFControlFlowMode=2,GroupingIdentifier=gid,WFInput={'Type':'Variable','Variable':x})
def match(x,pattern):
 return action('text.match',text=txt(x),WFMatchTextPattern=pattern,WFMatchTextCaseSensitive=True,ShowWhenRun=False)
def ask(label):return action('ask',WFInputType='Text',WFAskActionPrompt=label,WFAllowsMultilineText=False)
def get(path,referer=None):
 params={}
 if referer:params.update(ShowHeaders=True,WFHTTPHeaders=fields({'Referer':referer}))
 return action('downloadurl',WFURL=base+path,WFHTTPMethod='GET',**params)
def b64(x,mode='Encode'):
 return action('base64encode',WFEncodeMode=mode,WFBase64LineBreakMode='None',WFInput=x)
def enc(x):
 y=action('urlencode',WFInput=txt(x),WFEncodeMode='Encode')
 for c in ['+','&','=','#']:
  y=action('text.replace',WFInput=txt(y),WFReplaceTextFind=c,WFReplaceTextReplace='%%%02X'%ord(c),WFReplaceTextRegularExpression=False,WFReplaceTextCaseSensitive=True)
 return y
def ascii_prefix(data):
 return re.escape(base64.b64encode(data).decode().rstrip('=')[:len(data)*8//6])
def align_marker(marker,extra):
 return '(?:'+'|'.join(ascii_prefix(marker[i:])+extra(len(marker)-i) for i in range(3))+')'
# Capture only complete base64 units starting inside the ASCII marker.
def state_pattern():
 return align_marker(b'__VIEWSTATE" value="',lambda n:'[A-Za-z0-9+/]{'+str(4*((n+51)//3)-n*8//6)+'}')
def table_pattern():
 # Start within the opening ID, align the capture to a base64 quantum and include the last closing table.
 start='(?:'+'|'.join(ascii_prefix(m[i:]) for k in ('id','ID') for v in ('Table1','table1','TABLE1') for q in ('"',"'") for m in [(k+'='+q+v+q).encode()] for i in range(3))+')'
 end='(?:'+'|'.join(ascii_prefix(m[i:])+'[A-Za-z0-9+/=]{'+str(4*((len(m)-i+2)//3)-(len(m)-i)*8//6)+'}' for m in [b'</table>',b'</TABLE>'] for i in range(3))+')'
 return start+'[A-Za-z0-9+/]*'+end
action('alert',WFAlertActionTitle='协和校园直登 · V3.1',WFAlertActionMessage='请记住图片验证码，点完成后自行输入。看不清输入 0 换图。成功后仅课表表格写入本机剪贴板，请勿转发。仅在可信校园网使用。学校 HTTP 明文传输，密码输入时可能可见。请勿录屏或投屏。仅向固定教务地址 10.134.240.60 提交一次；无法保证网络保密，不接受请取消。',WFAlertActionCancelButtonShown=True)
page=get('/default2.aspx')
statebytes=match(b64(page),state_pattern())
guard(statebytes,'无法读取学校登录表单。请确认已连接校园网并允许快捷指令访问本地网络。','01')
state=match(b64(statebytes,'Decode'),r'(?<=value=")[A-Za-z0-9+/=]{48}(?=")')
guard(state,'教务页面格式不匹配，未提交账号。请反馈错误编号。','02')
stateq=enc(state)
def begin_if(value,tag,condition=101):
 block=dict(GroupingIdentifier=uid('block:'+tag),WFInput={'Type':'Variable','Variable':value})
 action('conditional',WFControlFlowMode=0,WFCondition=condition,**block)
 return block
def end_if(block):
 action('conditional',WFControlFlowMode=2,**block)
def fail_if(value,tag,reason):
 block=begin_if(value,tag,100)
 action('alert',WFAlertActionTitle='协和直登 V3.1 · '+tag,WFAlertActionMessage=reason,WFAlertActionCancelButtonShown=False)
 action('exit')
 end_if(block)
def contains(raw,words):
 return match(raw,'(?:'+'|'.join(align_marker(m,lambda n:'') for m in words)+')')
def markers(words):
 return [w.encode(c) for w in words for c in ('gbk','utf8')]
repeat=uid('captcha-rounds')
action('repeat.count',GroupingIdentifier=repeat,WFControlFlowMode=0,WFRepeatCount=5)
nonce=action('number.random',WFRandomNumberMinimum=10000000,WFRandomNumberMaximum=99999999)
image=action('downloadurl',WFURL=txt(base+'/CheckCode.aspx?t=',nonce),WFHTTPMethod='GET',ShowHeaders=True,WFHTTPHeaders=fields({'Referer':base+'/default2.aspx','Cache-Control':'no-cache'}))
pic=b64(image)
guard(match(pic,r'\A(?:R0lGOD|iVBORw0KGgo|/9j/)'),'未获得验证码图片，请检查校园网。未提交登录。','09')
action('previewdocument',WFInput=image)
answer=ask('输入刚才图片中的 4 位验证码，输入 0 换图，取消则退出')
refresh=match(answer,r'\A0\z')
submit=begin_if(refresh,'submit-once')
code=match(answer,r'\A[A-Za-z0-9]{4}\z')
guard(code,'未收到有效验证码。已停止，不会提交登录。','05')
student=match(ask('输入本人的教务学号（仅数字）'),r'\A[0-9]{5,20}\z')
guard(student,'学号格式不正确，已停止。','03')
pw=match(ask('教务密码（输入可见，仅英文、数字和半角符号，不含空格）'),r'\A[!-~]{1,128}\z')
guard(pw,'本版仅支持英文、数字及半角符号密码，不含空格。未提交。','04')
encoded=enc(pw)
body=action('gettext',WFTextActionText=txt('__VIEWSTATE=',stateq,'&txtUserName=',student,'&TextBox2=',encoded,'&txtSecretCode=',code,'&RadioButtonList1=%D1%A7%C9%FA&Button1=&hidPdrs=&hidsc='))
login=action('downloadurl',WFURL=base+'/default2.aspx',WFHTTPMethod='POST',ShowHeaders=True,WFHTTPHeaders=fields({'Content-Type':'application/x-www-form-urlencoded','Referer':base+'/default2.aspx'}),WFHTTPBodyType='File',WFRequestVariable=body)
# Only allow the schedule call after a recognizable student page; never forward login responses.
auth=b64(login)
fail_if(contains(auth,markers(['验证码错误','验证码不正确','验证码失效'])),'07A','教务系统提示验证码错误或失效，未自动重试。')
fail_if(contains(auth,markers(['用户名或密码错误','密码错误','密码不正确'])),'07B','教务系统未接受登录信息，请在学校原页核实。未自动重试。')
landed=match(auth,'(?:'+'|'.join(align_marker(marker,lambda n:'') for marker in [b'xskbcx.aspx',b'xs_main.aspx','安全退出'.encode('gbk'),'退出登录'.encode('gbk')])+')')
guard(landed,'没有识别到登录成功页面。请先在学校原页确认账号或验证码，不要连续尝试。','07')
# Read only the already escaped name parameter from the student's schedule link.
# Match a complete ASCII segment in all three Base64 alignments.
def link_pattern():
 prefix='(?:'+'|'.join(ascii_prefix(b'xskbcx.aspx?'[i:i+9]) for i in range(3))+')'
 end='(?:'+'|'.join(ascii_prefix(b'gnmkdm=N121603'[i:i+12]) for i in range(3))+')'
 return prefix+'(?:(?!'+prefix+')[A-Za-z0-9+/]){0,400}?'+end+'(?![A-Za-z0-9+/]*'+prefix+'[A-Za-z0-9+/]{0,400}?'+end+')'
def fetch_course(xm=None):
 return action('downloadurl',WFURL=txt(base+'/xskbcx.aspx?xh=',student,*(['&xm=',xm] if xm else []),'&gnmkdm=N121603'),WFHTTPMethod='GET',ShowHeaders=True,WFHTTPHeaders=fields({'Referer':txt(base+'/xs_main.aspx?xh=',student)}))
def assign(data):
 action('setvariable',WFVariableName='CourseData',WFInput=b64(data))
def check_session(data,stage):
 fail_if(contains(data,[b'txtSecretCode',b'CheckCode.aspx',b'default2.aspx?error']),'06A'+stage,'登录状态已失效。请检查校园网，不要连续登录。')
 fail_if(contains(data,markers(['无权访问','权限不足','非法访问','请重新登录'])),'06B'+stage,'学校未允许读取此页面或要求重新登录。')

# Extract only an already-escaped name. All requests stay on the fixed campus host.
def with_identity(page,tag,missing):
 part=match(page,link_pattern())
 found=begin_if(part,tag+'-link',100)
 name=match(b64(part,'Decode'),r'(?:(?<=[?&]xm=)|(?<=amp;xm=))(?:%[a-fA-F0-9]{2}|[A-Za-z0-9._~-]){1,80}(?=&)')
 action('setvariable',WFVariableName=tag,WFInput=name)
 action('conditional',WFControlFlowMode=1,**found)
 action('setvariable',WFVariableName=tag,WFInput=action('gettext',WFTextActionText=txt('')))
 end_if(found)
 param={'WFSerializationType':'WFTextTokenAttachment','Value':dict(Type='Variable',VariableName=tag)}
 valid=begin_if(param,tag+'-usable',100)
 assign(fetch_course(param))
 action('conditional',WFControlFlowMode=1,**valid)
 missing()
 end_if(valid)

def load_home():
 home=action('downloadurl',WFURL=txt(base+'/xs_main.aspx?xh=',student),WFHTTPMethod='GET',ShowHeaders=True,WFHTTPHeaders=fields({'Referer':base+'/default2.aspx'}))
 raw=b64(home)
 check_session(raw,'H')
 with_identity(raw,'HomeName',lambda:assign(fetch_course()))

with_identity(auth,'LoginName',load_home)
data={'WFSerializationType':'WFTextTokenAttachment','Value':dict(Type='Variable',VariableName='CourseData')}
check_session(data,'')
table=match(data,table_pattern())
guard(table,'已收到页面，但未匹配到个人课表表格。请确认当前学期是否能在教务原页查看。','06C')
guard(match(table,r'\A[A-Za-z0-9+/=]{1,599990}\z'),'课表过大，无法交给浏览器。请使用原版分享取课。','08L')
transfer=action('gettext',WFTextActionText=txt('CUC31:',table))
action('setclipboard',WFInput=transfer,WFLocalOnly=True)
link=action('gettext',WFTextActionText=txt(landing))
action('openurl',WFInput=link)
action('exit')
end_if(submit)
action('repeat.count',GroupingIdentifier=repeat,WFControlFlowMode=2)
action('alert',WFAlertActionTitle='协和直登 · 10',WFAlertActionMessage='已达到本次换图上限，请重新运行。没有提交登录。',WFAlertActionCancelButtonShown=False)
wf={'WFWorkflowName':'协和直登 V3.1','WFWorkflowTypes':[],'WFWorkflowInputContentItemClasses':[],'WFWorkflowIcon':{'WFWorkflowIconStartColor':4282601983,'WFWorkflowIconGlyphNumber':59637},'WFWorkflowActions':A}
data=plistlib.dumps(wf,fmt=plistlib.FMT_BINARY,sort_keys=False)
Path('Xiehe-Campus-V31.shortcut').write_bytes(data)
print(len(A),len(data),hashlib.sha256(data).hexdigest())