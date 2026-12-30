import json,subprocess as sp,time,pathlib,base64,hashlib,plistlib,os
P=pathlib.Path
out=P("evidence")
out.mkdir(exist_ok=True)
def sim(*args, timeout=60,check=True):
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
boot=sim("bootstatus",uid,"-b",timeout=250,check=False)
print("boot",boot.stdout.decode(errors="replace")[-190:])
def snap(name):
    time.sleep(6)
    sim("io",uid,"screenshot",str(out/(name+".png")),check=False)
snap("home")
print('boot device ready check')
launch=sim("launch",uid,"com.apple.shortcuts",check=False)
print("launch bundle",launch.returncode,launch.stdout[:120])
snap("launch")
r=sim("openurl",uid,"shortcuts://",check=False)
print("open scheme",r.returncode)
snap("scheme")
r=sim("openurl",uid,file.as_uri(),check=False)
print("open local shortcut",r.returncode)
snap("import")
try:
    p=sp.run(["xcrun","simctl","listapps",uid],capture_output=True,timeout=90)
    (out/"apps.txt").write_bytes(p.stdout)
    print("raw apps",len(p.stdout),p.stdout[:80])
    xml=sp.run(["plutil","-convert","xml1","-o","-","--","-"],input=p.stdout,capture_output=True)
    apps=plistlib.loads(xml.stdout)
    print("app count",len(apps),[a for a in apps if any(t in a.lower() for t in ("shortcut","workflow","documentsapp","mobilesafari"))])
except Exception as e:print("list format",str(e))
if launch.returncode:
    print("RESULT: no Shortcuts application, not a shortcut execution")
else:
    print("RESULT: inspect import UI; execution pending")
