// Both game trials use the same instrumentation and skip-video policy.
(() => {
  let admitted=0, requests=0, blocked=0, sampled=false;
  const emit = event => webkit.messageHandlers.launcher.postMessage({probe:event});
  globalThis.nukeDiagnosticJitAdmission = bytes => {
    ++requests;
    if (window.probeBudget && admitted+bytes>window.probeBudget) {
      if (++blocked===1) emit('budget reached at '+admitted+' source bytes');
      return false;
    }
    admitted+=bytes;
    return true;
  };
  // Capture one small module already compiled and instantiated by the game.
  const source=new WeakMap(), Module=WebAssembly.Module, Instance=WebAssembly.Instance;
  WebAssembly.Module=new Proxy(Module,{construct(target,args){
    const module=Reflect.construct(target,args);
    if (!sampled && args[0]?.byteLength<=49152) source.set(module,args[0]);
    return module;
  }});
  WebAssembly.Instance=new Proxy(Instance,{construct(target,args){
    const instance=Reflect.construct(target,args);
    const bytes=source.get(args[0]);
    if (!sampled && bytes && args[1]?.helpers && args[1]?.env?.memory) {
      sampled=true;
      webkit.messageHandlers.launcher.postMessage({sample:btoa(String.fromCharCode(...bytes))});
    }
    return instance;
  }});
  setInterval(()=>emit('JIT submittedBytes='+admitted+' requests='+requests+' denied='+blocked),2000);
})();
