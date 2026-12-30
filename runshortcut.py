import json,subprocess as sp,time,pathlib,base64,hashlib,plistlib,os
P=pathlib.Path
out=P("evidence")
out.mkdir(exist_ok=True)
def sim(*args, timeout=160,check=True):
    try:r=sp.run(["xcrun","simctl",*args],stdout=sp.PIPE,stderr=sp.STDOUT,timeout=timeout)
    except sp.TimeoutExpired:
        print("simctl timed out",args[0]);return sp.CompletedProcess(args,124,b"timeout")
    if r.returncode:
        print("simctl",args[0],r.returncode,r.stdout.decode(errors="replace")[:700])
        if check:r.check_returncode()
    return r
data=json.loads(P("probe-fixture.json").read_text())
raw=base64.b64decode(data["signed"])
assert hashlib.sha256(raw).hexdigest()=="eb13c854305f0b9d01ad846c76ff191569d6df10a27282b4318989c16ce43ded"
file=P("Xiehe-Test.shortcut").resolve()
file.write_bytes(raw)
print("verified signed test file",file.name,len(raw))
dev=json.loads(sim("list","devices","available","-j").stdout)["devices"]
choices=[(tuple(map(int,k.split("iOS-")[-1].split("-"))),x["name"],x["udid"]) for k,v in dev.items() if ".iOS-" in k for x in v if x["name"].startswith("iPhone")]
print("runtimes",sorted(set(x[0] for x in choices)))
want=18 if os.environ.get("ImageOS","").startswith("macos15") else 26
ranked=[x for x in choices if x[0][0]==want and x[1] in ("iPhone 16","iPhone 17","iPhone 16 Pro","iPhone 17 Pro")]
if not ranked: ranked=[x for x in choices if x[1] != "iPhone Air"] or choices
version,model,uid=max(ranked)
print("runner",os.environ.get("ImageOS",""))
(out/"id.txt").write_text(uid)
sp.run(["sh","-c","command -v xcodegen; gem list xcodeproj; uname -m"])
print("selected",version,model,uid)
boot=sim("bootstatus",uid,"-b",timeout=290,check=False)
print("boot",boot.stdout.decode(errors="replace")[-190:])
import re
def snap(tag):
    result=sim("io",uid,"screenshot",str(out/(tag+".png")),check=False,timeout=75)
    print("shot",tag,result.returncode)
def axe(*args):
    try:
        p=sp.run(["axe",*args,"--udid",uid],capture_output=True,timeout=145)
    except sp.TimeoutExpired:
        print("AX timeout",args[0])
        return ""
    if p.returncode: print("AX error",args[0],p.stderr.decode(errors="replace")[:300])
    return p.stdout.decode(errors="replace")
def tap(label):
    print("tap",label)
    axe("tap","--label",label,"--wait-timeout","10")
def tree(tag):
    raw=axe("describe-ui","--minimal-keys")
    (out/(tag+".json")).write_text(raw)
    print(tag,raw[:200])
    try: flat=json.dumps(json.loads(raw),ensure_ascii=False)
    except:flat=raw
    return flat
print("Import test")
sim("openurl",uid,file.as_uri(),check=False)
time.sleep(8)
snap("01-import")
tap("Add Shortcut")
time.sleep(5)
snap("02-library")
print("Running the synthetic shortcut")
sim("openurl",uid,"shortcuts://run-shortcut?name=Xiehe-Test",check=False)
time.sleep(5)
snap("03-run")
for i in range(9):
    tag="04-step%d"%i
    raw=tree(tag)
    result=re.search(r"结果\s*([ABC][FMU][GUN])",raw)
    if result:
        print("RUN-RESULT",result.group(1))
        snap("result")
        break
    if not raw:
        snap("missing")
        break
    for label in ["Allow","Allow Once","Always Allow","Open","Continue","Run Shortcut","Run"]:
        if '"'+label+'"' in raw:
            tap(label)
            break
    else:
        if i==0 and "Add Shortcut" in raw:tap("Add Shortcut")
        elif "Xiehe-Test" in raw and "All Shortcuts" in raw and i<3:tap("Xiehe-Test")
        elif i>=2:break
    time.sleep(4)
    snap(tag)
else: print("UI steps exhausted")
snap("final")
