/* NUKE BOY FC host adapter. JSNES 3.1.0 is separately licensed Apache-2.0. */
(async()=>{
'use strict';
const native=value=>window.webkit?.messageHandlers?.launcher?.postMessage(value);
const canvas=document.getElementById('canvas'),context=canvas.getContext('2d',{alpha:false}),image=context.createImageData(256,240),hud=document.getElementById('hud');
let prefs={aspect:'original',volume:1,muted:false,showPerformance:false,...window.__FJTX4Preferences};
let nes,config,audio,gain,node,disposed=false,raf=0,previous=0,credit=0,frames=0,lastHUD=0,hudFrames=0,lastSave=0,saving=null,ready=false,audioFailures=0;
let left=[],right=[],fallback=[],fallbackOffset=0;
const keys={A:0,B:1,Select:2,Start:3,ArrowUp:4,ArrowDown:5,ArrowLeft:6,ArrowRight:7};
const held=new Set(),sources=new Map();
// Preserve short action presses through actual emulation steps, not wall time.
const pendingButtons=new Map();
function applyButton(name,down){
 if(down)nes.buttonDown(1,keys[name]);else nes.buttonUp(1,keys[name]);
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
 if(!nes||!(name in keys))return;
 if(!sources.has(name))sources.set(name,new Set());const owners=sources.get(name);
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
function stop(){for(const name of pendingButtons.keys())applyButton(name,false);pendingButtons.clear();sources.clear();for(const name of held)nes?.buttonUp(1,keys[name]);held.clear();}
function fit(){const stage=document.getElementById('stage'),ratios={original:4/3,wide:16/9,classicWide:16/10,ultrawide:21/9},ratio=ratios[prefs.aspect]||4/3;
 if(prefs.aspect==='screen'){canvas.style.width=stage.clientWidth+'px';canvas.style.height=stage.clientHeight+'px';return;}
 const scale=(prefs.aspect==='crop'?Math.max:Math.min)(stage.clientWidth/ratio,stage.clientHeight);canvas.style.width=scale*ratio+'px';canvas.style.height=scale+'px';}
window.FJTX4ApplySettings=value=>{prefs={...prefs,...value};hud.hidden=!prefs.showPerformance;fit();if(gain)gain.gain.setTargetAtTime((prefs.muted||window.__NukeHourQuietTest)?0:Math.max(0,Math.min(1,Number(prefs.volume)||0)),audio.currentTime,.02);};
window.FJTX4Input={button,stop,setJoystick(x,y){for(const [name,down]of [['ArrowLeft',x<-.3],['ArrowRight',x>.3],['ArrowUp',y<-.3],['ArrowDown',y>.3]])button(name,down,'stick');},setKey(name,code,down){const map={z:'A',x:'B',Enter:'Start',Shift:'Select',' ':'Select'};button(map[name]||name,down,'keyboard');},key(name,code){this.setKey(name,code,true);setTimeout(()=>this.setKey(name,code,false),100);},tap(){},leftClick(){},rightClick(){},movePointer(){},wheel(){}};
window.FJTX4Save=async()=>{
 if(!nes||!ready||disposed)return false;if(saving)return saving;
 const state=[{format:'nuke-fc-v1',core:'jsnes-3.1.0',rom:config.archiveID,state:nes.toJSON()}];
 // Do not latch a held gamepad button into the persisted state.
 for(const controller of Object.values(state[0].state.controllers||{})){if(controller.state)controller.state.fill(0x40);controller.baseA=controller.baseB=0x40;controller.turboA=controller.turboB=false;}
 saving=(async()=>{const response=await fetch('api/saves',{method:'POST',body:JSON.stringify(state)});if(!response.ok)throw Error('FC 存档写入失败（'+response.status+'）');lastSave=performance.now();return true;})();
 try{return await saving;}catch(error){native({status:error.message});throw error;}finally{saving=null;}
};
window.FJTX4Dispose=()=>{stop();disposed=true;cancelAnimationFrame(raf);node?.disconnect();gain?.disconnect();audio?.close().catch(()=>{});};
function flushAudio(){if(!left.length)return;const packet={left:Float32Array.from(left),right:Float32Array.from(right)};left=[];right=[];if(node?.port)node.port.postMessage(packet,[packet.left.buffer,packet.right.buffer]);else{if(fallback.length>4){fallback=[];fallbackOffset=0;}fallback.push(packet);}}
function failure(error){stop();cancelAnimationFrame(raf);document.getElementById('error').textContent=error.message;native({launchFailure:'FC：'+error.message});}
try{
 native({launchProgress:.35,launchStage:'加载 FC 核心'});
 config=await(await fetch('api/config')).json();
 const data=await(await fetch('game.nes')).arrayBuffer();
 audio=new AudioContext({latencyHint:'interactive'});gain=audio.createGain();gain.connect(audio.destination);
 try{await audio.audioWorklet.addModule('fc/audio-worklet.js');node=new AudioWorkletNode(audio,'nuke-fc-audio',{outputChannelCount:[2]});}
 catch(_){audioFailures++;node=audio.createScriptProcessor(1024,0,2);node.onaudioprocess=e=>{const l=e.outputBuffer.getChannelData(0),r=e.outputBuffer.getChannelData(1);for(let i=0;i<l.length;i++){const p=fallback[0];if(p){l[i]=p.left[fallbackOffset];r[i]=p.right[fallbackOffset++];if(fallbackOffset===p.left.length){fallback.shift();fallbackOffset=0;}}else{l[i]=r[i]=0;}}};}
 node.connect(gain);
 nes=new jsnes.NES({sampleRate:audio.sampleRate,onFrame(buffer){for(let i=0;i<buffer.length;i++){const c=buffer[i],j=i*4;image.data[j]=c&255;image.data[j+1]=(c>>8)&255;image.data[j+2]=(c>>16)&255;image.data[j+3]=255;}context.putImageData(image,0,0);},onAudioSample(l,r){left.push(l);right.push(r);}});
 nes.loadROM(new Uint8Array(data));nes.setFramerate(60.0988);
 const saved=await(await fetch('api/saves')).json();
 if(saved.length){const entry=saved[0];if(entry.format!=='nuke-fc-v1'||entry.rom!==config.archiveID||entry.core!=='jsnes-3.1.0')throw Error('存档与此卡带或核心版本不匹配。请先备份并移走存档。');nes.fromJSON(entry.state);stop();}
 // The enhanced Waixing cartridge reports mapper 74 but has extended banking.
 if(config.archiveID==='636c83c9a9e857e367dea0ca85e151c5970287cf3be694381c4f25fcb8828ba0') nes.mmap.waixing=true;
 window.__NukeFC={core:nes,config,held,audioFailures,get frames(){return frames;}};
 native({diagnosticLog:'[fc-start] '+JSON.stringify({core:'jsnes-3.1.0',restored:saved.length>0,audioState:audio.state,audioFallback:audioFailures})+'\n'});
 window.FJTX4ApplySettings(prefs);await audio.resume().catch(()=>{});
 const step=1000/60.0988;
 function tick(now){if(disposed)return;raf=requestAnimationFrame(tick);if(document.hidden){previous=0;return;}if(!previous)previous=now-step;credit+=Math.min(50,now-previous);previous=now;let count=0;try{while(credit>=step&&count<3){sampleButtons();nes.frame();frames++;credit-=step;count++;}flushAudio();if(!ready&&frames>=2){ready=true;lastSave=now;native({gameReady:true,status:'FC / NES'});}if(now-lastHUD>1000){hud.textContent='FC · '+Math.round((frames-hudFrames)*1000/Math.max(1,now-lastHUD))+' FPS · JSNES';hudFrames=frames;lastHUD=now;}if(ready&&now-lastSave>15000&&!saving)window.FJTX4Save().catch(()=>{});}catch(error){failure(error);}}
 raf=requestAnimationFrame(tick);
 document.addEventListener('visibilitychange',()=>{stop();previous=0;credit=0;if(document.hidden){window.FJTX4Save().catch(()=>{});audio.suspend().catch(()=>{});}else{node.port?.postMessage({reset:true});fallback=[];fallbackOffset=0;audio.resume().catch(()=>{});}});
 window.addEventListener('keydown',e=>{if(e.repeat)return;window.FJTX4Input.setKey(e.key,e.keyCode,true);e.preventDefault();});window.addEventListener('keyup',e=>window.FJTX4Input.setKey(e.key,e.keyCode,false));
 let screenshotStart=0;canvas.addEventListener('touchstart',e=>{if(e.touches.length===3)screenshotStart=performance.now();},{passive:true});canvas.addEventListener('touchend',e=>{if(screenshotStart&&performance.now()-screenshotStart<300&&e.touches.length===0)native({screenshot:true});if(!e.touches.length)screenshotStart=0;},{passive:true});
 new ResizeObserver(fit).observe(document.getElementById('stage'));fit();
}catch(error){failure(error);}
})();
