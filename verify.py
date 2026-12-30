"""Check a sign-only Apple Archive with Apple's tools; never execute the shortcut."""
import hashlib, plistlib, subprocess, sys, tempfile
from pathlib import Path

unsigned = next(Path("unsigned").glob("*.shortcut"))
signed = next(Path("signed").glob("*.shortcut"))
archive = signed.read_bytes()
assert archive[:4] == b'AEA1' and archive[4:8] == bytes(4), "Expected a signed, unencrypted Apple Archive"
count = int.from_bytes(archive[8:12], 'little')
assert 0 < count < len(archive)-12
meta = plistlib.loads(archive[12:12+count])
print("Archive metadata fields", sorted(meta))
chain = meta["SigningCertificateChain"]
leaf = chain[0] if isinstance(chain, list) else chain
def run(*args, data=None):
    return subprocess.check_output(args, input=data, timeout=30)

with tempfile.TemporaryDirectory() as d:
    tmp = Path(d)
    # macOS must build the chain to a system root, not trust a supplied anchor.
    assert len(chain)==3
    for idx, cert in enumerate(chain[:2]):
        (tmp / f"{idx}.cer").write_bytes(cert)
    run("security", "verify-cert", "-c", str(tmp/"0.cer"), "-c", str(tmp/"1.cer"), "-p", "basic", "-L")
    issuer = run("openssl","x509","-inform","der","-issuer","-noout",data=leaf)
    assert b"Apple System Integration CA 4" in issuer
    print("PASS: macOS system trust and Apple System Integration issuer")
    pem = run("openssl","x509","-inform","der","-pubkey","-noout",data=leaf)
    der = run("openssl","ec","-pubin","-outform","DER",data=pem)
    assert der[-65] == 4
    key = tmp / "public.hex"
    key.write_text("hex:" + der[-65:].hex())
    aar = tmp / "verified.aar"
    run("aea","decrypt","-i",str(signed),"-o",str(aar),"-sign-pub",str(key))
    print("Signature verified using enclosed public key")
    payload = tmp / "payload"
    payload.mkdir()
    run("aa","extract","-i",str(aar),"-d",str(payload))
    print("Archive entries", [p.name for p in payload.iterdir()])
    wf = payload / "Shortcut.wflow"
    assert wf.is_file() and not wf.is_symlink()
    actual = plistlib.loads(wf.read_bytes())
    expected = plistlib.loads(unsigned.read_bytes())
    differences = [k for k in set(actual)|set(expected) if actual.get(k)!=expected.get(k)]
    print("Changed keys:", differences)
    normalized = {"WFWorkflowImportQuestions": [], "WFQuickActionSurfaces": [],
                  "WFWorkflowHasOutputFallback": False, "WFWorkflowOutputContentItemClasses": [],
                  "WFWorkflowHasShortcutInputVariables": False, "WFWorkflowMinimumClientVersion": 0,
                  "WFWorkflowName": None, "WFWorkflowClientVersion": "5037.0.17"}
    for key in differences:
        assert key in normalized and actual.get(key) == normalized[key], key
    assert list(payload.iterdir()) == [wf]
    assert actual["WFWorkflowActions"] == expected["WFWorkflowActions"]
    print("PASS: complete actions, script, input types and output linkage match")
    print("Signed SHA256", hashlib.sha256(archive).hexdigest())
