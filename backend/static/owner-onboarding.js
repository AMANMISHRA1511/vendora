'use strict';
const status=document.getElementById('status'), setup=document.getElementById('setup'), form=document.getElementById('registration');
async function request(path,body){
  const response=await fetch(path,{method:body===undefined?'GET':'POST',cache:'no-store',credentials:'same-origin',headers:body===undefined?{}:{'Content-Type':'application/json'},body:body===undefined?undefined:JSON.stringify(body)});
  const result=await response.json();
  if(!response.ok)throw Error(typeof result.detail==='string'?result.detail:'Request failed.');
  return result;
}
async function init(){
  try{
    const config=await request('/api/owner/setup');
    if(config.owner_identity_recorded){status.textContent='Owner identity has been recorded. Public booking and payments remain disabled.';return;}
    if(!config.prelaunch||!config.available||!config.kyc_ready){status.textContent='Owner setup is locked until the authorized verifier and private invitation are configured.';return;}
    if(config.offline_review){
      document.getElementById('verifier').hidden=true;
      document.getElementById('offline-instructions').hidden=false;
    }else{
    const verifier=new URL(config.verification_url);
    if(verifier.protocol!=='https:'||verifier.username||verifier.password||verifier.hash)throw Error('Invalid verification URL.');
    document.getElementById('verifier').href=verifier.href;
    }
    setup.hidden=false;status.textContent='Private verification is available. Complete the authorized checks first.';
  }catch(e){status.textContent='Setup unavailable. Please contact the owner.';}
}
form.addEventListener('submit',async(event)=>{
  event.preventDefault();
  const button=form.querySelector('button');
  if(button.disabled)return;
  button.disabled=true;status.textContent='Checking signed verification receipt…';
  try{
    await request('/api/owner/register',Object.fromEntries(new FormData(form)));
    form.reset();setup.hidden=true;
    status.textContent='Owner verification recorded. Public booking and payments remain locked.';
    try{await request('/api/logout',{});}catch(_){}
  }catch(e){status.textContent=e.message;button.disabled=false;}
});
init();