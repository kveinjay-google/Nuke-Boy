const fs=require('node:fs'), assert=require('node:assert/strict'), crypto=require('node:crypto');
async function run(dir) {
 const create=require('./'+dir+'/nuke-wma.js');
 const bytes=fs.readFileSync(dir+'/nuke-wma.wasm');
 const m=await create({wasmBinary:bytes});
 function decode(input) {
  const p=m._malloc(input.length);
  m.HEAPU8.set(input,p);
  const status=m._nuke_decode(p,input.length);
  m._free(p);
  if(status<0)return m.UTF8ToString(m._nuke_error());
  const n=m._nuke_output_bytes(),ptr=m._nuke_output_ptr();
  assert(n>0 && m._nuke_sample_rate()===44100 && m._nuke_channels()===2);
  const hash=crypto.createHash('sha256').update(m.HEAPU8.slice(ptr,ptr+n)).digest('hex');
  m._nuke_free();
  return {n,hash};
 }
 const pcm=decode(fs.readFileSync(process.argv[2]));
 assert(pcm.hash);
 return {pcm,message:decode(Buffer.alloc(1024)),wasm:crypto.createHash('sha256').update(bytes).digest('hex')};
}
(async()=>{
 const base=await run('baseline'),modified=await run('dist');
 console.log(JSON.stringify({base,modified},null,2));
 assert.notEqual(base.wasm,modified.wasm);
 assert.deepEqual(base.pcm,modified.pcm);
 assert.equal(modified.message,'RELINKED '+base.message);
})().catch(e=>{console.error(e);process.exitCode=1});
