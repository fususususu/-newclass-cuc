import json,subprocess as sp,time,pathlib,base64,hashlib,plistlib,os
P=pathlib.Path
out=P("evidence")
out.mkdir(exist_ok=True)
def sim(*args, timeout=110,check=True):
    r=sp.run(["xcrun","simctl",*args],stdout=sp.PIPE,stderr=sp.STDOUT,timeout=timeout)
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
def axe(*args,timeout=38):
    p=sp.run(["axe",*args,"--udid",uid],capture_output=True,timeout=timeout)
    if p.returncode:print("axe:",args[0],p.stderr.decode(errors="replace")[:200])
    return p.stdout.decode(errors="replace")
def ui(tag):
    time.sleep(3)
    raw=axe("describe-ui","--minimal-keys")
    (out/(tag+".json")).write_text(raw)
    labels=[]
    def walk(n):
        if isinstance(n,list):
            for e in n:walk(e)
        elif isinstance(n,dict):
            v=n.get("AXLabel") or n.get("label") or n.get("AXValue")
            if isinstance(v,str) and v:labels.append(v)
            walk(n.get("children",[]))
    if raw.strip():
        try:walk(json.loads(raw))
        except Exception as e:print("ui error",str(e))
    print(tag,str(labels)[:650])
    if tag in ("00","01","02") or any("结果" in l for l in labels): sim("io",uid,"screenshot",str(out/(tag+".png")),check=False)
    return labels
def press(labels,options):
    for opt in options:
        if opt in labels:
            print("tap",opt)
            axe("tap","--label",opt)
            return True
    return False

import re
r=sim("launch",uid,"com.apple.shortcuts",check=False)
print("launch",r.returncode)
time.sleep(5)
r=sim("openurl",uid,file.as_uri(),check=False)
print("open import",r.returncode)
time.sleep(5)
for i in range(4):
    labels=ui("0"+str(i))
    if press(labels,["Add Shortcut","Set Up Shortcut"]):
        break
    if not press(labels,["Continue","Open","Next"]):time.sleep(3)
else:raise RuntimeError("Import button missing")
time.sleep(5)
labels=ui("library")
if "Add Shortcut" in labels:
    press(labels,["Add Shortcut"])
    time.sleep(4)
print("running Xiehe-Test")
sim("openurl",uid,"shortcuts://run-shortcut?name=Xiehe-Test",check=False)
for i in range(12):
    labels=ui("run%02d"%i)
    combined=" ".join(labels)
    if "结果" in combined and re.search(r"[ABC][FMU][GUN]",combined):
        print("RUN-RESULT",combined[:480])
        break
    if press(labels,["Allow","Allow Once","Always Allow","Open","Continue","Run Shortcut","Run"]):continue
    if i==2 and "Xiehe-Test" in labels and "All Shortcuts" in labels:
        press(labels,["Xiehe-Test"])
    if i in (3,8):sim("io",uid,"screenshot",str(out/("waiting%d.png"%i)),check=False)
else:
    sim("io",uid,"screenshot",str(out/"last.png"),check=False)
    raise RuntimeError("No test result shown")
