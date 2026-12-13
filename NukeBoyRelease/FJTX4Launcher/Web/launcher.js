/* NUKE BOY integration. Software frame presentation adapted from boxedwine-shell.js,
 * Copyright (C) 2012-2026 The BoxedWine Team, GPL-2.0-or-later.
 * NUKE BOY modifications documented 2026-12-13: per-profile canvas and frame callback.
 * See legal/Boxedwine-GPL-2.0.txt. No FBNeo exception for this file. */
(() => {
  'use strict';
  const base = new URL('./', location.href).pathname;
  const canvas = document.getElementById('canvas');
  let softwareCanvas=canvas;
  let firstGameGLAt=0;
  let startupTraceDeadline=0;
  const glProbe=window.__San11GLProbe={draws:0};
  const san11Readiness=window.__San11Readiness={samples:0,lastSampleAt:-Infinity,source:null,luma:null,error:null,flippedError:null,matches:0};
  const originalGetContext=HTMLCanvasElement.prototype.getContext;
  HTMLCanvasElement.prototype.getContext=function(type,attributes){
    const isGameGL=gameProfile.id==='san11pk' && this===canvas && /webgl/.test(type);
    const lean = isGameGL && window.__NukeSan11LeanGL;
    const gl=originalGetContext.call(this,type,isGameGL?{
      ...attributes,
      preserveDrawingBuffer:!lean,
      ...(lean?{antialias:false,powerPreference:'low-power'}:{})
    }:attributes);
    if(isGameGL && gl && !gl.__san11Instrumented){
      gl.__san11Instrumented=true;
      log('[startup-milestone]',{event:'browser-webgl-context-created',type,lean:!!lean,antialias:gl.getContextAttributes()?.antialias,preserveDrawingBuffer:gl.getContextAttributes()?.preserveDrawingBuffer});flushLog();
      for(const name of ['drawArrays','drawElements']){const original=gl[name];gl[name]=function(...args){const result=original.apply(this,args);glProbe.draws++;if(!firstGameGLAt){firstGameGLAt=performance.now();log('[startup-milestone]',{event:'first-gl-draw',timeMs:Math.round(firstGameGLAt)});}frameDirty=true;perf.presents++;presentOutput();return result;};}
      // Sample synchronously before the browser may discard the presented buffer.
      for(const name of ['flush','finish']){const original=gl[name];gl[name]=function(...args){const result=original.apply(this,args);if(glProbe.draws>0)checkGameReady('gl-'+name);return result;};}
      san11Readiness.contextAttributes=gl.getContextAttributes?.();
    }
    return gl;
  };
  const outputCanvas=document.getElementById('outputCanvas');
  let preferences={resolution:'native',aspect:'original',volume:1,muted:false,showPerformance:false,...(window.__FJTX4Preferences||{})};
  // Pure policy: reduce redundant presentation first; CPU duty limits are
  // explicit in cool mode, or adapt to OS thermal/low-power notifications.
  function powerPolicy(value) {
    const mode=['auto','performance','cool'].includes(value.powerMode)?value.powerMode:'auto';
    const heat=Math.max(0,Math.min(3,Number(value.thermalLevel)||0));
    let duty=mode==='cool'?0.65:1, fps=mode==='cool'?30:60;
    if(mode==='auto'&&value.lowPower){duty=Math.min(duty,0.75);fps=30;}
    if(heat===2){duty=Math.min(duty,mode==='performance'?0.85:0.75);fps=Math.min(fps,40);}
    if(heat===3){duty=Math.min(duty,0.55);fps=30;}
    return {mode,heat,duty,fps};
  }
  window.FJTX4PowerPolicy=()=>powerPolicy(preferences);
  let resumeAfter=0,outputDirty=false,lastOutputAt=-Infinity,lastFullFrameAt=-Infinity;
  function installPowerGate() {
    const loop=window.MainLoop;
    if(!loop?.runner||loop.runner.__nukePowerGate)return;
    const run=loop.runner;
    function gated(...args) {
      if(disposed)return;
      if(document.hidden){setTimeout(()=>gated(...args),250);return;}
      const wait=Math.min(12,Math.max(0,resumeAfter-performance.now()));
      if(wait>0.5)setTimeout(()=>{if(!disposed)run(...args);},wait);
      else run(...args);
    }
    gated.__nukePowerGate=true;loop.runner=gated;
  }
  const outputGains=new Set();
  let gameProfile={id:'unknown',width:640,height:480,primaryAction:'click',musicMode:'guest'};
  let displayMode = preferences.aspect;
  const hud=document.createElement('div');hud.id='performanceHUD';hud.textContent='正在采集性能参数…';hud.hidden=!preferences.showPerformance;document.body.appendChild(hud);
  function outputGain(context){const gain=context.createGain();gain.gain.value=(preferences.muted||window.__NukeHourQuietTest)?0:preferences.volume;outputGains.add(gain);return gain;}
  window.FJTX4AudioDestination=context=>{const gain=outputGain(context);gain.connect(context.destination);return gain;};
  window.FJTX4ReleaseAudioDestination=gain=>{gain.disconnect();outputGains.delete(gain);};
  window.FJTX4ApplySettings=value=>{
    preferences={...preferences,...value};
    preferences.volume=Math.max(0,Math.min(1,Number(preferences.volume)||0));
    window.FJTX4SetDisplayMode(preferences.aspect);hud.hidden=!preferences.showPerformance;
    for(const gain of outputGains)gain.gain.setTargetAtTime((preferences.muted||window.__NukeHourQuietTest)?0:preferences.volume,gain.context.currentTime,0.02);
    presentOutput();
    log('[settings]',preferences);
  };
  window.FJTX4SetDisplayMode = mode => { displayMode = ['original','wide','classicWide','ultrawide','screen','crop'].includes(mode) ? mode : 'original'; fitCanvas(); };
  function fitCanvas(){
    const stage=document.getElementById('stage');
    // GDI movies and desktop transitions use their own canvas. Fit that
    // surface too, so switching renderers cannot expose a desktop-sized crop.
    for(const target of new Set([canvas,softwareCanvas])){
      if(!target?.width||!target?.height)continue;
      const ratios={original:target.width/target.height,wide:16/9,classicWide:16/10,ultrawide:21/9};
      if(ratios[displayMode]){
        const width=Math.min(stage.clientWidth,stage.clientHeight*ratios[displayMode]);
        target.style.width=width+'px';target.style.height=(width/ratios[displayMode])+'px';continue;
      }
      const scale=(displayMode==='crop'?Math.max:Math.min)(stage.clientWidth/target.width,stage.clientHeight/target.height);
      target.style.width=(displayMode==='screen'?stage.clientWidth:target.width*scale)+'px';
      target.style.height=(displayMode==='screen'?stage.clientHeight:target.height*scale)+'px';
    }
  }
  new ResizeObserver(fitCanvas).observe(document.getElementById('stage'));
  new MutationObserver(fitCanvas).observe(canvas,{attributes:true,attributeFilter:['width','height']});
  window.addEventListener('resize',fitCanvas);fitCanvas();
  function presentOutput(){outputDirty=true;}
  let outputCopyDeferred=false;
  function flushOutput(){
    if(!outputCanvas)return;
    const sizes={'960x720':[960,720],'1280x960':[1280,960]};
    let size=sizes[preferences.resolution];
    if(preferences.resolution==='device'){
      const width=Math.max(640,Math.min(2560,Math.round(canvas.getBoundingClientRect().width*(window.devicePixelRatio||1))));
      size=[width,Math.round(width*canvas.height/canvas.width)];
    }
    if(!size){outputCanvas.hidden=true;canvas.style.opacity='1';return;}
    if(outputCanvas.width!==size[0]||outputCanvas.height!==size[1]){outputCanvas.width=size[0];outputCanvas.height=size[1];}
    const r=canvas.getBoundingClientRect();outputCanvas.style.width=r.width+'px';outputCanvas.style.height=r.height+'px';
    const context=outputCanvas.getContext('2d');if(!context)return;context.imageSmoothingEnabled=true;context.imageSmoothingQuality='high';
    if(!canvas.width||!canvas.height||canvas.isContextLost?.())return;
    try {context.drawImage(canvas,0,0,outputCanvas.width,outputCanvas.height);}
    catch(error){if(error.name==='InvalidStateError'){if(!outputCopyDeferred)log('[present-deferred]',{reason:error.name,width:canvas.width,height:canvas.height});outputCopyDeferred=true;return;}throw error;}
    outputCopyDeferred=false;outputCanvas.hidden=false;canvas.style.opacity='0';
  }
  const native = value => window.webkit?.messageHandlers?.launcher?.postMessage(value);
  let logQueue = [], booted = false, rightClick = false, saveBusy = false, gameRevealed = false;
  function log(...items) { logQueue.push('['+Math.round(performance.now())+'ms] '+items.map(x => typeof x === 'string' ? x : JSON.stringify(x)).join(' ')); if(!booted || logQueue.length>=40) flushLog(); }
  function status(text) { document.getElementById('bootStatus').textContent = text; native({status:text}); log('[status]',text); }
  let launchValue=0.06,launchFault='',launchFailureReported=false;
  function launchProgress(value,stage){
    if(gameRevealed||value<launchValue)return;
    launchValue=Math.max(launchValue,Math.min(0.99,value));
    native({launchProgress:launchValue,launchStage:stage});
    log('[launch-progress]',Math.round(launchValue*100),stage);
  }

  async function flushLog() {
    if (!logQueue.length) return;
    const batch = logQueue.splice(0,100).join('\n')+'\n';
    // Native bridge survives a dying WebContent process better than an async fetch.
    try { for(let i=0;i<batch.length;i+=12000)native({diagnosticLog:batch.slice(i,i+12000)}); } catch {logQueue.unshift(batch);if(logQueue.length>500)logQueue.length=500;}

  }
  window.__NukeGraphicsLibraryCheckpoint=(stage, member)=>{
    if(gameProfile.id==='san11pk'&&!gameRevealed){
      log('[graphics-library]',{stage,member});
      flushLog();
    }
  };
  const originalLog = console.log.bind(console), originalError = console.error.bind(console);
  console.log = (...v) => { originalLog(...v); log(...v); };
  console.error = (...v) => { originalError(...v); log('[error]',...v); };
  window.__NukeReportBootFailure=message=>native(gameRevealed?{error:String(message)}:{launchFailure:String(message)});
  window.addEventListener('error', e => { window.__NukeReportBootFailure(e.message); log('[exception]',e.message,e.filename,e.lineno,e.error?.stack); flushLog(); });
  window.addEventListener('unhandledrejection',e=>{ window.__NukeReportBootFailure(String(e.reason)); log('[rejection]',String(e.reason),e.reason?.stack); flushLog(); });
  setInterval(flushLog,250);
  document.addEventListener("visibilitychange",flushLog);
  window.addEventListener("pagehide",flushLog);
  window.FJTX4SetScheduler=mode=>{
    if(!window.Browser?.mainLoop?.func)return;
    window._emscripten_set_main_loop_timing(mode==='immediate'?2:1,mode==='immediate'?0:1);
    log('[scheduler]',mode);
  };
  const nativeCosts=window.__FJTX4NativeCosts={sleepCalls:0,sleepRequestedMs:0,sleepWallMs:0,renderCalls:0,renderMs:0,fsReadCalls:0,fsReadMs:0};
  function installCostProfile(){
    if(window.ASM_CONSTS?.[3]){
      const render=window.ASM_CONSTS[3];window.ASM_CONSTS[3]=function(...args){const t=performance.now();try{return render.apply(this,args);}finally{nativeCosts.renderCalls++;nativeCosts.renderMs+=performance.now()-t;}};
    }
    if(window.FS?.read){
      const read=window.FS.read;window.FS.read=function(...args){const t=performance.now();try{return read.apply(this,args);}finally{nativeCosts.fsReadCalls++;nativeCosts.fsReadMs+=performance.now()-t;}};
    }
  }
  const perf={loops:0,busyMs:0,maxSliceMs:0,presents:0,displayFrames:0};let frameDirty=false;
  let disposed=false;
  function frameTick(){
    if(disposed)return;
    const now=performance.now();
    if(outputDirty&&now-lastOutputAt>=1000/powerPolicy(preferences).fps-0.5){outputDirty=false;lastOutputAt=now;flushOutput();}
    if(frameDirty)perf.displayFrames++;frameDirty=false;requestAnimationFrame(frameTick);
  }
  requestAnimationFrame(frameTick);let sliceStart=0,profileStart=performance.now();
  let visibilityChangedInWindow=false;
  document.addEventListener('visibilitychange',()=>{
    visibilityChangedInWindow=true;
    log('[runtime-visibility]',{state:document.visibilityState,hidden:document.hidden});
  });
  window.__FJTX4BeginSlice=()=>{installPowerGate();sliceStart=performance.now();};
  window.__FJTX4EndSlice=()=>{
    const duration=performance.now()-sliceStart,policy=powerPolicy(preferences);
    perf.loops++;perf.busyMs+=duration;perf.maxSliceMs=Math.max(perf.maxSliceMs,duration);
    const duty=gameRevealed||policy.heat===3?policy.duty:1;
    resumeAfter=duty<1&&duration>=0.5?performance.now()+Math.min(12,duration*(1/duty-1)):0;
  };
  const present=CanvasRenderingContext2D.prototype.putImageData;
  CanvasRenderingContext2D.prototype.putImageData=function(...args){
    if(this.canvas===canvas){
      const data=args[0],full=data?.width===canvas.width&&data?.height===canvas.height&&args[1]===0&&args[2]===0&&args.length===3;
      const now=performance.now();
      if(full&&gameRevealed&&now-lastFullFrameAt<1000/powerPolicy(preferences).fps-0.5)return;
      if(full)lastFullFrameAt=now;
    }
    const result=present.apply(this,args);if(this.canvas===canvas){perf.presents++;frameDirty=true;presentOutput();}return result;
  };
  setInterval(()=>{
    if(!booted)return;
    const now=performance.now(),elapsed=now-profileStart;
    if(window.__NukeStartupDiagnostics&&now>=startupTraceDeadline){window.__NukeStartupDiagnostics=false;log('[startup-trace]',{event:'window-ended',limitSeconds:90});}
    const fps=Number((perf.displayFrames*1000/elapsed).toFixed(1));
    hud.textContent=`${outputCanvas&&!outputCanvas.hidden?outputCanvas.width:canvas.width}×${outputCanvas&&!outputCanvas.hidden?outputCanvas.height:canvas.height} · 呈现 ${fps} FPS · 模拟占用 ${Math.min(100,Math.round(perf.busyMs/elapsed*100))}% · 缓存 ${Math.round((window.FJTX4ZipCacheStats?.().bytes||0)/1048576)} MB`;
    log('[runtime-memory]',{wasmHeapBytes:window.__FJTX4Module?.HEAPU32?.buffer?.byteLength??null,zipCacheBytes:window.FJTX4ZipCacheStats?.().bytes||0,scope:'WebContent-reported buffers; excludes JIT/native allocations'});
    log('[performance]',{...perf,nativeCosts:{...nativeCosts},fps,elapsedMs:Math.round(elapsed),busyPercent:Math.round(perf.busyMs/elapsed*100),presentsPerSecond:Number((perf.presents*1000/elapsed).toFixed(1)),visibility:document.visibilityState,foregroundSample:!document.hidden&&!visibilityChangedInWindow,visibilityChangedInWindow,power:powerPolicy(preferences),scheduler:window.MainLoop?.timingMode,timingValue:window.MainLoop?.timingValue});
    if(gameProfile.id==='san11pk'&&!gameRevealed)log('[startup-wait]',{gl:{...glProbe},readiness:{...san11Readiness},audio:{...audioMetrics}});
    perf.loops=perf.busyMs=perf.maxSliceMs=perf.presents=perf.displayFrames=0;profileStart=now;visibilityChangedInWindow=false;for(const key of Object.keys(nativeCosts))nativeCosts[key]=0;
  },5000);
  const audioMetrics={callbacks:0,nonzeroCallbacks:0,peak:0,maxSupplyDelayMs:0,maxGenerateMs:0};
  const AudioAPI=window.AudioContext||window.webkitAudioContext;
  if(AudioAPI?.prototype.createScriptProcessor){
    const create=AudioAPI.prototype.createScriptProcessor;
    AudioAPI.prototype.createScriptProcessor=function(...args){
      if(args[1]===0 && this.audioWorklet && window.AudioWorkletNode){
        const context=this,chunk=args[0]||2048,channels=args[2]||2,gain=outputGain(this);
        let node=null,handler=null,destination=null,closed=false;
        const bridge={get onaudioprocess(){return handler;},set onaudioprocess(value){handler=value;},
          connect(target){if(destination===target)return;destination=target;gain.disconnect();gain.connect(target);if(node)node.connect(gain);},
          disconnect(){closed=true;if(node)node.disconnect();gain.disconnect();outputGains.delete(gain);}};
        context.audioWorklet.addModule(base+'audio-output.js').then(()=>{
          if(closed)return;
          node=new AudioWorkletNode(context,'fjtx4-buffered-output',{numberOfInputs:0,numberOfOutputs:1,outputChannelCount:[channels],processorOptions:{chunk}});
          node.port.onmessage=({data})=>{
            if(closed)return;
            if(data.metrics)log('[audio-buffer]',data.metrics);
            if(!data.need||!handler)return;
            if(Number.isFinite(data.requestTime))audioMetrics.maxSupplyDelayMs=Math.max(audioMetrics.maxSupplyDelayMs,Math.max(0,(context.currentTime-data.requestTime)*1000));
            const generationStart=performance.now();
            for(let n=0;n<data.need;n++){
              const outputBuffer=context.createBuffer(channels,chunk,context.sampleRate);
              handler.call(bridge,{outputBuffer,playbackTime:context.currentTime});
              const samples=[];let peak=0;
              for(let c=0;c<channels;c++){
                const values=outputBuffer.getChannelData(c);
                for(let i=0;i<values.length;i+=32)peak=Math.max(peak,Math.abs(values[i]));
                samples.push(new Float32Array(values));
              }
              audioMetrics.callbacks++;if(peak>0.0001)audioMetrics.nonzeroCallbacks++;
              audioMetrics.peak=Math.max(audioMetrics.peak,peak);
              node.port.postMessage({channels:samples},samples.map(x=>x.buffer));
            }
            audioMetrics.maxGenerateMs=Math.max(audioMetrics.maxGenerateMs,performance.now()-generationStart);
          };
          if(destination)node.connect(gain);
          log('[audio-output] buffered AudioWorklet', {chunk,channels,sampleRate:context.sampleRate});
        }).catch(error=>{
          log('[audio-output] fallback',String(error));
          if(closed)return;
          node=create.apply(context,args);node.onaudioprocess=event=>handler?.call(bridge,event);
          if(destination)node.connect(gain);
        });
        return bridge;
      }
      const node=create.apply(this,args);
      if(args[1]===0){
        const gain=outputGain(this),connect=node.connect.bind(node),disconnect=node.disconnect.bind(node);let connected=false;
        node.connect=function(target){if(!connected){connect(gain);connected=true;}gain.connect(target);return target;};
        node.disconnect=function(){disconnect();gain.disconnect();outputGains.delete(gain);};
      }
      let proto=node,descriptor;
      while(proto&&!descriptor){descriptor=Object.getOwnPropertyDescriptor(proto,'onaudioprocess');proto=Object.getPrototypeOf(proto);}
      if(descriptor?.set){
        const setter=descriptor.set;let handler=null;
        Object.defineProperty(node,'onaudioprocess',{configurable:true,get(){return handler;},set(value){
          handler=value;
          setter.call(node,value?function(event){
            value.call(this,event);let peak=0;
            for(let c=0;c<event.outputBuffer.numberOfChannels;c++){
              const samples=event.outputBuffer.getChannelData(c);
              for(let i=0;i<samples.length;i+=32)peak=Math.max(peak,Math.abs(samples[i]));
            }
            audioMetrics.callbacks++;if(peak>0.0001)audioMetrics.nonzeroCallbacks++;
            audioMetrics.peak=Math.max(audioMetrics.peak,peak);
          }:null);
        }});
      }
      return node;
    };
  }
  setInterval(()=>{
    const core=window.__FJTX4Module?.boxedwineAudio;
    if(core)log('[audio-core]',core.snapshot());
    const context=core?.context||window.__FJTX4Module?.SDL2?.audioContext;
    if(context)log('[audio-metrics]',JSON.stringify({...audioMetrics,state:context.state,sampleRate:context.sampleRate,settings:preferences,outputGains:Array.from(outputGains,g=>g.gain.value),hudVisible:!hud.hidden,zipCache:window.FJTX4ZipCacheStats?.(),rangeCache:window.Rich4RangeStats?.(),sessionType:navigator.audioSession?.type,sessionState:navigator.audioSession?.state,displayMode,canvasRect:{width:canvas.clientWidth,height:canvas.clientHeight}}));
  },5000);


  function inject(source) { const s=document.createElement('script');s.textContent=source;document.body.appendChild(s); }
  async function script(path) { const r=await fetch(base+path); if(!r.ok)throw Error('资源加载失败：'+path+' ('+r.status+')');inject(await r.text()); }
  function makeDirectories(fs,path) { let current=''; for(const segment of path.split('/').slice(0,-1)){if(!segment)continue;current+='/'+segment;try{fs.mkdirSync(current);}catch(e){if(!fs.existsSync(current))throw e;}} }
  function restore(entries) {
    const fs=BrowserFS.BFSRequire('fs'), Buffer=BrowserFS.BFSRequire('buffer').Buffer;
    for(const entry of entries){
      if(!['/root/base','/root/files'].includes(entry.mount)||entry.path.split('/').includes('..'))continue;
      const path=entry.mount+'/'+entry.path.replace(/^\//,'');
      try { makeDirectories(fs,path);fs.writeFileSync(path,Buffer.from(entry.data,'base64')); }
      catch(e){ log('[save-restore]',path,String(e)); }
    }
    log('Restored save files:',entries.length);
  }
  function configureChinese(){
    const fs=BrowserFS.BFSRequire('fs'), prefix='/root/base/home/username/.wine/';
    function patch(file,section,values){
      const path=prefix+file,header='['+section.replace(/\\/g,'\\\\')+']';
      const lines=fs.readFileSync(path,'utf8').split('\n');
      let first=lines.findIndex(line=>line.startsWith(header));
      if(first<0){first=lines.length;lines.push('',header+' 0');first++;}
      let end=first+1;while(end<lines.length&&!lines[end].startsWith('['))end++;
      const keys=Object.keys(values);
      const body=lines.slice(first+1,end).filter(line=>!keys.some(key=>line.startsWith(JSON.stringify(key)+'=')));
      for(const [key,value] of Object.entries(values))body.push(JSON.stringify(key)+'='+(typeof value==='number'?'dword:'+(value>>>0).toString(16).padStart(8,'0'):JSON.stringify(value)));
      lines.splice(first+1,end-first-1,...body,'');fs.writeFileSync(path,lines.join('\n'));
    }
    if(gameProfile.id==='san11pk' && window.__NukeSan11GDI){
      patch('user.reg','Software\\Wine\\Direct3D',{DirectDrawRenderer:'gdi',renderer:'gdi'});
      log('[startup-milestone]',{event:'wine-gdi-configured'});
    }
    if(gameProfile.id==='san9pk') {
      const directory=window.__NukeGameDirectory || 'San9PK';
      const install='D:\\'+directory.replace(/\//g,'\\')+'\\';
      patch('user.reg','Software\\Koei\\San9 Tc\\Install',{InstallInfo:install});
      patch('user.reg','Software\\Koei\\San9PK Tc\\Install',{InstallInfo:install});
      patch('user.reg','Software\\Wine\\DllOverrides',{koeiwma:'native,builtin'});
      for(const root of ['San9 Tc','San9PK Tc'])patch('user.reg','Software\\Koei\\'+root+'\\Configs',{PlayMovie:0,PlayBGM:1,PlaySound:1,FullScreen:1});
      const dll='/root/files/'+directory+'/koeiwma.dll';makeDirectories(fs,dll);
      fs.writeFileSync(dll,BrowserFS.BFSRequire('buffer').Buffer.from(window.__NukeWmaDLL));
      log('[san9-install]',install);
    }
    if(gameProfile.id==='mm7') {
      const directory=window.__NukeGameDirectory || 'mofameng7';
      patch('system.reg','Software\\New World Computing\\Might and Magic VII\\1.0',{
        'Use D3D':0,startinwindow:0,'Launcher Ran Once':1,'Ran once':1,
        '3DSoundProvider':'None',Disable3DSound:1,'Detail Level':1,
        'D3D Device':0,D3DAvailable:0,CDDRIVE:'E:',soundflag:9,musicflag:9,CharVoices:9,
        valAlwaysRun:1,WalkSound:1,graphicsmode:0,resolution:0
      });
      const defaults={"KEY_FORWARD": "上", "KEY_BACKWARD": "下", "KEY_LEFT": "左", "KEY_RIGHT": "右", "KEY_ATTACK": "A", "KEY_CASTREADY": "S", "KEY_YELL": "Y", "KEY_JUMP": "X", "KEY_COMBAT": "回车键", "KEY_EVENTTRIGGER": "空格键", "KEY_CAST": "C", "KEY_PASS": "B", "KEY_CHARCYCLE": "TAB", "KEY_QUEST": "Q", "KEY_QUICKREF": "Z", "KEY_REST": "R", "KEY_TIMECAL": "I", "KEY_AUTONOTES": "N", "KEY_MAPBOOK": "M", "KEY_LOOKUP": "PAGE_UP", "KEY_LOOKDOWN": "PAGE_DOWN", "KEY_CENTERVIEWPT": "INSERT", "KEY_ZOOMIN": "句号键", "KEY_ZOOMOUT": "逗号键", "KEY_FLYUP": "HOME", "KEY_FLYDOWN": "END", "KEY_LAND": "DELETE", "KEY_ALWAYSRUN": "O"};
      const registry=fs.readFileSync(prefix+'system.reg','utf8').split('\n');
      const missing=Object.fromEntries(Object.entries(defaults).filter(([key])=>!registry.some(line=>line.startsWith(JSON.stringify(key)+'='))));
      patch('system.reg','Software\\New World Computing\\Might and Magic VII\\1.0',missing);
      patch('system.reg','Software\\Wine\\Drives',{'e:':'cdrom'});
      log('[mm7-config]',{renderer:'software',directory});
    }
    patch('system.reg','System\\CurrentControlSet\\Control\\Nls\\CodePage',{ACP:gameProfile.id==='mm7'?'936':'950',OEMCP:gameProfile.id==='mm7'?'936':'950',MACCP:'10002'});
    patch('system.reg','System\\CurrentControlSet\\Control\\Nls\\Language',{Default:'0404',InstallLanguage:'0404'});
    patch('user.reg','Control Panel\\International',{Locale:'00000404',LocaleName:'zh-TW',sLanguage:'CHT',sCountry:'Taiwan'});
    patch('user.reg','Software\\Wine\\Fonts\\Replacements',{'PMingLiU':'Noto Sans CJK TC','MingLiU':'Noto Sans CJK TC','MS Shell Dlg':'Noto Sans CJK TC','MS Shell Dlg 2':'Noto Sans CJK TC','Tahoma':'Noto Sans CJK TC'});
    patch('system.reg','Software\\Microsoft\\Windows NT\\CurrentVersion\\FontSubstitutes',{'細明體':'Noto Sans CJK TC','新細明體':'Noto Sans CJK TC','MingLiU':'Noto Sans CJK TC','PMingLiU':'Noto Sans CJK TC','MS Shell Dlg':'Noto Sans CJK TC','MS Shell Dlg 2':'Noto Sans CJK TC','Microsoft Sans Serif':'Noto Sans CJK TC','Tahoma':'Noto Sans CJK TC'});
    const fontPath=prefix+'drive_c/windows/Fonts/NotoSansCJKtc-Regular.otf';
    const fontBytes=BrowserFS.BFSRequire('buffer').Buffer.from(window.__FJTX4TraditionalFont);
    makeDirectories(fs,fontPath);fs.writeFileSync(fontPath,fontBytes);
    const fontCopy='/root/base/usr/local/share/fonts/NotoSansCJKtc-Regular.otf';
    makeDirectories(fs,fontCopy);fs.writeFileSync(fontCopy,fontBytes);
    patch('system.reg','Software\\Microsoft\\Windows NT\\CurrentVersion\\Fonts',{'Noto Sans CJK TC (OpenType)':'NotoSansCJKtc-Regular.otf'});
    log('[font-ready]',{family:'Noto Sans CJK TC',bytes:fontBytes.length});
    log('Configured Traditional Chinese locale and font fallbacks');
    {
      // All bundled profiles use the same preinitialized Wine prefix. Match its actual ZIP mtime
      // so timezone/DOS timestamp conversion cannot trigger a full wineboot on every launch.
      const inf='/root/base/opt/wine/share/wine/wine.inf',marker=prefix+'.update-timestamp';
      try {const expected=Math.floor(fs.statSync(inf).mtime.getTime()/1000);fs.writeFileSync(marker,String(expected)+'\r\n');log('[prefix-timestamp]',{expected});}catch(error){log('[prefix-timestamp-error]',String(error));}
    }
  }
  // Paths are relative to an overlay mount, with one leading slash.
  function shouldPersistFile(mount,path) {
    if(!['/root/base','/root/files'].includes(mount)||typeof path!=='string'||!path.startsWith('/')||path.includes('\\')||/[\x00-\x1f\x7f]/.test(path))return false;
    const segments=path.slice(1).split('/');
    if(segments.some(segment=>!segment||segment==='.'||segment==='..')||path==='/.deletedFiles.log')return false;
    if(mount==='/root/files')return !(gameProfile.id==='san9pk'&&/\/(koeiwma\.dll|nuke-wma-state\.bin)$/i.test(path));
    if(/^\/home\/username\/\.wine\/((user|userdef|system)\.reg|\.update-timestamp)$/.test(path))return true;
    const folder={san11pk:'San11 Tc',san9pk:'San9 TC'}[gameProfile.id];
    if(!folder)return false;
    const directory='/home/username/.wine/drive_c/users/username/Documents/Koei/'+folder+'/';
    if(!path.startsWith(directory))return false;
    // Persist game data/settings, never incidental font or scratch caches.
    return !path.slice(directory.length).split('/').some(segment=>/^(fonts|cache|caches|tmp|temp)$/i.test(segment));
  }
  async function save() {
    if(!booted||saveBusy||(gameProfile.id==='san11pk'&&!gameRevealed))return;
    saveBusy=true;
    try {
      const fs=BrowserFS.BFSRequire('fs'), root=fs.getRootFS(), result=[];
      let total=0;
      for(const mount of ['/root/base','/root/files']){
        const overlay=root.mntMap[mount];if(!overlay?.getOverlayedFileSystems)continue;
        const writable=overlay.getOverlayedFileSystems().writable;
        function walk(dir){
          for(const name of writable.readdirSync(dir)){
            const path=dir==='/'?'/'+name:dir+'/'+name,stat=writable.statSync(path,false);
            if(stat.isDirectory())walk(path);
            else if(stat.isFile() && path!=='/.deletedFiles.log'){
              if(!shouldPersistFile(mount,path))continue;
              const bytes=fs.readFileSync(mount+path);total+=bytes.length;
              if(total>12*1024*1024)throw Error('存档超过 12 MB，请保留当前会话。');
              result.push({mount,path,data:bytes.toString('base64')});
            }
          }
        }
        walk('/');
      }
      const response=await fetch(base+'api/saves',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(result)});
      if(!response.ok)throw Error('保存失败 ('+response.status+')');
      native({status:'存档已同步 · '+new Date().toLocaleTimeString('zh-CN')});
      log('Save sync:',result.length,'files',total,'bytes');
    }catch(e){native({status:'存档同步失败：'+e.message});log('[save-error]',String(e));}
    finally{saveBusy=false;}
  }
  window.FJTX4Dispose=()=>{
    disposed=true;stopControls();clearInterval(readyTimer);
    window.__FJTX4Module?.boxedwineAudio?.shutdown();
    if(typeof _emscripten_cancel_main_loop==='function')_emscripten_cancel_main_loop();
  };
  window.FJTX4Save = save;
  window.FJTX4Input={
    movePointer(dx,dy){
      dx=Number(dx);dy=Number(dy);if(!Number.isFinite(dx)||!Number.isFinite(dy))return;
      canvas.focus();resumeAudio();
      const x=Math.max(0,Math.min(canvas.width-1,cursor.x+dx)),y=Math.max(0,Math.min(canvas.height-1,cursor.y+dy));
      const runtime=window.__FJTX4Module;
      if(gameProfile.id!=='san9pk'&&runtime?._boxedwineEmscriptenMouseMove){
        runtime._boxedwineEmscriptenMouseMove(Math.round(x-cursor.x),Math.round(y-cursor.y),1);cursor={x,y};paintTouchCursor();
      }else mouse('mousemove',clientAt(x,y),0);
    },
    right(value){rightClick=value;},
    setJoystick(x,y,mode='cursor',speed=1){updateJoystick(x,y,mode,speed);},
    leftClick(){clickCursor(0,true);},
    rightClick(){clickCursor(2,true);},
    wheel(steps){
      steps=Math.max(-12,Math.min(12,Math.trunc(Number(steps)||0)));if(!steps)return;
      canvas.focus();resumeAudio();
      const runtime=window.__FJTX4Module;
      if(runtime?._boxedwineEmscriptenMouseWheel){
        const delivered=runtime._boxedwineEmscriptenMouseWheel(steps);
        log('[controller-wheel]',{steps,delivered,route:'core-current-cursor'});return;
      }
      const point=clientAt(cursor.x,cursor.y);
      canvas.dispatchEvent(new MouseEvent('mousemove',{...point,buttons:0,bubbles:true,cancelable:true,view:window}));
      for(let i=0;i<Math.abs(steps);i++)canvas.dispatchEvent(new WheelEvent('wheel',{...point,deltaY:Math.sign(steps),deltaMode:1,bubbles:true,cancelable:true,view:window}));
      log('[controller-wheel]',{steps,route:'SDL'});
    },
    // The manual specifies left-clicking the player's raised portrait, not Space.
    rollDice(){if(gameProfile.primaryAction==='portrait')window.FJTX4Input.tap(350,430);else clickCursor(0,true);},
    stop(){stopControls();},
    tap(x,y){
      const r=canvas.getBoundingClientRect();
      log('[diagnostic-input]',{x,y,width:canvas.width,height:canvas.height,rect:{left:r.left,top:r.top,width:r.width,height:r.height},nativeInput:!!window.__FJTX4Module?._boxedwineEmscriptenMouseMove});
      const t=new Touch({identifier:1,target:canvas,clientX:r.left+x*r.width/canvas.width,clientY:r.top+y*r.height/canvas.height});
      canvas.dispatchEvent(new TouchEvent('touchstart',{touches:[t],targetTouches:[t],changedTouches:[t],bubbles:true,cancelable:true}));
      setTimeout(()=>canvas.dispatchEvent(new TouchEvent('touchend',{touches:[],targetTouches:[],changedTouches:[t],bubbles:true,cancelable:true})),120);
    },
    setKey(key,code,down){
      if(down)pressedKeys.set(key,code);else {pressedKeys.delete(key);clearTimeout(keyReleases.get(key));keyReleases.delete(key);}
      if(down)canvas.focus();
      const module=window.__FJTX4Module,scan={Escape:41,Enter:40,Tab:43,' ':44,ArrowLeft:80,ArrowUp:82,ArrowDown:81,ArrowRight:79,PageUp:75,PageDown:78,Insert:73,Backspace:42,CapsLock:57,Delete:76,Shift:225,Control:224,Alt:226,'0':39,'1':30,'2':31,'3':32,'4':33,'5':34,'6':35,'7':36,'8':37,'9':38,'-':45,'=':46,'[':47,']':48,'\\':49,';':51,"'":52,'`':53,',':54,'.':55,'/':56}[key] || (/^F([1-9]|1[0-2])$/.test(key)?57+Number(key.slice(1)):0) || (/^[a-z]$/i.test(key)?key.toLowerCase().charCodeAt(0)-93:0);
      if(scan&&module?._boxedwineEmscriptenKey){module._boxedwineEmscriptenKey(scan,code,down?1:0);return;}
      const event=new KeyboardEvent(down?'keydown':'keyup',{key,code:key===' '?'Space':key,keyCode:code,which:code,bubbles:true,cancelable:true});
      Object.defineProperty(event,'keyCode',{get:()=>code});Object.defineProperty(event,'which',{get:()=>code});document.dispatchEvent(event);
    },
    key(key,code){
      clearTimeout(keyReleases.get(key));keyReleases.delete(key);
      if(pressedKeys.has(key))window.FJTX4Input.setKey(key,code,false);
      window.FJTX4Input.setKey(key,code,true);
      keyReleases.set(key,setTimeout(()=>window.FJTX4Input.setKey(key,code,false),150));
    }
  };
  function resumeAudio(){
    try { if(navigator.audioSession) navigator.audioSession.type=['midi-cache','wma-cache'].includes(gameProfile.musicMode)?'ambient':'playback'; } catch(e) { log('[audio-session]',String(e)); }
    for(const context of [window.SDL?.audioContext,window.SDL2?.audioContext,window.__FJTX4Module?.SDL2?.audioContext]){
      if(context && context.state!=='closed' && context.state!=='running')context.resume().catch(e=>log('[audio-resume]',String(e)));
    }
  }
  window.FJTX4ResumeAudio=resumeAudio;
  resumeAudio();
  document.addEventListener('visibilitychange',()=>{if(!document.hidden)resumeAudio();});
  window.addEventListener('pageshow',resumeAudio);
  window.addEventListener('pointerdown',resumeAudio,{capture:true});
  window.addEventListener('touchstart',resumeAudio,{capture:true,passive:true});
  // The original game asks for display mode at each launch. Select our virtual
  // 800x600 mode only after its distinctive blue desktop/four-button dialog appears.
  let displayModeSelected=false,displayChecks=0;
  const displayTimer=setInterval(()=>{
    if(gameProfile.id!=='fjtx4')return;
    if(displayModeSelected||++displayChecks>180){clearInterval(displayTimer);return;}
    if(canvas.width!==800||canvas.height!==600)return;
    try{
      const ctx=canvas.getContext('2d');if(!ctx)return;
      const pixel=(x,y)=>Array.from(ctx.getImageData(x,y,1,1).data);
      const blue=p=>Math.abs(p[0]-59)<20&&Math.abs(p[1]-112)<20&&Math.abs(p[2]-166)<20;
      const gray=p=>p[0]>160&&p[0]<250&&Math.abs(p[0]-p[1])<12&&Math.abs(p[1]-p[2])<12;
      if(blue(pixel(40,40))&&blue(pixel(760,550))&&[160,290,420,590].every(x=>gray(pixel(x,330)))){
        displayModeSelected=true;log('[display] selected original 800x600 dialog');window.FJTX4Input.tap(590,315);
      }
    }catch(e){log('[display-detect]',String(e));clearInterval(displayTimer);}
  },1000);
  const pressedKeys=new Map(),keyReleases=new Map();
  let touchButton=0, cursor={x:400,y:300},clickRelease=0,clickPress=0,clickButton=0,clickDown=false,clickRelative=false,clickPoint=null;
  let joystick={x:0,y:0,mode:'cursor',speed:1},joyFrame=0,joyTime=0,panRelease=0;
  let joyRemainder={x:0,y:0};
  let joyKeys=new Set(),panKeys=new Set(),sentKeys=new Set();
  let directionRepeat=0;
  function applyDirections(){
    const wanted=new Set([...joyKeys,...panKeys]);
    const codes={ArrowLeft:37,ArrowUp:38,ArrowRight:39,ArrowDown:40};
    for(const k of sentKeys)if(!wanted.has(k))window.FJTX4Input.setKey(k,codes[k],false);
    for(const k of wanted)if(!sentKeys.has(k))window.FJTX4Input.setKey(k,codes[k],true);
    sentKeys=wanted;
    // Vanilla MM7 advances movement/turning on repeated WM_KEYDOWN messages.
    // Native desktop keyboards generate repeats; a touch joystick does not.
    if(gameProfile.id==='mm7'&&wanted.size&&!directionRepeat){
      directionRepeat=setInterval(()=>{for(const key of sentKeys)window.FJTX4Input.setKey(key,codes[key],true);},55);
    } else if(!wanted.size&&directionRepeat){clearInterval(directionRepeat);directionRepeat=0;}
  }
  // iOS has no desktop mouse pointer: GDI/SDL system cursors are not painted
  // into the game framebuffer. Draw a touch-inert cursor in the same coordinates
  // used by San9 motion and clicks, including letterboxing/output scaling.
  let touchCursor=null;
  function prepareTouchCursor(){
    if(!['san9pk','mm7'].includes(gameProfile.id)||touchCursor)return;
    touchCursor=document.createElement('div');
    touchCursor.setAttribute('aria-hidden','true');
    touchCursor.style.cssText='position:fixed;width:18px;height:24px;z-index:8;pointer-events:none;background:white;clip-path:polygon(0 0,0 90%,25% 68%,45% 100%,62% 92%,43% 61%,83% 61%);filter:drop-shadow(1px 1px 1px black);';
    document.body.appendChild(touchCursor);
    setInterval(paintTouchCursor,100);window.addEventListener('resize',paintTouchCursor);
  }
  function paintTouchCursor(){if(!touchCursor)return;const p=clientAt(cursor.x,cursor.y);touchCursor.style.left=p.clientX+'px';touchCursor.style.top=p.clientY+'px';touchCursor.hidden=!gameRevealed;}
  function clientAt(x,y){const r=canvas.getBoundingClientRect();return {clientX:r.left+x*r.width/canvas.width,clientY:r.top+y*r.height/canvas.height};}
  function mouse(type,touch,button){
    const r=canvas.getBoundingClientRect();if(!r.width||!r.height)return;
    const x=Math.max(0,Math.min(canvas.width-1,(touch.clientX-r.left)*canvas.width/r.width));
    const y=Math.max(0,Math.min(canvas.height-1,(touch.clientY-r.top)*canvas.height/r.height));
    cursor={x,y};paintTouchCursor();
    const module=window.__FJTX4Module;
    if(module?._boxedwineEmscriptenMouseMove && module?._boxedwineEmscriptenMouseButton){
      if(type==='mousemove')module._boxedwineEmscriptenMouseMove(Math.round(x),Math.round(y),0);
      else module._boxedwineEmscriptenMouseButton(type==='mousedown'?1:0,button===2?1:button===1?2:button,Math.round(x),Math.round(y),0);
      return;
    }
    canvas.dispatchEvent(new MouseEvent(type,{clientX:touch.clientX,clientY:touch.clientY,button,buttons:type==='mouseup'?0:(button===2?2:1),bubbles:true,cancelable:true,view:window}));
  }
  function sendClickButton(down,button,relative,point){
    const runtime=window.__FJTX4Module;
    if(relative&&runtime?._boxedwineEmscriptenMouseButton){
      // The core owns the cursor and observes guest warps. A mouse button must not reposition it.
      runtime._boxedwineEmscriptenMouseButton(down?1:0,button===2?1:button===1?2:button,0,0,1);
    } else mouse(down?'mousedown':'mouseup',point||clientAt(cursor.x,cursor.y),button);
  }
  function clickCursor(button=0,useCurrentCursor=false){
    canvas.focus();resumeAudio();const point=clientAt(cursor.x,cursor.y);
    const relative=gameProfile.id!=='san9pk'&&useCurrentCursor&&!!window.__FJTX4Module?._boxedwineEmscriptenMouseButton;
    clearTimeout(clickPress);clickPress=0;
    if(clickRelease){clearTimeout(clickRelease);clickRelease=0;}
    if(clickDown){sendClickButton(false,clickButton,clickRelative,clickPoint);clickDown=false;}
    clickButton=button;clickRelative=relative;clickPoint=point;
    if(!relative)mouse('mousemove',point,button);
    log('[controller-click]',relative?{button,position:'guest-current',holdMs:120}:{button,x:Math.round(cursor.x),y:Math.round(cursor.y),holdMs:120});
    clickPress=setTimeout(()=>{
      clickPress=0;
      if(!relative)mouse('mousemove',point,button);
      sendClickButton(true,button,relative,point);clickDown=true;
      clickRelease=setTimeout(()=>{clickRelease=0;sendClickButton(false,button,relative,point);clickDown=false;},120);
    },0);
  }
  let cameraAnchor=null;
  function moveCamera(x,y){
    if(!cameraAnchor)cameraAnchor={...cursor};
    mouse('mousemove',clientAt(Math.abs(x)>0.2?(x>0?canvas.width-1:0):canvas.width/2,Math.abs(y)>0.2?(y>0?canvas.height-1:0):canvas.height/2),0);
  }
  function stopCamera(){
    if(!cameraAnchor)return;
    const anchor=cameraAnchor;cameraAnchor=null;
    // Restore inside the viewport so a cursor left at an edge cannot keep scrolling.
    mouse('mousemove',clientAt(Math.max(24,Math.min(canvas.width-25,anchor.x)),Math.max(24,Math.min(canvas.height-25,anchor.y))),0);
  }
  function runJoystick(now){
    joyFrame=0;if((!joystick.x&&!joystick.y)||document.hidden)return;
    if(joystick.mode==='camera'&&gameProfile.id==='san9pk'){moveCamera(joystick.x,joystick.y);joyFrame=requestAnimationFrame(runJoystick);return;}
    if(joystick.mode!=='cursor')return;
    const dt=Math.min(0.05,Math.max(0,(now-(joyTime||now))/1000));joyTime=now;
    const x=cursor.x+joystick.x*360*joystick.speed*dt,y=cursor.y+joystick.y*360*joystick.speed*dt;
    const runtime=window.__FJTX4Module;
    if(gameProfile.id==='san9pk'){
      // San9 uses a GDI cursor. Motion and clicks share game-pixel coordinates.
      mouse('mousemove',clientAt(x,y),0);
    } else if(runtime?._boxedwineEmscriptenMouseMove){
      // Keep fractional delta remainder for slow, precise aiming.
      const dx=joystick.x*360*joystick.speed*dt+joyRemainder.x,dy=joystick.y*360*joystick.speed*dt+joyRemainder.y;
      const ix=Math.round(dx),iy=Math.round(dy);joyRemainder={x:dx-ix,y:dy-iy};
      const boundedX=Math.max(0,Math.min(canvas.width-1,cursor.x+ix)),boundedY=Math.max(0,Math.min(canvas.height-1,cursor.y+iy));
      const sentX=Math.round(boundedX-cursor.x),sentY=Math.round(boundedY-cursor.y);
      if(sentX||sentY)runtime._boxedwineEmscriptenMouseMove(sentX,sentY,1);
      cursor={x:boundedX,y:boundedY};paintTouchCursor();
    } else mouse('mousemove',clientAt(x,y),0);
    joyFrame=requestAnimationFrame(runJoystick);
  }
  function updateJoystick(x,y,mode,speed){
    x=Number.isFinite(x)?Math.max(-1,Math.min(1,x)):0;y=Number.isFinite(y)?Math.max(-1,Math.min(1,y)):0;
    if((joystick.x||joystick.y)&&!x&&!y)log('[controller-input]',{mode:joystick.mode,x:Math.round(cursor.x),y:Math.round(cursor.y)});
    if(cameraAnchor&&(mode!=='camera'||(!x&&!y)))stopCamera();
    joystick={x,y,mode,speed:Math.max(0.5,Math.min(2,Number(speed)||1))};
    joyKeys=new Set();
    if(mode==='camera'&&gameProfile.id!=='san9pk'){
      if(Math.abs(x)>0.2)joyKeys.add(x>0?'ArrowRight':'ArrowLeft');
      if(Math.abs(y)>0.2)joyKeys.add(y>0?'ArrowDown':'ArrowUp');
    }
    applyDirections();
    if((mode==='cursor'||(mode==='camera'&&gameProfile.id==='san9pk'))&&(x||y)){if(!joyFrame){joyTime=performance.now();joyFrame=requestAnimationFrame(runJoystick);}}
    else {cancelAnimationFrame(joyFrame);joyFrame=0;joyTime=0;joyRemainder={x:0,y:0};}
  }
  function stopControls(){
    updateJoystick(0,0,'cursor',1);stopCamera();clearTimeout(panRelease);panKeys.clear();applyDirections();
    for(const [key,code] of [...pressedKeys])window.FJTX4Input.setKey(key,code,false);
    if(gesture?.down)mouse('mouseup',gesture.last,touchButton);gesture=null;
    clearTimeout(clickPress);clickPress=0;
    if(clickRelease){clearTimeout(clickRelease);clickRelease=0;}
    if(clickDown){sendClickButton(false,clickButton,clickRelative,clickPoint);clickDown=false;}
  }
  function panView(dx,dy){
    if(gameProfile.id==='san9pk'){moveCamera(-dx,-dy);clearTimeout(panRelease);panRelease=setTimeout(stopCamera,160);return;}
    panKeys=new Set();
    // Drag the map content with the fingers; the camera travels in the opposite direction.
    if(Math.abs(dx)>1.5)panKeys.add(dx>0?'ArrowLeft':'ArrowRight');
    if(Math.abs(dy)>1.5)panKeys.add(dy>0?'ArrowUp':'ArrowDown');
    applyDirections();clearTimeout(panRelease);
    panRelease=setTimeout(()=>{panKeys.clear();applyDirections();},100);
  }
  let gesture=null;
  const centroid=touches=>({x:(touches[0].clientX+touches[1].clientX)/2,y:(touches[0].clientY+touches[1].clientY)/2});
  function consume(e){e.preventDefault();e.stopImmediatePropagation();}
  canvas.addEventListener('touchstart',e=>{
    consume(e);if(!e.touches.length)return;canvas.focus();resumeAudio();
    if(e.touches.length>=3){
      const moved=!!gesture?.panned||!!gesture?.down;stopControls();
      gesture={multi:true,screenshot:true,time:performance.now(),moved:false,cancelled:moved||e.touches.length!==3,origins:new Map(Array.from(e.touches,t=>[t.identifier,{x:t.clientX,y:t.clientY}]))};return;
    }
    if(gesture?.screenshot)return;
    if(e.touches.length>=2){
      if(gesture?.down)mouse('mouseup',gesture.last,touchButton);
      gesture={multi:true,last:centroid(e.touches),panX:0,panY:0};return;
    }
    if(gesture?.multi)return;
    touchButton=rightClick?2:0;
    gesture={multi:false,start:e.touches[0],last:e.touches[0],down:false};
    mouse('mousemove',e.touches[0],touchButton);
    // Defer mouse down until a single-finger drag or tap is certain, so a second finger cannot click.
  },{capture:true,passive:false});
  canvas.addEventListener('touchmove',e=>{
    consume(e);if(!gesture)return;
    if(gesture.screenshot){
      for(const t of e.touches){const start=gesture.origins.get(t.identifier);if(!start||Math.hypot(t.clientX-start.x,t.clientY-start.y)>12)gesture.moved=true;}
      return;
    }
    if(e.touches.length>=2){
      if(!gesture.multi){if(gesture.down)mouse('mouseup',gesture.last,touchButton);gesture={multi:true,last:centroid(e.touches),panX:0,panY:0};return;}
      const p=centroid(e.touches);gesture.panX+=p.x-gesture.last.x;gesture.panY+=p.y-gesture.last.y;
      if(Math.hypot(gesture.panX,gesture.panY)>=3){gesture.panned=true;panView(gesture.panX,gesture.panY);gesture.panX=0;gesture.panY=0;}
      gesture.last=p;return;
    }
    if(gesture.multi||!e.touches.length)return;
    const p=e.touches[0];
    if(!gesture.down&&Math.hypot(p.clientX-gesture.start.clientX,p.clientY-gesture.start.clientY)>8){mouse('mousemove',gesture.start,touchButton);mouse('mousedown',gesture.start,touchButton);gesture.down=true;}
    if(gesture.down)mouse('mousemove',p,touchButton);gesture.last=p;
  },{capture:true,passive:false});
  for(const type of ['touchend','touchcancel'])canvas.addEventListener(type,e=>{
    consume(e);if(!gesture)return;
    if(gesture.screenshot){
      if(type==='touchcancel')gesture.cancelled=true;
      for(const t of e.changedTouches){const start=gesture.origins.get(t.identifier);if(!start||Math.hypot(t.clientX-start.x,t.clientY-start.y)>12)gesture.moved=true;}
      if(!e.touches.length){const capture=!gesture.cancelled&&!gesture.moved&&performance.now()-gesture.time<650;gesture=null;if(capture)native({screenshot:true});}
      return;
    }
    if(gesture.multi){clearTimeout(panRelease);stopCamera();panKeys.clear();applyDirections();if(!e.touches.length)gesture=null;return;}
    const p=e.changedTouches[0]||gesture.last;
    if(gesture.down)mouse('mouseup',p,touchButton);
    else if(type==='touchend'){
      mouse('mousemove',p,touchButton);
      const rect=canvas.getBoundingClientRect();
      log('[touch-tap]',{button:touchButton,x:Math.round(cursor.x),y:Math.round(cursor.y),clientX:p.clientX,clientY:p.clientY,canvasWidth:canvas.width,canvasHeight:canvas.height,rect:{left:rect.left,top:rect.top,width:rect.width,height:rect.height}});
      clickCursor(touchButton);
    }
    gesture=null;
    if(rightClick){rightClick=false;native({rightConsumed:true});}
  },{capture:true,passive:false});
  document.addEventListener('visibilitychange',()=>{if(document.hidden){stopControls();if(gesture?.down)mouse('mouseup',gesture.last,touchButton);gesture=null;}});
  window.addEventListener('pagehide',stopControls);
  canvas.addEventListener('contextmenu',e=>e.preventDefault());

  window.addEventListener('rich4-midi',event=>{if(gameProfile.musicMode!=='midi-cache')return;log('[midi-request]',event.detail.path);native({midi:event.detail});});
  // Compare only a tiny downsample; keep Windows/Wine startup frames covered.
  let readyReference=null,readyMatches=0;
  const readyCanvas=document.createElement('canvas');readyCanvas.width=32;readyCanvas.height=24;
  const readyContext=readyCanvas.getContext('2d',{willReadFrequently:true});
  async function loadReadyReference(){
    const response=await fetch(base+'art/'+gameProfile.readyReference);
    if(response.ok)readyReference=await response.json();
  }
  function checkGameReady(source='timer'){
    if(gameRevealed||!readyReference||!booted)return;
    const san11=gameProfile.id==='san11pk',now=performance.now();
    if(san11 && !window.__NukeSan11GDI){
      // Async snapshots can see cleared frames and must not consume the sync sampling slot.
      if(!source.startsWith('gl-')||!glProbe.draws||!firstGameGLAt||now-firstGameGLAt<200||now-san11Readiness.lastSampleAt<250)return;
    }
    if(san11){
      if(now-san11Readiness.lastSampleAt<250)return;
      san11Readiness.lastSampleAt=now;san11Readiness.source=source;
    }
    try {
      readyContext.drawImage(san11&&window.__NukeSan11GDI?softwareCanvas:canvas,0,0,32,24);
      const data=readyContext.getImageData(0,0,32,24).data;
      let error=0,flippedError=0,luma=0;
      for(let y=0;y<24;y++)for(let x=0;x<32;x++){
        const i=(y*32+x)*4,j=(y*32+x)*3,k=((23-y)*32+x)*3;
        for(let channel=0;channel<3;channel++){
          error+=Math.abs(data[i+channel]-readyReference[j+channel]);
          flippedError+=Math.abs(data[i+channel]-readyReference[k+channel]);
        }
        luma+=0.2126*data[i]+0.7152*data[i+1]+0.0722*data[i+2];
      }
      error/=readyReference.length;flippedError/=readyReference.length;luma/=32*24;
      const bestError=san11?Math.min(error,flippedError):error;
      const nonempty=!san11||luma>8;
      // CoreGraphics and browser downsampling differ on the title's fine gold/text stripes (observed MAE39–45).
      const matchThreshold=san11?50:27;
      readyMatches=bestError<matchThreshold&&nonempty?readyMatches+1:0;
      if(san11)Object.assign(san11Readiness,{samples:san11Readiness.samples+1,luma,error,flippedError,bestError,matches:readyMatches,draws:glProbe.draws,width:canvas.width,height:canvas.height});
      if(readyMatches>=2){gameRevealed=true;log('[game-ready]',{criterion:'reference-image-match',imageError:bestError,source,flipped:san11&&flippedError<error});native({launchProgress:1,launchStage:'载入完成',gameReady:true});clearInterval(readyTimer);}
    }catch(error){if(san11){san11Readiness.failure=String(error);san11Readiness.matches=0;}readyMatches=0;}
  }
  window.__NukeSoftwareFramePresented=()=>{
    if(softwareCanvas.style.visibility==='hidden'){
      softwareCanvas.style.visibility='visible';
      canvas.style.visibility='hidden';
      if(outputCanvas)outputCanvas.hidden=true;
      log('[startup-milestone]',{event:'first-software-present'});
      flushLog();
    }
    checkGameReady('software-present');
  };
  const readyTimer=setInterval(checkGameReady,250);
  window.NukeAliasGameExecutable=function(fs,alias,source) {
  const normalize=p=>('/'+p).replace(/\/+/g,'/').replace(/\/$/,'')||'/';
  alias=normalize(alias);source=normalize(source);
  if(alias===source)return fs;
  const parent=alias.slice(0,alias.lastIndexOf('/'))||'/',name=alias.slice(alias.lastIndexOf('/')+1);
  const mapped=p=>normalize(p).toLowerCase()===alias.toLowerCase()?source:p;
  const view=Object.create(fs);
  for(const key of ['openSync','statSync','existsSync','readFileSync','realpathSync','open','stat','exists','readFile','realpath']) {
    if(typeof fs[key]==='function')view[key]=function(path,...args){return fs[key].call(fs,mapped(path),...args);};
  }
  const add=(path,entries)=>normalize(path).toLowerCase()===parent.toLowerCase()&&!entries.some(e=>e.toLowerCase()===name.toLowerCase())?[...entries,name]:entries;
  view.readdirSync=path=>add(path,fs.readdirSync(path));
  view.readdir=(path,callback)=>fs.readdir(path,(error,entries)=>callback(error,error?entries:add(path,entries)));
  return view;
};
  async function boot(){
    if(location.protocol!=='nuke-hour:'||!window.__NukeHourOfflineTransport?.socketFree)throw Error('离线资源传输未初始化');
    status('正在加载兼容环境…');launchProgress(0.10,'读取游戏配置');
    try {if(navigator.audioSession)navigator.audioSession.type=['midi-cache','wma-cache'].includes(gameProfile.musicMode)?'ambient':'playback';}catch(error){log('[audio-session]',String(error));}
    log('[offline-capabilities]',{scheme:location.protocol,secure:globalThis.isSecureContext,socketFree:window.__NukeHourOfflineTransport?.socketFree});
    log('[audio-capabilities]',{isolated:globalThis.crossOriginIsolated===true,shared:typeof SharedArrayBuffer!=='undefined'});
    const config=await (await fetch(base+'api/config')).json();
    gameProfile=config.profile;prepareTouchCursor();
    window.__NukeStartupDiagnostics=gameProfile.id==='san11pk';
    startupTraceDeadline=performance.now()+90_000;
    if(gameProfile.id==='san11pk'){
      softwareCanvas=document.createElement('canvas');softwareCanvas.id='boxedwine-webgl-canvas-0';softwareCanvas.width=1024;softwareCanvas.height=768;softwareCanvas.style.cssText='position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);visibility:hidden;pointer-events:none';document.getElementById('stage').appendChild(softwareCanvas);new MutationObserver(fitCanvas).observe(softwareCanvas,{attributes:true,attributeFilter:['width','height']});
      canvas.width=1024;canvas.height=768;
      window.__FJTX4ZipCacheLimit=64*1024*1024;
      fitCanvas();
    }
    try {if(navigator.audioSession)navigator.audioSession.type=['midi-cache','wma-cache'].includes(gameProfile.musicMode)?'ambient':'playback';}catch(error){log('[audio-session]',String(error));}
    loadReadyReference().catch(error=>log('[ready-reference]',String(error)));
    log('[game-profile]',gameProfile);
    log('[game-archive]',{id:config.archiveID,bytes:config.archiveBytes,entries:config.archiveEntries,executable:config.executable});
    launchProgress(0.16,'读取存档与字体');
    const saves=await (await fetch(base+'api/saves')).json();
    await script('runtime/jszip.min.js');
    const fontResponse=await fetch(base+'overlay/traditional-fonts.zip');
    if(!fontResponse.ok)throw Error('繁體字型資源載入失敗');
    const fontZip=new JSZip(await fontResponse.arrayBuffer());
    const fontEntry=fontZip.file('home/username/.wine/drive_c/windows/Fonts/NotoSansCJKtc-Regular.otf');
    if(!fontEntry)throw Error('繁體字型資源不完整');
    window.__FJTX4TraditionalFont=fontEntry.asUint8Array();
    if(gameProfile.id==='san9pk') {
      const response=await fetch(base+'compat/san9/koeiwma.dll');if(!response.ok)throw Error('三国志9音乐适配组件缺失');
      window.__NukeWmaDLL=new Uint8Array(await response.arrayBuffer());
      window.__NukeWmaCommand=text=>{const marker='[san9-wma] ';const at=text.indexOf(marker);if(at<0)return;try {const value=JSON.parse(text.slice(at+marker.length));native({wma:value});}catch(e){log('[san9-wma-error]',String(e));}};
    }
    launchProgress(0.25,'加载离线文件系统');
    await script('runtime/browserfs.boxedwine.js');
    if(gameProfile.id==='san9pk')window.__NukeWmaState=state=>{
      try {const fs=BrowserFS.BFSRequire('fs'),bytes=BrowserFS.BFSRequire('buffer').Buffer.alloc(24);
        bytes.writeUInt32LE(0x4e574d41,0);bytes.writeUInt32LE(state.playing?1:0,4);bytes.writeUInt32LE(state.paused?1:0,8);
        const position=Math.max(0,Math.round(Number(state.position)||0));bytes.writeUInt32LE(position>>>0,12);bytes.writeUInt32LE(Math.floor(position/4294967296)>>>0,16);bytes.writeUInt32LE((state.serial||0)>>>0,20);
        makeDirectories(fs,'/root/base/tmp/nuke-wma-state.bin');fs.writeFileSync('/root/base/tmp/nuke-wma-state.bin',bytes);
      }catch(e){log('[wma-state-error]',String(e));}
    };

    // Upstream remote ZipFS hard-codes /boxedwine/fs/. Keep all reads in our private URL prefix.
    launchProgress(0.32,'加载运行核心');
    let shell=await (await fetch(base+'runtime/boxedwine-shell.js')).text();
    const originalDirectory=config.executable.split('/').slice(0,-1).join('/');
    const directory=config.workingDirectory ?? originalDirectory;
    // Preserve the canonical Win32 module name for renamed San11 PK clients.
    // The ZIP remains untouched and the alias retains ZipFS's lazy file handle.
    const exe=gameProfile.id==='san11pk'?'san11pk.exe':config.executable.split('/').pop();
    const launchPath='/'+(directory?directory+'/':'')+exe;
    const executableAlias=launchPath!=='/'+config.executable ? {path:launchPath,source:'/'+config.executable} : null;
    log('[compatibility-layout]',{executable:config.executable,launchExecutable:exe,workingDirectory:directory,relocated:directory!==originalDirectory,canonicalAlias:!!executableAlias});
    window.__NukeGameDirectory=directory;
    const params=new URLSearchParams({ondemand:'root',root:'fullWine1.7.55-v8',app:'FJTX4',p:exe,work:'/home/username/.wine/dosdevices/d:/'+directory,auto:'true',sound:'true',bpp:'32',overlay:'',...(window.__NukeSan11GDI?{webgl:'0'}:{}),'inline-default-ondemand-root-overlay':''}).toString();
    window.__FJTX4Base=base;window.__FJTX4Restore=()=>{launchProgress(0.70,"恢复游戏存档");log("[boot-stage] restore start");restore(saves);launchProgress(0.76,"配置中文与兼容组件");log("[boot-stage] configure start");configureChinese();log("[boot-stage] configure complete");};
    window.toggleConsole=()=>{};
    inject(shell+`\n
      var OriginalEmscriptenFS=BrowserFS.EmscriptenFS;
      BrowserFS.EmscriptenFS=function(){
        var adapter=new OriginalEmscriptenFS(FS,PATH,{EPERM:63,ENOENT:44,ESRCH:71,EINTR:27,EIO:29,ENXIO:60,E2BIG:1,ENOEXEC:45,EBADF:8,ECHILD:12,EAGAIN:6,EWOULDBLOCK:6,ENOMEM:48,EACCES:2,EFAULT:21,ENOTBLK:105,EBUSY:10,EEXIST:20,EXDEV:75,ENODEV:43,ENOTDIR:54,EISDIR:31,EINVAL:28,ENFILE:41,EMFILE:33,ENOTTY:59,ETXTBSY:74,EFBIG:22,ENOSPC:51,ESPIPE:70,EROFS:69,EMLINK:34,EPIPE:64,EDOM:18,ERANGE:68,ENOMSG:49,EIDRM:24,ECHRNG:106,EL2NSYNC:156,EL3HLT:107,EL3RST:108,ELNRNG:109,EUNATCH:110,ENOCSI:111,EL2HLT:112,EDEADLK:16,ENOLCK:46,EBADE:113,EBADR:114,EXFULL:115,ENOANO:104,EBADRQC:103,EBADSLT:102,EDEADLOCK:16,EBFONT:101,ENOSTR:100,ENODATA:116,ETIME:117,ENOSR:118,ENONET:119,ENOPKG:120,EREMOTE:121,ENOLINK:47,EADV:122,ESRMNT:123,ECOMM:124,EPROTO:65,EMULTIHOP:36,EDOTDOT:125,EBADMSG:9,ENOTUNIQ:126,EBADFD:127,EREMCHG:128,ELIBACC:129,ELIBBAD:130,ELIBSCN:131,ELIBMAX:132,ELIBEXEC:133,ENOSYS:52,ENOTEMPTY:55,ENAMETOOLONG:37,ELOOP:32,EOPNOTSUPP:138,EPFNOSUPPORT:139,ECONNRESET:15,ENOBUFS:42,EAFNOSUPPORT:5,EPROTOTYPE:67,ENOTSOCK:57,ENOPROTOOPT:50,ESHUTDOWN:140,ECONNREFUSED:14,EADDRINUSE:3,ECONNABORTED:13,ENETUNREACH:40,ENETDOWN:38,ETIMEDOUT:73,EHOSTDOWN:142,EHOSTUNREACH:23,EINPROGRESS:26,EALREADY:7,EDESTADDRREQ:17,EMSGSIZE:35,EPROTONOSUPPORT:66,ESOCKTNOSUPPORT:137,EADDRNOTAVAIL:4,ENETRESET:39,EISCONN:30,ENOTCONN:53,ETOOMANYREFS:141,EUSERS:136,EDQUOT:19,ESTALE:72,ENOTSUP:138,ENOMEDIUM:148,EILSEQ:25,EOVERFLOW:61,ECANCELED:11,ENOTRECOVERABLE:56,EOWNERDEAD:62,ESTRPIPE:135});
        for(var ops of [adapter.node_ops,adapter.stream_ops])
          for(var key of Object.getOwnPropertyNames(Object.getPrototypeOf(ops)))
            if(typeof ops[key]==='function')ops[key]=ops[key].bind(ops);
        return adapter;
      };
      var originalSetup=initialSetup;
      Module.preRun=[function(){
        if(!FS.createFolder)FS.createFolder=function(parent,name){return FS.mkdir((typeof parent==='string'?parent:FS.getPath(parent))+'/'+name);};
        if(!FS.createDataFile)FS.createDataFile=function(parent,name,data){FS.writeFile((typeof parent==='string'?parent:FS.getPath(parent))+'/'+name,data);};
        originalSetup();
      }];
      Module.gameProfile=${JSON.stringify(config.profile)};
      Config.isRunningInline=true;
      Config.extraZipFiles=[];
      Config.locateRootBaseUrl=${JSON.stringify(base+'boxedwine/fs/')};
      Config.locateAppBaseUrl=${JSON.stringify(base+'boxedwine/fs/')};
      Config.locateOverlayBaseUrl=${JSON.stringify(base+'overlay/')};
      Config.urlParams=${JSON.stringify(params)};
      getParameter=function(key){return new URLSearchParams(Config.urlParams).get(key)||'';};
      buildAppFileSystems=function(callback){
        buildRemoteZipFile('FJTX4.zip',function(zipfs){
          var alias=${JSON.stringify(executableAlias)};
          if(alias)zipfs=window.NukeAliasGameExecutable(zipfs,alias.path,alias.source);
          if(window.__NukeSan11VideoCompat&&Module.gameProfile.id==='san11pk')console.log('[san11-video-compat] DirectShow disabled for affected iPad session');
          callback(new BrowserFS.FileSystem.FolderAdapter('/',zipfs));
        });
      };
      var originalStart=start;
      start=function(){window.__FJTX4Restore();console.log("[boot-stage] runtime start");originalStart();};
      var originalParams=getEmulatorParams;
      getEmulatorParams=function(){var a=originalParams();if(window.__NukeSan11GDI)a.unshift("-env","WINE_D3D_CONFIG=renderer=gdi");if(window.__NukeWineTrace)a.unshift('-env','WINEDEBUG=+loaddll,+seh');if(window.__NukeLegacyMPEG2)a.unshift('-env','NUKE_MPEG2_LEGACY=1');a.unshift('-resolution',${JSON.stringify(String(config.profile.width)+'x'+String(config.profile.height))},'-env','LANG=zh_TW.UTF-8','-env','LC_ALL=zh_TW.UTF-8','-env','LOCPATH=/usr/lib/locale','-env','WINEDLLOVERRIDES=mscoree,mshtml='+(window.__NukeSan11VideoCompat&&Module.gameProfile.id==='san11pk'?';quartz=':''));return a;};
      Module.boxedwinePresentSoftwareFrame= (function() {
          var canvas = null;
          var context = null;
          function finishPresent(presentState) {
            if (presentState && typeof Atomics !== "undefined") {
              Atomics.store(presentState, 0, 0);
            }
          }
          return function(width, height, buffer, presentState) {
            if (!canvas) {
              canvas = document.getElementById(${JSON.stringify(config.profile.id==='san11pk'?'boxedwine-webgl-canvas-0':'canvas')});
            }
            if (!canvas || !buffer) {
              finishPresent(presentState);
              return;
            }
            if (canvas.width !== width) {
              canvas.width = width;
            }
            if (canvas.height !== height) {
              canvas.height = height;
            }
            var canvasFrame = canvas.parentElement;
            if (canvasFrame) {
              canvasFrame.style.setProperty("--boxedwine-canvas-width", width || 800);
              canvasFrame.style.setProperty("--boxedwine-canvas-height", height || 600);
            }
            if (!context) {
              context = canvas.getContext("2d");
            }
            if (context) {
              context.putImageData(new ImageData(new Uint8ClampedArray(buffer), width, height), 0, 0);
              if(window.__NukeSan11GDI)window.__NukeSoftwareFramePresented();
            }
            finishPresent(presentState);
          };
        })();
      Module.canvas=document.getElementById('canvas');
      Module.locateFile=function(path){return ${JSON.stringify(base+'runtime/')}+(${JSON.stringify(config.profile.id)}==='san11pk'&&path==='boxedwine.wasm'?'boxedwine-san11.wasm':path);};
      Module.print=function(text){console.log(String(text));window.__NukeWmaCommand?.(String(text));window.__FJTX4ProcessExited?.(String(text));};
      Module.printErr=function(text){console.error(String(text));window.__FJTX4ProcessExited?.(String(text));};
      Module.setStatus=function(text){if(text)console.log('[runtime]',text);window.__NukeCoreProgress?.(text);};
      Module.preMainLoop=window.__FJTX4BeginSlice;
      Module.postMainLoop=window.__FJTX4EndSlice;
      Module.onRuntimeInitialized=function(){window.__FJTX4Ready();};
      Module.onAbort=function(reason){console.error('[wasm-abort]',String(reason),new Error().stack);window.__NukeReportBootFailure?.('运行核心异常终止：'+String(reason));};
      Module.onExit=function(code){console.log('Runtime exited:',code);window.__FJTX4Exited(code);};
      if(Module.gameProfile.id==='mm7') {
        var originalEmulatorParams=getEmulatorParams;
        getEmulatorParams=function(){var p=originalEmulatorParams();var i=p.indexOf('/bin/wine');p.splice(i,0,'-mount_drive',Config.appDirPrefix+'/'+${JSON.stringify(directory)},'e');return p;};
      }
      window.__FJTX4Module=Module;
    `);
    window.__NukeCoreProgress=text=>{if(!booted){const m=String(text).match(/\(([\d.]+)\/([\d.]+)\)/);if(m&&Number(m[2])>0)launchProgress(0.32+0.30*Math.min(1,Number(m[1])/Number(m[2])),'初始化运行核心');}};
    window.__FJTX4Ready=()=>{installCostProfile();booted=true;launchProgress(0.88,'启动游戏程序，等待首帧');status('正在载入游戏…');document.getElementById('loading').style.display='none';canvas.focus();setTimeout(save,20000);};
    let exitReported=false;
    window.__FJTX4Exited=async code=>{
      if(exitReported||disposed)return;
      exitReported=true;
      try {await save();await flushLog();}
      finally {native({gameExited:true,exitCode:Number(code)||0});}
    };
    window.__FJTX4ProcessExited=text=>{
      if(/wine: Unhandled page fault/.test(text)&&!gameRevealed){launchFault=text;log('[launch-guest-fault]',text);native({launchProgress:launchValue,launchStage:'游戏初始化发生异常，等待诊断结果'});}
      if(disposed||!text.startsWith('[NUKE_PROCESS_EXIT]'))return;
      if(!gameRevealed){
        // Wine forks helper processes with the same command. Only a recorded fault
        // plus termination of the actual guest name is a startup failure.
        const name=text.match(/ name=(.*)$/)?.[1]?.trim().toLowerCase();
        if(launchFault&&!launchFailureReported&&name===exe.toLowerCase()){launchFailureReported=true;native({launchFailure:'游戏程序初始化失败：'+launchFault});flushLog();}
        return;
      }
      if(!text.toLowerCase().includes(exe.toLowerCase()))return;
      window.__FJTX4Exited(Number(text.match(/code=(\d+)/)?.[1])||0);
    };
    const runtime=document.createElement('script');runtime.src=base+'runtime/'+(gameProfile.id==='san11pk'?'boxedwine-san11.js':'boxedwine.js');runtime.onerror=()=>{native({error:'模拟器加载失败'});};document.body.appendChild(runtime);
    setInterval(save,30000);
  }
  window.FJTX4Save=save;
  boot().catch(error=>{status(error.message);window.__NukeReportBootFailure(error.message);log('[boot-error]',String(error),error?.stack);flushLog();});
})();
