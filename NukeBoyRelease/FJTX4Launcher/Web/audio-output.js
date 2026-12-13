/* Buffered output runs on the audio render thread, independently of emulator frames. */
class FJTX4AudioOutput extends AudioWorkletProcessor {
  constructor(options) {
    super();
    this.chunk=options.processorOptions.chunk;
    this.baseTarget=this.chunk*2;this.target=this.baseTarget;
    this.maxTarget=this.chunk*3;this.stableFrames=0;this.droppedFrames=0;
    this.queue=[];this.offset=0;this.frames=0;this.pending=0;this.started=false;
    this.last=[];this.gain=0;this.underruns=0;this.rendered=0;this.report=0;
    this.port.onmessage=({data})=>{
      if(data.channels){this.queue.push(data.channels);this.frames+=data.channels[0].length;this.pending=Math.max(0,this.pending-data.channels[0].length);
        while(this.frames>this.maxTarget&&this.queue.length>1){const old=this.queue.shift();const skipped=old[0].length-this.offset;this.frames-=skipped;this.droppedFrames+=skipped;this.offset=0;this.gain=0;}}
    };
  }
  process(inputs,outputs) {
    const out=outputs[0]; if(!out.length)return true;
    if(!this.started&&this.frames>=this.target/2)this.started=true;
    let missed=false;
    for(let i=0;i<out[0].length;i++){
      const channels=this.started?this.queue[0]:null;
      const ready=!!channels;
      this.gain=Math.min(1,Math.max(0,this.gain+(ready?1:-1)/128));
      for(let c=0;c<out.length;c++){
        const value=ready?channels[Math.min(c,channels.length-1)][this.offset]:(this.last[c]||0);
        out[c][i]=Math.max(-1,Math.min(1,value))*this.gain;
        this.last[c]=value;
      }
      if(ready){this.offset++;this.frames--;if(this.offset>=channels[0].length){this.queue.shift();this.offset=0;}}
      else if(this.started)missed=true;
    }
    if(missed){this.stableFrames=0;this.underruns++;this.started=false;this.target=Math.min(this.maxTarget,this.target+this.chunk);}
    else {this.stableFrames+=out[0].length;if(this.stableFrames>=sampleRate*5){this.target=Math.max(this.baseTarget,this.target-this.chunk);this.stableFrames=0;}}
    const count=Math.floor((this.target-this.frames-this.pending)/this.chunk);
    if(count>0){this.pending+=count*this.chunk;this.port.postMessage({need:count,requestTime:currentTime});}
    this.rendered+=out[0].length;
    if(this.rendered-this.report>=sampleRate*5){this.report=this.rendered;this.port.postMessage({metrics:{underruns:this.underruns,bufferedFrames:this.frames,targetFrames:this.target,bufferedMs:Math.round(this.frames/sampleRate*1000),droppedFrames:this.droppedFrames,renderedFrames:this.rendered}});}
    return true;
  }
}
registerProcessor('fjtx4-buffered-output',FJTX4AudioOutput);
