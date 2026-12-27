<script setup lang="ts">
import {inject,ref,shallowRef,watch,onBeforeUnmount,onMounted} from 'vue'
import {strike} from './mechanics'

const props=defineProps<{
 text:string
 size?:number
 big?:boolean
 money?:boolean
 quiet?:boolean
 row?:number
 wave?:number
}>()
const chars=()=>Array.from(props.text.padStart(props.size||0))
function separator(i:number){
 if(!props.money)return false
 const ch=chars()[i]
 return ch==='.'||ch===','
}
type Tile={c:string,old:string,seq:number,ms:number,lag:number}
const still=(c:string):Tile=>({c,old:c,seq:0,ms:0,lag:0})
const tiles=shallowRef(chars().map(still))
let seq=0,frame=0,timer=0
const reduce=window.matchMedia('(prefers-reduced-motion: reduce)')
const replay=inject('roll-board',ref(0))
function turn(initial:boolean){
 cancelAnimationFrame(frame)
 clearTimeout(timer)
 const target=chars()
 if(reduce.matches||document.hidden||props.quiet){
  tiles.value=target.map(still)
  return
 }
 const prev=tiles.value,big=!!props.big,row=props.row||0
 const start=performance.now()+(initial?(props.wave||0):big?20:64+Math.min(row,9)*31)
 const lanes=target.map((c,i)=>{
  const old=prev[i+prev.length-target.length]?.c??' '
  const drum=/[A-Z]/.test(c)?'ABCDEFGHIJKLMNOPQRSTUVWXYZ':'0123456789'
  const dest=drum.indexOf(c)
  // Keep hero flips slightly wider than 1-2 display frames so 60-144Hz monitors draw every fold smoothly.
  const pitch=big?78:initial?96+(row%3)*3:90
  const ms=pitch+Math.random()*(big?3:6)
  const origin=drum.indexOf(old)
  const offset=origin<0?(i*7+row*3)%drum.length:origin
  const distance=(dest-offset+drum.length)%drum.length
  const sweep=initial&&dest>=0
  const teeth=(i*7+row*3+Math.max(0,dest)*5)%9
  const steps=c===old&&!sweep?0:dest<0?1:big?4+(distance+teeth)%5:
    !sweep?4+distance%6:11+teeth
  const lead=big?i*11:((i*31+row*17)%89)+Math.random()*12
  return {c,steps,ms,drum,dest,offset,begins:start+lead,j:0,t:still(old),settled:steps===0}
 })
 tiles.value=lanes.map(l=>l.t)
 const firstStart=Math.min(...lanes.filter(l=>!l.settled).map(l=>l.begins))
 if(!Number.isFinite(firstStart))return
 function advance(now:number){
  let active=false,changed=false
  for(const l of lanes){
   if(l.settled)continue
   const elapsed=now-l.begins
   const j=Math.floor(elapsed/l.ms)+1
   if(elapsed>=l.ms*l.steps+16||reduce.matches||document.hidden){
    l.settled=true
    l.t=still(l.c)
    changed=true
    continue
   }
   active=true
   if(j<=l.j||j>l.steps)continue
   l.j=j
   const last=j===l.steps
   const p=initial&&!big&&j<=l.steps-3?l.offset+j:l.dest-l.steps+j
   const c=last?l.c:l.drum[(p+l.drum.length)%l.drum.length]
   const lag=Math.min(Math.max(0,elapsed-(j-1)*l.ms),l.ms*.2)
   const ms=last?l.ms+10:l.ms
   l.t={old:l.t.c,c,seq:++seq,ms,lag}
   strike(big,(ms*.79-lag)/1000,last,row)
   changed=true
  }
  if(changed)tiles.value=lanes.map(l=>l.t)
  if(active)frame=requestAnimationFrame(advance)
 }
 const wait=firstStart-performance.now()
 if(wait>16)timer=window.setTimeout(()=>{frame=requestAnimationFrame(advance)},wait-8)
 else frame=requestAnimationFrame(advance)
}
onMounted(()=>turn(true))
watch(()=>[props.text,props.size],()=>turn(false))
watch(replay,()=>turn(true),{flush:'post'})
onBeforeUnmount(()=>{cancelAnimationFrame(frame);clearTimeout(timer)})
</script>
<template>
<span class="flaps" :aria-label="text">
<span class="tile" v-for="(v,i) in tiles" :key="i" aria-hidden="true" :class="{separator:separator(i),still:!v.seq}" :style="{'--half':v.ms/2+'ms','--late':-v.lag+'ms'}">
<i class="up"><b v-if="v.seq">{{v.c}}</b></i>
<i class="down"><b v-if="v.seq">{{v.old}}</b></i>
<b v-if="!v.seq" class="whole">{{v.c}}</b>
<template v-if="v.seq">
<i class="up moving" :key="'u'+v.seq"><b>{{v.old}}</b></i>
<i class="down moving" :key="'d'+v.seq"><b>{{v.c}}</b></i>
</template>
</span>
</span>
</template>
<style>
.flaps{display:flex;gap:var(--gap,2px);font:600 var(--fs,22px)/1 'Barlow Condensed',monospace;font-variant-numeric:tabular-nums;white-space:pre}
.tile{position:relative;flex:1;min-width:0;height:var(--height,1.35em);perspective:230px;contain:layout style;background:#090a0b;border-radius:2px;box-shadow:0 -1px 1px #000,0 1px #ffffff13;transform:translateZ(0)}
.tile.separator{flex:.5}
.tile i{position:absolute;overflow:hidden;left:0;right:0;height:50%;font-style:normal;backface-visibility:hidden}
.tile b{display:flex;align-items:center;justify-content:center;font-weight:inherit;position:absolute;width:100%;height:200%;padding-bottom:.07em;transform:scaleX(var(--stretch,.91));text-shadow:0 1px 1px #0007}
.up{top:0;background:linear-gradient(#2a2b2e,#202125);border-radius:2px 2px 0 0;box-shadow:inset 0 1px #ffffff08;transform-origin:bottom}
.down{bottom:0;background:linear-gradient(#292a2d,#1a1b1e);border-radius:0 0 2px 2px;transform-origin:top}
.down b{bottom:0}
.tile .whole{height:100%;inset:0;z-index:3}
.tile:after{position:absolute;inset:calc(50% - .5px) 0 auto;content:'';height:1px;background:#050508ba;z-index:1;box-shadow:0 1px #ffffff08}
.moving{z-index:2;will-change:transform,opacity;animation:var(--half) cubic-bezier(.45,.03,.78,.42) var(--late) both fold}
.down.moving{animation:var(--half) linear calc(var(--half) + var(--late)) both unfold}
@keyframes fold{from{transform:rotateX(0deg);opacity:1}to{transform:rotateX(-90deg);opacity:.32}}
@keyframes unfold{from{transform:rotateX(90deg);opacity:.4}60%{transform:rotateX(0deg);opacity:1}75%{transform:rotateX(8deg);opacity:1}to{transform:rotateX(0deg);opacity:1}}
@media(prefers-reduced-motion:reduce){.moving{animation-duration:1ms!important;animation-delay:0ms!important}}
</style>
