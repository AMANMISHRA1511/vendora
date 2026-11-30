'use strict';
(() => {
  const version=document.querySelector('meta[name="vedora-ui-version"]')?.content;
  const audience=location.pathname==='/owner'?'pandit':'customer';
  let source=null,refresh=null,connected=false,busy=false,pending=false,timer=null,fallback=null,versionTimer=null,updateAvailable=false;
  const bar=document.createElement('div');
  bar.style.cssText='display:flex;align-items:center;justify-content:space-between;gap:10px;padding:8px 14px;border-bottom:1px solid #e8e3dd;background:white;color:#625a52;font:12px system-ui,sans-serif';
  bar.innerHTML='<span id="sync-status">Connecting to live updates…</span><button type="button" style="padding:5px 10px;min-height:30px;font-size:11px" id="check-updates">Check updates</button>';
  document.querySelector('header').after(bar);
  const status=bar.querySelector('#sync-status'),button=bar.querySelector('button');
  const report=s=>{status.textContent=s};
  function markUpdate(v){if(version&&v&&v!==version){updateAvailable=true;button.textContent='New version available';}}
  async function check(manual=false){try{const r=await fetch('/api/app-version?audience='+audience,{cache:'no-store'});if(!r.ok)throw Error();const d=await r.json();markUpdate(d.ui_version);if(manual){if(updateAvailable){if(confirm('Load the latest website features now? Unsaved form edits may be lost.'))location.reload();}else alert('Web features are up to date. Native app releases are available only after store publication.');}}catch{if(manual)alert('Could not check for updates.');}}
  button.onclick=()=>check(true);
  function schedule(){pending=true;if(timer||busy||document.hidden||!refresh)return;timer=setTimeout(async()=>{timer=null;busy=true;pending=false;try{const result=await refresh();if(result===false){pending=true;report('Live · finish editing to sync')}else report(connected?'Live updates on':'Periodic sync');}catch{pending=true;report('Reconnecting…')}finally{busy=false;if(pending&&!document.hidden)timer=setTimeout(()=>{timer=null;schedule()},1800);}},120);}
  function connect(){if(source)source.close();connected=false;if(!window.EventSource){schedule();return;}source=new EventSource('/api/live');source.addEventListener('ready',ev=>{connected=true;report('Live updates on');try{markUpdate(JSON.parse(ev.data).version)}catch{}schedule();});source.addEventListener('change',schedule);source.onerror=()=>{connected=false;report('Reconnecting…');};}
  function start(fn){refresh=fn;connect();if(!fallback)fallback=setInterval(()=>{if(!connected&&!document.hidden)schedule()},5000);if(!versionTimer)versionTimer=setInterval(()=>{if(!document.hidden)check()},60000);check();}
  function reconnect(){if(refresh){connect();schedule();}}
  document.addEventListener('visibilitychange',()=>{if(!document.hidden){reconnect();check();}});
  window.addEventListener('online',reconnect);
  window.VedoraLive={start,reconnect};
})();
