from pathlib import Path
import base64, json, subprocess
root=Path(__file__).resolve().parents[2]
output=root/'build'/'campus_web'
output.mkdir(parents=True,exist_ok=True)
assets={}
for name in 'index.html style.css app.mjs vault.mjs qrcode.js ical.mjs manifest.webmanifest 180.png 192.png 512.png login.mjs windows.mjs'.split():
    assets[name]=base64.b64encode((root/'pwa'/name).read_bytes()).decode()
assets['config.mjs']=base64.b64encode(b'export const api=""; export const localCampus=true;').decode()
entry=output/'local.dart'
entry.write_text("import '../../tool/campus_web/server.dart';\nFuture<void> main()=>serve("+json.dumps(assets)+");\n",encoding='utf8')
subprocess.run(['dart.bat','compile','exe',str(entry),'-o',str(output/'CampusWeb.exe')],cwd=root,check=True)

