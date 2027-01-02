from pathlib import Path
import base64, json, subprocess, os
root=Path(__file__).resolve().parents[2]
output=root/'build'/('sync70' if os.environ.get('CUC_SYNC_ENDPOINT') else 'campus_web')
output.mkdir(parents=True,exist_ok=True)
assets={}
for name in 'index.html style.css app.mjs tools.mjs places.mjs campus.png account-sync.mjs planner-sync.mjs vault.mjs qrcode.js ical.mjs manifest.webmanifest 180.png 192.png 512.png login.mjs windows.mjs'.split():
    assets[name]=base64.b64encode((root/'pwa'/name).read_bytes()).decode()
endpoint=os.environ.get('CUC_SYNC_ENDPOINT','')
assets['config.mjs']=base64.b64encode(('export const api=""; export const localCampus=true; export const syncEndpoint='+json.dumps(endpoint)+';').encode()).decode()
entry=output/'local.dart'
entry.write_text("import '../../tool/campus_web/server.dart';\nFuture<void> main()=>serve("+json.dumps(assets)+");\n",encoding='utf8')
subprocess.run(['dart.bat','compile','exe','-DCUC_SYNC_ENDPOINT='+endpoint,str(entry),'-o',str(output/'CampusWeb.exe')],cwd=root,check=True)

