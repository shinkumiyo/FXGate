import {ref} from 'vue'
import samples from './rail.wav?url'

export const sound=ref(true)
let ctx:AudioContext|undefined
let bus:GainNode
let pending:Promise<void>|undefined
let clips:AudioBuffer[]=[]
let previous=-1
const contacts=new Map<number,number>()

// The sample bank contains twelve 60 ms mechanical impacts.
async function prepare(ac:AudioContext){
 const file=await fetch(samples)
 if(!file.ok)throw new Error('Unable to load rail impacts')
 const source=await ac.decodeAudioData(await file.arrayBuffer())
 const rate=ac.sampleRate,n=Math.round(rate*.060)
 const wave=source.getChannelData(0)
 clips=Array.from({length:12},(_,k)=>{
  const clip=ac.createBuffer(1,Math.ceil(rate*.125),rate)
  const y=clip.getChannelData(0)
  const pitch=1+(k-5.5)*.008
  for(let i=0;i<y.length;i++){
   const t=i/rate
   const mode=(hz:number,duration:number)=>Math.sin(2*Math.PI*hz*pitch*t)*Math.exp(-t/duration)
   const contact=i<n?(wave[n*k+i]||0):0
   const edge=mode(3140,.009)*.066+mode(4710,.006)*.038+mode(2140,.021)*.038
   const caseSound=mode(580,.0105)*.054+mode(1250,.007)*.046
   y[i]=contact*1.25+edge+caseSound
  }
  return clip
 })
}

export function strike(big:boolean,delay:number,last:boolean,row=0){
 if(!sound.value||ctx?.state!=='running'||!clips.length||document.hidden)return
 const ac=ctx,when=ac.currentTime+Math.max(0,delay)
 // Preserve staggered contacts from overlapping rows and avoid a burst
 // of identical in-phase impulses when a line turns in unison.
 const bin=Math.floor(when*65)
 for(const key of contacts.keys())if(key<bin-16)contacts.delete(key)
 const count=contacts.get(bin)||0
 if(count>=2||(!last&&count>0))return
 contacts.set(bin,count+1)
 const node=ac.createBufferSource(),gain=ac.createGain(),pan=ac.createStereoPanner()
 previous=(previous+1+Math.floor(Math.random()*(clips.length-1)))%clips.length
 node.buffer=clips[previous]
 node.playbackRate.value=(big ? .925 : .975)+Math.random()*.092
 gain.gain.value=(big ? .61 : .44)*(last?1.22:.81)*(count?.42:1)*(.84+.24*Math.random())
 pan.pan.value=Math.sin(row*2.2)*.21+Math.random()*.17-.085
 node.connect(gain).connect(pan).connect(bus)
 node.start(when)
}
export const audioError=ref(false)

// Decode ahead of the first gesture. Never queue stale clicks in a suspended context.
async function ready(gesture:boolean){
 if(!sound.value)return
 try{
  if(!ctx){
   ctx=new AudioContext({latencyHint:'interactive'})
   const limit=ctx.createDynamicsCompressor()
   limit.threshold.value=-9
   limit.ratio.value=6
   limit.attack.value=.002
   limit.release.value=.09
   bus=ctx.createGain()
   bus.connect(limit).connect(ctx.destination)
  }
  const decoded=pending??=prepare(ctx)
  const resume=gesture&&ctx.state!=='running'?ctx.resume():Promise.resolve()
  await Promise.all([decoded,resume])
  audioError.value=false
 }catch{
  pending=undefined
  audioError.value=true
 }
}
function unlock(){
 if(sound.value&&(ctx?.state!=='running'||!pending))void ready(true)
}
const gestures=['pointerdown','keydown','touchend','click']
export function initAudio(){
 for(const event of gestures)window.addEventListener(event,unlock,true)
 void ready(false)
}
export async function toggle(){
 sound.value=!sound.value
 if(!sound.value){
  audioError.value=false
  if(ctx)bus.gain.setTargetAtTime(0,ctx.currentTime,.006)
  return
 }
 await ready(true)
 if(!sound.value||!ctx||audioError.value)return
 bus.gain.cancelScheduledValues(ctx.currentTime)
 bus.gain.value=1
 contacts.clear()
 strike(true,0,false)
 strike(false,.074,true)
}
export function dispose(){
 for(const event of gestures)window.removeEventListener(event,unlock,true)
 void ctx?.close()
}
