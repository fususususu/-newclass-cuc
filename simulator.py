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
version,model,uid=max(choices)
print("selected",version,model,uid)
boot=sim("bootstatus",uid,"-b",timeout=250)
print("boot",boot.stdout.decode(errors="replace")[-190:])
apps=plistlib.loads(sim("listapps",uid).stdout)
short=[x for x in apps if "shortcut" in x.lower() or "workflow" in x.lower()]
print("app count",len(apps),"Shortcuts apps",short)
print("Files and Safari",[x for x in apps if "file" in x.lower() or "mobilesafari" in x.lower()])
def snap(name):
    time.sleep(3)
    sim("io",uid,"screenshot",str(out/(name+".png")),check=False)
snap("home")
launch=sim("launch",uid,"com.apple.shortcuts",check=False)
print("launch bundle",launch.returncode,launch.stdout[:120])
snap("launch")
r=sim("openurl",uid,"shortcuts://",check=False)
print("open scheme",r.returncode)
snap("scheme")
r=sim("openurl",uid,file.as_uri(),check=False)
print("open local shortcut",r.returncode)
snap("import")
if launch.returncode and not short:
    print("RESULT: no Shortcuts application, not a shortcut execution")
else:
    print("RESULT: inspect import UI; execution pending")
