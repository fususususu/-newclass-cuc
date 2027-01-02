const el=id=>document.getElementById(id);
const status=el('status');
function preview(value){
 try{
  if(!/^CUC31:[A-Za-z0-9+/]+={0,2}$/.test(value)||value.length>600000)throw Error();
  const raw=value.slice(6);
    let bytes=Uint8Array.from(atob(raw), c=>c.charCodeAt(0));
    // Ignore alignment bytes after the last closing tag before detecting encoding.
    const endTag=[60,47,116,97,98,108,101,62];
    let last=bytes.length-endTag.length;
    while(last>=0&&!endTag.every((v,i)=>v===bytes[last+i]||(v>=97&&v===bytes[last+i]+32)))last--;
    if(last<0)throw Error();
    bytes=bytes.subarray(0,last+endTag.length);
    let html;
    try {html=new TextDecoder("utf-8",{fatal:true}).decode(bytes)}
    catch {html=new TextDecoder("gb18030").decode(bytes)}
    if(!/^(?:id|d)?=["']Table1["']/i.test(html)||/__VIEWSTATE|__EVENTVALIDATION|TextBox2|密码|验证码|<form\b/i.test(html))throw Error();
    const end=html.toLowerCase().lastIndexOf("</table>");
    if(end<1)throw Error();
    const box=document.createElement("template");
    box.innerHTML='<table id="Table1"'+html.slice(html.indexOf(">"),end+8);
    const root=box.content;
    for (const item of root.querySelectorAll("script,style,input,select,textarea,button,iframe,[hidden],object,embed,link,meta"))item.remove();
    const grid=root.querySelector("#Table1");
    if(!grid||!/星期|周[一二三四五六日天]/.test(grid.textContent))throw Error();
    const tables=[grid,...Array.from(root.querySelectorAll("table")).filter(t=>t!==grid&&/原上课/.test(t.textContent)&&/现上课/.test(t.textContent))];
    for(const t of tables)for(const br of t.querySelectorAll("br"))br.replaceWith("\n");
    const text=tables.map(t=>Array.from(t.rows,row=>Array.from(row.cells,c=>c.textContent.trim().replace(/\n\s*/g,"\n")).join("\t")).join("\n")).join("\n");
    if(!text.trim()||text.length>100000)throw Error();
    status.textContent="请在课表预览中核对第一周周一。";

  el('text').value='';
  location.replace('./#take='+encodeURIComponent(text));
 }catch{status.textContent='未识别到完整的 V3.1 课表，请重新运行直登指令。原课表没有变化。'}
}
el('paste').onclick=async()=>{
 try{preview(await navigator.clipboard.readText());}
 catch{el('fallback').hidden=false;status.textContent='请长按下方输入框，选择「粘贴」，再点「预览粘贴内容」。'}
};
el('read').onclick=()=>preview(el('text').value.trim());
window.onpagehide=()=>{el('text').value=''};
