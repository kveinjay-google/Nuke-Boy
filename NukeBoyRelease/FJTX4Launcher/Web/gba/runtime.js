// NUKE BOY host for endrift/GBA.js. See COPYING for the BSD license.
(async()=>{
'use strict';
const native=value=>window.webkit?.messageHandlers?.launcher?.postMessage(value);
const canvas=document.getElementById('canvas'),hud=document.getElementById('hud');
let gba,config,audio,disposed=false,raf=0,previous=0,credit=0,frames=0,lastHUD=0,hudFrames=0,lastSave=0,saving=null,ready=false;
const keys={A:0,B:1,Select:2,Start:3,ArrowRight:4,ArrowLeft:5,ArrowUp:6,ArrowDown:7,R:8,L:9};
const held=new Set(), sources=new Map();
// Preserve short action presses through actual emulation steps, not wall time.
const pendingButtons=new Map();
function applyButton(name,down){
 const bit=1<<keys[name];if(down)gba.keypad.currentDown&=~bit;else gba.keypad.currentDown|=bit;
}
function sampleButtons(){
 for(const [name,state] of pendingButtons){
  if(state.extra){state.extra=false;continue;}
  if(state.active && (state.presses || !held.has(name))){
   state.active=false;applyButton(name,false);
   if(!state.presses)pendingButtons.delete(name);
  }else if(!state.active && state.presses){
   state.presses--;state.active=true;state.extra=true;applyButton(name,true);
  }
 }
}
function button(name,down,source='button'){
 if(!gba||!Object.hasOwn(keys,name))return;
 if(!sources.has(name))sources.set(name,new Set());
 const owners=sources.get(name);
 if(down)owners.add(source);else owners.delete(source);
 const active=owners.size>0;
 if(name.startsWith('Arrow'))applyButton(name,active);
 else if(active && !held.has(name)){
  const state=pendingButtons.get(name)||{presses:0,active:false,extra:false};
  state.presses=Math.min(8,state.presses+1);pendingButtons.set(name,state);
 }
 if(active)held.add(name);else held.delete(name);
 if(down)audio?.resume().catch(()=>{});
}
function stop(){for(const name of pendingButtons.keys())applyButton(name,false);pendingButtons.clear();sources.clear();held.clear();if(gba)gba.keypad.currentDown=1023;}
let prefs={aspect:'original',volume:1,muted:false,showPerformance:false,...window.__FJTX4Preferences};
function fit(){const stage=document.getElementById('stage'),ratios={original:3/2,wide:16/9,classicWide:16/10,ultrawide:21/9},ratio=ratios[prefs.aspect]||3/2;
 if(prefs.aspect==='screen'){canvas.style.width=stage.clientWidth+'px';canvas.style.height=stage.clientHeight+'px';return;}
 const scale=(prefs.aspect==='crop'?Math.max:Math.min)(stage.clientWidth/ratio,stage.clientHeight);canvas.style.width=scale*ratio+'px';canvas.style.height=scale+'px';}
window.FJTX4ApplySettings=value=>{
 prefs={...prefs,...value};hud.hidden=!prefs.showPerformance;fit();
 if(gba)gba.audio.masterVolume=(prefs.muted||window.__NukeHourQuietTest)?0:Math.max(0,Math.min(1,Number(prefs.volume)||0));
};
window.FJTX4Input={button,stop,setJoystick(x,y){for(const [name,down]of [['ArrowLeft',x<-.3],['ArrowRight',x>.3],['ArrowUp',y<-.3],['ArrowDown',y>.3]])button(name,down,'stick');},setKey(name,code,down){const map={a:'L',s:'R',z:'A',x:'B',Enter:'Start',Shift:'Select',' ':'Select'};button(map[name]||name,down,'keyboard');},key(name,code){this.setKey(name,code,true);setTimeout(()=>this.setKey(name,code,false),100);},tap(){},leftClick(){},rightClick(){},movePointer(){},wheel(){}};
window.FJTX4Save=async()=>{
 if(!ready||disposed)return false;
 if(saving)await saving;
 lastSave=performance.now();
 const save=gba.mmu.save;
 if(!save)return true;
 const state=[{format:'gba-battery-v1',rom:config.archiveID,bytes:Array.from(new Uint8Array(save.buffer))}];
 saving=fetch('api/saves',{method:'POST',body:JSON.stringify(state)});
 try{if(!(await saving).ok)throw Error('GBA 存档写入失败');return true;}
 catch(e){native({status:e.message});throw e;}finally{saving=null;}
};
window.FJTX4Dispose=()=>{stop();disposed=true;cancelAnimationFrame(raf);gba?.pause();audio?.close().catch(()=>{});};
async function data(path){
 const r=await fetch(path);
 if(!r.ok)throw Error('无法读取 '+path);
 return r.arrayBuffer();
}
function failure(e){stop();cancelAnimationFrame(raf);gba?.pause();native({launchFailure:'GBA · '+(e.message||e)});}
try{
 config=await(await fetch('api/config')).json();
 const bios=await data('gba_bios.bin'),rom=await data('game.gba');
 const saved=await(await fetch('api/saves')).json();
 if(disposed)return;
 GameBoyAdvanceKeypad.prototype.registerHandlers=()=>{};
 gba=new GameBoyAdvance();
 gba.retrieveSavedata=()=>false;
 gba.storeSavedata=()=>window.FJTX4Save().catch(()=>{});
 gba.setCanvasDirect(canvas);
 gba.setBios(bios,bios.byteLength===16384);
 if(!gba.setRom(rom))throw Error('卡带无法读取');
 if(saved.length){
  const entry=saved[0];
  if(entry.format!=='gba-battery-v1'||entry.rom!==config.archiveID||entry.bytes?.length!==gba.mmu.save?.buffer.byteLength)throw Error('存档与卡带不匹配');
  gba.setSavedata(Uint8Array.from(entry.bytes).buffer);
 }
 audio=gba.audio.context;
 window.FJTX4ApplySettings(prefs);
 audio?.resume().catch(()=>{});
 const step=1000/59.7275;
 function tick(now){if(disposed)return;raf=requestAnimationFrame(tick);if(document.hidden){previous=0;return;}if(!previous)previous=now-step;credit+=Math.min(50,now-previous);previous=now;let count=0;try{while(credit>=step&&count<2){sampleButtons();gba.advanceFrame();frames++;credit-=step;count++;}if(!ready&&frames>=2){ready=true;lastSave=now;native({gameReady:true,status:'GBA'});}if(now-lastHUD>1000){hud.textContent='GBA · '+Math.round((frames-hudFrames)*1000/Math.max(1,now-lastHUD))+' FPS';hudFrames=frames;lastHUD=now;}if(ready&&now-lastSave>15000&&!saving)window.FJTX4Save().catch(()=>{});}catch(error){failure(error);}}
 raf=requestAnimationFrame(tick);
 document.addEventListener('visibilitychange',()=>{stop();previous=0;credit=0;if(document.hidden){window.FJTX4Save().catch(()=>{});audio?.suspend().catch(()=>{});}else{audio?.resume().catch(()=>{});}});
 window.addEventListener('keydown',e=>{if(e.repeat)return;window.FJTX4Input.setKey(e.key,e.keyCode,true);e.preventDefault();});window.addEventListener('keyup',e=>window.FJTX4Input.setKey(e.key,e.keyCode,false));
 let screenshotStart=0;canvas.addEventListener('touchstart',e=>{if(e.touches.length===3)screenshotStart=performance.now();},{passive:true});canvas.addEventListener('touchend',e=>{if(screenshotStart&&performance.now()-screenshotStart<300&&e.touches.length===0)native({screenshot:true});if(!e.touches.length)screenshotStart=0;},{passive:true});
 new ResizeObserver(fit).observe(document.getElementById('stage'));fit();
}catch(error){failure(error);}
})();
