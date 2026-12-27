<script setup lang="ts">
import {currency,t} from './language'
import {computed,ref,watch} from 'vue'
import {ArrowRightLeft,ChevronDown} from 'lucide-vue-next'
import D from 'decimal.js'
import {price} from './rates'
import Flag from './Flag.vue'
const props=defineProps<{points:{date:string,rate:D}[],a:string,b:string,codes?:string[],note?:string}>()
const emit=defineEmits<{'update:a':[string],'update:b':[string],'swap':[]}>()
const period=ref(30),hover=ref(-1)
const data=computed(()=>{
 if(!props.points.length)return []
 const cutoff=Date.parse(props.points[0].date)-(period.value-1)*86400000
 return props.points.filter(p=>Date.parse(p.date)>=cutoff).reverse()
})
watch(data,()=>hover.value=-1)
const plot=computed(()=>{
 const values=data.value.map(p=>p.rate.toNumber())
 const rawLow=Math.min(...values),rawHigh=Math.max(...values)
 const pad=(rawHigh-rawLow)*0.18||rawHigh*0.004
 const min=rawLow-pad,max=rawHigh+pad
 const range=max-min||1
 const days=data.value.map(p=>Date.parse(p.date))
 const span=days[days.length-1]-days[0]||1
 const coords=values.map((v,i)=>[(days[i]-days[0])/span*580,180-(v-min)/range*156])
 const levels=[max,(min+max)/2,min].map(v=>new D(v).toSignificantDigits(4).toString())
 const change=(values[values.length-1]/values[0]-1)*100
 const last=coords[coords.length-1]
 return {coords,path:coords.map(p=>`${p[0].toFixed(1)},${p[1].toFixed(1)}`).join(' '),rawHigh,rawLow,levels,change,firstDate:data.value[0].date.slice(5),lastDate:data.value[data.value.length-1].date.slice(5),last}
})
function move(e:PointerEvent){
 const r=(e.currentTarget as HTMLElement).getBoundingClientRect()
 const x=(e.clientX-r.left)/r.width*580
 hover.value=plot.value.coords.reduce((i,p,j,all)=>Math.abs(p[0]-x)<Math.abs(all[i][0]-x)?j:i,0)
}
const index=computed(()=>hover.value<0?data.value.length-1:hover.value)
const current=computed(()=>data.value[index.value])
const dotPos=computed(()=>{
 const pt=plot.value.coords[index.value]
 if(!pt)return {left:'100%',top:'50%'}
 return {left:(pt[0]/580*100).toFixed(2)+'%',top:(pt[1]/200*100).toFixed(2)+'%'}
})
</script>
<template>
<div class="wPairBar" v-if="codes&&codes.length">
<label class="wSelectWrap" :aria-label="t('选择原币')">
<Flag :code="a"/>
<span class="wCode">{{a}}</span>
<ChevronDown :size="14" class="wChev"/>
<select :value="a" @change="emit('update:a',($event.target as HTMLSelectElement).value)">
<option v-for="c in codes" :key="c" :value="c">{{c}} · {{currency(c)}}</option>
</select>
</label>
<button type="button" class="wSwap" :title="t('互换币种')" :aria-label="t('互换币种')" @click="emit('swap')"><ArrowRightLeft :size="15"/></button>
<label class="wSelectWrap" :aria-label="t('选择目标币')">
<Flag :code="b"/>
<span class="wCode">{{b}}</span>
<ChevronDown :size="14" class="wChev"/>
<select :value="b" @change="emit('update:b',($event.target as HTMLSelectElement).value)">
<option v-for="c in codes" :key="c" :value="c">{{c}} · {{currency(c)}}</option>
</select>
</label>
</div>
<div class="wChartBox">
<div class="wChartHead">
<div>
<strong v-if="current" class="wHeadline">1 {{a}} = {{price(current.rate)}} {{b}}</strong>
<span v-if="current" class="wDate">{{current.date}}<template v-if="note"> · {{note}}</template></span>
</div>
<div class="wPeriods">
<button v-for="n in [7,30,90]" :key="n" @click="period=n" :class="{chosen:n===period}">{{n}} {{t('天')}}</button>
</div>
</div>
<template v-if="data.length>1&&current">
<div class="wPlotRow">
<div class="wSvgWrap" @pointermove="move" @pointerdown="move" @pointerleave="hover=-1">
<svg viewBox="0 0 580 200" preserveAspectRatio="none" role="img" :aria-label="t('参考汇率历史走势图')">
<path d="M0 24 H580 M0 102 H580 M0 180 H580" stroke="#dad6cc" stroke-width="1" vector-effect="non-scaling-stroke"/>
<path d="M580 24 V180" stroke="#dad6cc" stroke-width="1" vector-effect="non-scaling-stroke"/>
<path v-if="hover>=0&&plot.coords[index]" :d="'M'+plot.coords[index][0]+' 24 V180'" stroke="#9e824c" stroke-width="1" stroke-dasharray="3 3" vector-effect="non-scaling-stroke"/>
<polyline :points="plot.path" fill="none" stroke="#1f2428" stroke-width="2.2" vector-effect="non-scaling-stroke" stroke-linejoin="round" stroke-linecap="round"/>
</svg>
<span class="wDot" :class="{active:hover>=0}" :style="dotPos" aria-hidden="true"></span>
</div>
<div class="wYAxis">
<span v-for="(v,i) in plot.levels" :key="i">{{v}}</span>
</div>
</div>
<div class="wXAxis">
<span>{{plot.firstDate}}</span>
<span>{{plot.lastDate}}</span>
</div>
</template>
<p v-else class="wEmpty">{{t('该币对在此区间的历史数据不足')}}</p>
</div>
<div class="wStats" v-if="data.length>1&&current">
<span>{{t('区间低点')}} <b>{{plot.rawLow.toPrecision(6)}}</b></span>
<span>{{t('区间高点')}} <b>{{plot.rawHigh.toPrecision(6)}}</b></span>
<span>{{t('区间变动')}} <b :class="plot.change>0?'wUp':plot.change<0?'wDown':''">{{plot.change>0?'+':''}}{{plot.change.toFixed(3)}}%</b></span>
</div>
</template>
<style>
.wPairBar{display:flex;align-items:center;gap:10px;margin-top:14px}
.wSelectWrap{
 position:relative;flex:1;min-width:0;display:flex;align-items:center;gap:9px;
 padding:8px 12px;border-radius:8px;background:#f7f6f0;border:1px solid #d6d2c8;
 cursor:pointer;transition:border-color .15s,background-color .15s;
}
.wSelectWrap:hover,.wSelectWrap:focus-within{border-color:#a48558;background:#f2efe6}
.wSelectWrap .flag{width:22px;height:16px;flex-shrink:0;box-shadow:0 0 0 1px #00000018}
.wCode{font:600 15px/1 var(--roman);color:#1d2124;letter-spacing:.04em}
.wChev{margin-left:auto;color:#6a6962;flex-shrink:0}
.wSelectWrap select{
 position:absolute;inset:0;width:100%;height:100%;opacity:0;cursor:pointer;
 font:400 14px var(--sans);color:#1d2124;background:#fcfbf7;
}
.wSwap{
 width:34px;height:34px;flex:none;border-radius:50%;
 border:1px solid #d6d2c8;background:#f3f0e8;color:#34393b;
}
.wSwap:hover{background:#e7e2d5;border-color:#b59457;color:#1d2124}
.wChartBox{
 margin-top:12px;padding:18px 20px 14px;
 border-radius:14px;background:#efede7;
}
.wChartHead{display:flex;align-items:flex-start;justify-content:space-between;gap:12px;flex-wrap:wrap;margin-bottom:14px}
.wHeadline{display:block;font:600 18px/1.25 var(--roman);color:#1d2124;letter-spacing:.01em}
.wDate{display:block;margin-top:3px;font:400 12px/1.3 var(--sans);color:#6a6962}
.wPeriods{display:inline-flex;background:#e3e0d7;border-radius:999px;padding:2px;gap:2px}
.wPeriods button{padding:4px 11px;border-radius:999px;font:500 12px var(--sans);color:#54534d}
.wPeriods button.chosen{background:#1f2428;color:#f5f1e7}
.wPlotRow{display:flex;align-items:stretch;gap:12px}
.wSvgWrap{position:relative;flex:1;min-width:0;height:184px;cursor:crosshair;touch-action:pan-y}
.wSvgWrap svg{width:100%;height:100%;display:block;overflow:visible}
.wDot{
 position:absolute;width:11px;height:11px;border-radius:50%;
 background:#1f2428;transform:translate(-50%,-50%);
 pointer-events:none;box-shadow:0 0 0 2px #efede7;
}
.wDot.active{background:#805e2c;box-shadow:0 0 0 3px #efede7,0 0 0 5px #805e2c44}
.wYAxis{
 display:flex;flex-direction:column;justify-content:space-between;
 width:56px;flex:none;padding:15px 0 11px;
 font:500 12px/1 var(--sans);color:#57564f;text-align:right;font-variant-numeric:tabular-nums;
}
.wXAxis{
 display:flex;justify-content:space-between;
 margin:6px 68px 0 0;font:400 11.5px var(--sans);color:#737169;font-variant-numeric:tabular-nums;
}
.wStats{
 display:flex;gap:18px;flex-wrap:wrap;
 margin:12px 2px 0;font:400 12.5px var(--sans);color:var(--muted);
}
.wStats b{font:600 13.5px var(--roman);color:#202426;margin-left:4px}
.wStats .wUp{color:#2f6f4e}
.wStats .wDown{color:#a1352b}
.wEmpty{display:flex;align-items:center;justify-content:center;height:150px;color:#737169;font-size:13px;margin:0}
@media(max-width:680px){
 .wChartBox{padding:14px 12px 12px;border-radius:12px}
 .wHeadline{font-size:16px}
 .wSvgWrap{height:156px}
 .wYAxis{width:46px;font-size:11px;padding:12px 0 9px}
 .wXAxis{margin-right:58px}
}
</style>
