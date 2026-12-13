/* Original NUKE BOY offline import adapter; decoder FFmpeg LGPL-2.1-or-later. */
(function (scope) {
  'use strict';
  let module;
  const ready = createNukeWmaModule({locateFile: name => new URL(name, document.currentScript?.src || location.href).href}).then(value => { module = value; return true; });
  function decode(base64) {
    if (!module) throw Error('WMA decoder not ready');
    const binary=atob(base64);
    if(binary.length>64*1024*1024)throw Error('WMA input too large');
    const ptr=module._malloc(binary.length);
    if(!ptr)throw Error('WMA input allocation failed');
    try {
      for(let i=0;i<binary.length;i++)module.HEAPU8[ptr+i]=binary.charCodeAt(i);
      const result=module._nuke_decode(ptr,binary.length);
      if(result<0)throw Error(module.UTF8ToString(module._nuke_error())||'WMA decode failed');
      const bytes=module._nuke_output_bytes(),channels=module._nuke_channels(),sampleRate=module._nuke_sample_rate();
      return {bytes,channels,sampleRate,frames:bytes/(channels*2)};
    } finally {module._free(ptr);}
  }
  function chunk(offset,size) {
    const bytes=module._nuke_output_bytes();
    if(!Number.isSafeInteger(offset)||!Number.isSafeInteger(size)||offset<0||size<0||size>524288||offset+size>bytes)throw Error('Invalid WMA PCM chunk');
    const pointer=module._nuke_output_ptr()+offset;
    let text='';
    for(let i=0;i<size;i+=16384)text+=String.fromCharCode.apply(null,module.HEAPU8.subarray(pointer+i,pointer+Math.min(size,i+16384)));
    return btoa(text);
  }
  scope.NukeWmaDecoder={ready,decode,chunk,free:()=>module?._nuke_free()};
})(globalThis);
