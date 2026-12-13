// Loaded only by the native diagnostic runner.
async function runActiveProbe(stage, sample) {
  const mark = label => webkit.messageHandlers.probeStep.postMessage(label);
  if (stage === 'WebGL') {
    await mark('create-webgl2');
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = 8;
    const gl = canvas.getContext('webgl2', { preserveDrawingBuffer: true });
    if (!gl) throw Error('WebGL2 unavailable');
    function shader(type, source) {
      const sh = gl.createShader(type);
      gl.shaderSource(sh, source); gl.compileShader(sh);
      if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(sh));
      return sh;
    }
    await mark('compile-link');
    const p = gl.createProgram();
    gl.attachShader(p, shader(gl.VERTEX_SHADER, '#version 300 es\nvoid main(){gl_Position=vec4(0,0,0,1);gl_PointSize=4.;}'));
    gl.attachShader(p, shader(gl.FRAGMENT_SHADER, '#version 300 es\nprecision mediump float;out vec4 c;void main(){c=vec4(0,1,0,1);}'));
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(p));
    await mark('draw-readback');
    gl.useProgram(p); gl.drawArrays(gl.POINTS,0,1);
    const rgba = new Uint8Array(4);
    gl.readPixels(4,4,1,1,gl.RGBA,gl.UNSIGNED_BYTE,rgba);
    if (gl.getError() || rgba.join(',') !== '0,255,0,255') throw Error('pixel '+rgba);
    return 'pixel '+rgba;
  }
  if (stage === 'WASM') {
    await mark('allocate-512MiB');
    const memory = new WebAssembly.Memory({initial:8192,maximum:11280});
    new Uint8Array(memory.buffer)[0]=73;
    await mark('grow-705MiB');
    const oldPages=memory.grow(3088), bytes=new Uint8Array(memory.buffer);
    bytes[bytes.length-1]=19;
    if (oldPages!==8192 || bytes[0]!==73 || bytes.at(-1)!==19) throw Error('growth verification failed');
    return 'linear memory bytes '+bytes.length;
  }
  if (stage === 'JIT replay') {
    await mark('compile-sampled-module');
    const bytes=Uint8Array.from(atob(sample), c=>c.charCodeAt(0));
    const module=new WebAssembly.Module(bytes);
    await mark('instantiate-sampled-module');
    const imports={helpers:{},env:{memory:new WebAssembly.Memory({initial:8192,maximum:49152})}};
    for(const i of WebAssembly.Module.imports(module)) {
      if(i.module==='helpers' && i.kind==='function') imports.helpers[i.name]=()=>{};
    }
    const instance=new WebAssembly.Instance(module,imports);
    return 'compiled+instantiated '+bytes.length+' bytes, exports '+Object.keys(instance.exports).length;
  }
  throw Error('unexpected probe');
}
