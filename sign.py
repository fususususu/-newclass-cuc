"""Send only the published Shortcut payload. No school or Apple credentials."""
import hashlib, json, uuid, urllib.request, urllib.error
from pathlib import Path

raw=next(Path("unsigned").glob("*.shortcut")).read_bytes()
rid=str(uuid.uuid4())
print("Request ID",rid,"input SHA256",hashlib.sha256(raw).hexdigest())
req=urllib.request.Request("https://sign.shortcuty.app/api/v1/sign",
    data=raw,headers={"Content-Type":"application/octet-stream",
    "X-Filename":"Xiehe.shortcut","X-Request-ID":rid})
# Do not retry a POST: timeouts may already have submitted a signing job.
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*args):
        return None
try:
    with urllib.request.build_opener(NoRedirect).open(req,timeout=90) as r:
        print("HTTP",r.status,"cf-ray",r.headers.get("cf-ray"),"mode",r.headers.get("X-Shortcut-Signing-Mode"))
        out=r.read(1048577)
        assert 0<len(out)<=1048576 and out.startswith(b"AEA1")
        for field,body in [("Input",raw),("Signed",out)]:
            assert r.headers["X-Shortcut-"+field+"-SHA256"].lower()==hashlib.sha256(body).hexdigest()
        assert r.headers["X-Shortcut-Signing-Mode"]=="anyone"
except urllib.error.HTTPError as err:
    print("HTTP",err.code,"transient" if err.code==429 or err.code>=500 else "rejected",
          "cf-ray",err.headers.get("cf-ray"),"response",err.read(350))
    raise
Path("signed").mkdir(exist_ok=True)
Path("signed/协和取课.shortcut").write_bytes(out)
