'use strict';
window.LCRemote=(()=>{
  const conf=window.LC_CONFIG||{},base=String(conf.url||'').replace(/\/$/,''),key=String(conf.key||'').trim(),storage='lol-cau-pham-v2-session';
  let badKey=false;try{if(key.startsWith('eyJ'))badKey=JSON.parse(atob(key.split('.')[1].replace(/-/g,'+').replace(/_/g,'/'))).role!=='anon'}catch{badKey=true}
  const configured=!badKey&&/^https:\/\/[a-z0-9-]+\.supabase\.co$/i.test(base)&&!!key&&!key.startsWith('sb_secret_');
  let mode=null,session=null,roomCode=null,refreshing=null;
  try{let s=JSON.parse(localStorage.getItem(storage)||'null');if(s?.base===base){mode=s.mode;session=s.session;roomCode=s.code}}catch{}
  function remember(){try{localStorage.setItem(storage,JSON.stringify({base,mode,session,code:roomCode}))}catch{}}
  function clear(){mode=null;session=null;roomCode=null;try{localStorage.removeItem(storage)}catch{}}
  async function send(path,body,access){const h={'apikey':key,'Content-Type':'application/json'};if(access)h.Authorization='Bearer '+access;else if(key.startsWith('eyJ'))h.Authorization='Bearer '+key;let res=await fetch(base+path,{method:'POST',headers:h,body:JSON.stringify(body)});let data=await res.json().catch(()=>({}));if(!res.ok)throw new Error(data.message||data.error_description||data.msg||data.error||'Lỗi kết nối ('+res.status+')');return data}
  async function refresh(){if(!session?.refresh_token)throw Error('Phiên Admin đã hết hạn.');if(!refreshing)refreshing=send('/auth/v1/token?grant_type=refresh_token',{refresh_token:session.refresh_token}).then(s=>{session={...s,expires_at:s.expires_at||Math.floor(Date.now()/1000)+Number(s.expires_in||3600)};remember();return session}).finally(()=>refreshing=null);return refreshing}
  async function rpc(name,params){let access=null;if(mode==='admin'){if(!session?.access_token)throw Error('Cần đăng nhập Admin.');if(!session.expires_at||session.expires_at<Date.now()/1000+60)await refresh();access=session.access_token}return send('/rest/v1/rpc/'+name,params,access)}
  async function read(known=null){return rpc('lc_read',{p_room_code:mode==='guest'?roomCode:null,p_known_version:known})}
  async function login(email,password){clear();let s=await send('/auth/v1/token?grant_type=password',{email,password});mode='admin';session={...s,expires_at:s.expires_at||Math.floor(Date.now()/1000)+Number(s.expires_in||3600)};try{let r=await read();if(r.role!=='admin')throw Error('Tài khoản này không có quyền Admin.');remember();return r}catch(e){clear();throw e}}
  async function join(code){clear();mode='guest';roomCode=code.trim();try{let r=await read();if(r.role!=='guest')throw Error('Mã phòng không hợp lệ.');remember();return r}catch(e){clear();throw e}}
  async function write(version,state){return rpc('lc_write',{p_room_code:mode==='guest'?roomCode:null,p_version:version,p_state:state})}
  async function setCode(code,version){if(mode!=='admin')throw Error('Chỉ Admin được chỉnh sửa mã phòng.');return rpc('lc_set_room_code',{p_code:code,p_version:version})}
  return {configured,mode:()=>mode,read,write,login,join,clear,setCode};
})();

