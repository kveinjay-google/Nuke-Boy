/* NUKE BOY original audio adapter; no ROM data or external requests. */
class FCAudio extends AudioWorkletProcessor {
  constructor(){super();this.l=new Float32Array(16384);this.r=new Float32Array(16384);this.read=0;this.write=0;this.count=0;this.port.onmessage=({data})=>{if(data.reset){this.count=0;this.read=this.write=0;return;}if(this.count+data.left.length>4096){this.read=this.write;this.count=0;}for(let i=0;i<data.left.length;i++){this.l[this.write]=data.left[i];this.r[this.write]=data.right[i];this.write=(this.write+1)&16383;this.count++;}};}
  process(_,outputs){const [left,right]=outputs[0];for(let i=0;i<left.length;i++){if(this.count){left[i]=this.l[this.read];right[i]=this.r[this.read];this.read=(this.read+1)&16383;this.count--;}else{left[i]=right[i]=0;}}return true;}
}
registerProcessor('nuke-fc-audio',FCAudio);
