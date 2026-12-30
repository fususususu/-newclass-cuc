"""Build an unsigned share-sheet Shortcut from the public Xiehe web script."""
from pathlib import Path
import plistlib
from uuid import UUID, uuid5, NAMESPACE_URL

source = Path("shortcut.txt").read_text(encoding="utf-8")
if not source.startswith("async function readTimetable()") or "completion(result.url)" not in source:
    raise ValueError("Unexpected input script")


def variable(kind, **kwargs):
    return {"WFSerializationType": "WFTextTokenAttachment",
            "Value": {"Type": kind, **kwargs}}


def action(name, **kwargs):
    key = str(uuid5(NAMESPACE_URL, "https://fususususu.github.io/-newclass-cuc/" + name)).upper()
    return {"WFWorkflowActionIdentifier": "is.workflow.actions." + name,
            "WFWorkflowActionParameters": {"UUID": key, **kwargs}}


read = action("runjavascriptonwebpage", WFInput=variable("ExtensionInput"), WFJavaScript=source)
result = variable("ActionOutput", OutputUUID=read["WFWorkflowActionParameters"]["UUID"],
                  OutputName="JavaScript Result")
workflow = {
    "WFWorkflowName": "协和取课",
    "WFWorkflowTypes": ["ActionExtension"],
    "WFWorkflowInputContentItemClasses": ["WFSafariWebPageContentItem"],
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4282601983, "WFWorkflowIconGlyphNumber": 59637},
    "WFWorkflowActions": [read, action("openurl", WFInput=result)],
}
out = Path("unsigned/协和取课.shortcut")
out.parent.mkdir(exist_ok=True)
out.write_bytes(plistlib.dumps(workflow, fmt=plistlib.FMT_BINARY, sort_keys=False))
decoded = plistlib.loads(out.read_bytes())
assert decoded == workflow
js, opener = [item["WFWorkflowActionParameters"] for item in decoded["WFWorkflowActions"]]
assert js["WFInput"]["Value"]["Type"] == "ExtensionInput"
assert UUID(opener["WFInput"]["Value"]["OutputUUID"]) == UUID(js["UUID"])
print("PASS: binary plist, Safari input, two actions, JavaScript result -> Open URL", out.stat().st_size)
