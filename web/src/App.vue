<script setup lang="ts">
import {english,t,currency} from './language'
import {ref,provide,computed,onMounted,onBeforeUnmount,nextTick} from 'vue'
import {ArrowRightLeft,ArrowUp,ArrowDown,ArrowUpToLine,ChevronDown,Timer,ChartNoAxesCombined,Volume2,VolumeX,SlidersHorizontal,X,Search,Check,Info,ArrowUpRight,ArrowDownRight,Plus,Minus,RefreshCw,AlertTriangle} from 'lucide-vue-next'
import {sound,toggle,dispose,audioError,initAudio} from './mechanics'
import D from 'decimal.js'
import {busy,offline,due,quoteStatus,serverNow,name,full,fmt,price,series,schedule,board,days,codes,refresh,read,save,failed,provider,activeProviders,providerNames,providerTags,urls,polling,checked,timestamp,localTime,rate,type Provider} from './rates'
import Amount from './Amount.vue'
import Flaps from './Flaps.vue'
import Flag from './Flag.vue'
import Monitor from "./Monitor.vue"
import Trend from './Trend.vue'
const a=ref('HKD'),b=ref('CNY'),quantity=ref(new D(10000))
const pair=computed(()=>series(a.value,b.value))
const point=computed(()=>pair.value[0])
const converted=computed(()=>point.value?quantity.value.times(point.value.rate):new D(0))
// Bump watchlist key so existing browsers adopt the lighter 9-currency default.
const defaults='USD,EUR,JPY,GBP,SGD,AUD,CNY,HKD,CHF'.split(',')
function getWatchlist(){
 const saved=read('watch-v4','-')
 if(saved!=='-')return saved.split(',').filter(Boolean)
 save('watch-v4',defaults.join(','))
 return [...defaults]
}
const prefs=ref(getWatchlist())
const tracked=computed(()=>prefs.value.filter(c=>c!==a.value&&codes.value.includes(c)))
const showEcbDelta=computed(()=>provider.value!=='ecb'&&provider.value!=='ff'&&schedule.value[provider.value].length<2)
const chartA=ref('HKD'),chartB=ref('CNY')
const trendData=computed(()=>{
 const own=series(chartA.value,chartB.value)
 if(own.length>=2)return {points:own,note:''}
 const ecb=series(chartA.value,chartB.value,'ecb')
 if(ecb.length>=2)return {points:ecb,note:t('历史曲线：欧洲央行')}
 const ff=series(chartA.value,chartB.value,'ff')
 if(ff.length>=2)return {points:ff,note:t('历史曲线：Frankfurter')}
 return {points:own,note:''}
})
function pickChartA(code:string){
 if(code===chartB.value)chartB.value=chartA.value
 chartA.value=code
}
function pickChartB(code:string){
 if(code===chartA.value)chartA.value=chartB.value
 chartB.value=code
}
function swapChart(){
 const tmp=chartA.value;chartA.value=chartB.value;chartB.value=tmp
}
function sparkline(aCode:string,cCode:string,hasQuote:boolean,latestChange:D|null,useEcbDelta:boolean){
 if(!hasQuote)return null
 const own=series(aCode,cCode)
 const ecb=own.length<2||useEcbDelta?series(aCode,cCode,'ecb'):[]
 const source=useEcbDelta?ecb:own
 const fallback=useEcbDelta?'ECB':''
 const pts=source.slice(0,21).reverse()
 if(pts.length<2)return null
 const deltas=pts.slice(1).map((p,i)=>({
  date:p.date,
  pct:p.rate.div(pts[i].rate).minus(1).mul(100).toNumber()
 }))
 const maxAbs=Math.max(Math.max(...deltas.map(d=>Math.abs(d.pct))),0.18)
 const n=deltas.length
 const left=2,right=93,step=(right-left)/Math.max(1,n)
 const base=12
 const amp=9.2
 const segs:string[]=[`M0,${base}`]
 let dotX=right,dotY=base
 for(let i=0;i<n;i++){
  const xStart=left+i*step
  const xMid=xStart+step*0.48
  const xEnd=xStart+step*0.9
  const v=deltas[i].pct
  const norm=Math.max(-1,Math.min(1,v/maxAbs))
  const py=+(base-norm*amp).toFixed(2)
  if(i===n-1){
   if(Math.abs(v)<0.004){
    segs.push(`L${xEnd.toFixed(1)},${base}`)
    dotX=+xEnd.toFixed(1);dotY=base
   }else{
    segs.push(`L${(xStart+step*0.18).toFixed(1)},${base}`)
    segs.push(`L${xMid.toFixed(1)},${py}`)
    dotX=+xMid.toFixed(1);dotY=py
   }
  }else if(Math.abs(v)<0.004){
   segs.push(`L${xEnd.toFixed(1)},${base}`)
  }else{
   segs.push(`L${(xStart+step*0.18).toFixed(1)},${base}`)
   segs.push(`L${xMid.toFixed(1)},${py}`)
   segs.push(`L${xEnd.toFixed(1)},${base}`)
  }
 }
 const d=segs.join(' ')
 const dir=!latestChange||latestChange.abs().lt(.005)?'flat':latestChange.gt(0)?'up':'down'
 const lo=pts.reduce((m,p)=>p.rate.lt(m)?p.rate:m,pts[0].rate)
 const hi=pts.reduce((m,p)=>p.rate.gt(m)?p.rate:m,pts[0].rate)
 const lastPct=deltas[deltas.length-1].pct
 return {d,dotX,dotY,dir,lastPct,fallback,from:pts[0].date,to:pts[pts.length-1].date,lo,hi}
}
const list=computed(()=>tracked.value.map(c=>{
 const [p,prev]=series(a.value,c)
 let change:D|null=p&&prev?p.rate.div(prev.rate).minus(1).mul(100):null
 let changeFromEcb=false
 if(p&&!change&&showEcbDelta.value){
  const [ep,eprev]=series(a.value,c,'ecb')
  if(ep&&eprev){
   change=ep.rate.div(eprev.rate).minus(1).mul(100)
   changeFromEcb=true
  }
 }
 return {c,p,change,changeFromEcb,spark:sparkline(a.value,c,!!p,change,changeFromEcb),amount:p?fmt(quantity.value.mul(p.rate)):'—'}
}))
const query=ref(''),modal=ref(''),dialog=ref<HTMLDialogElement>(),search=ref<HTMLInputElement>()
const pickerCodes=computed(()=>{
 const fav=prefs.value.filter(c=>codes.value.includes(c))
 const rest=codes.value.filter(c=>!fav.includes(c))
 return [...fav,...rest]
})
const filtered=computed(()=>{
 const q=query.value.trim().toLowerCase()
 return pickerCodes.value.filter(c=>!q||(c+' '+name(c)+' '+full(c)).toLowerCase().includes(q))
})
const selectedFiltered=computed(()=>filtered.value.filter(c=>prefs.value.includes(c)))
const availableFiltered=computed(()=>filtered.value.filter(c=>!prefs.value.includes(c)))
const managing=computed(()=>modal.value==='编辑自选')
function movePref(c:string, delta:number){
 const idx=prefs.value.indexOf(c)
 const next=idx+delta
 if(idx<0||next<0||next>=prefs.value.length)return
 const copy=[...prefs.value]
 ;[copy[idx],copy[next]]=[copy[next],copy[idx]]
 prefs.value=copy
 save('watch-v4',copy.join(','))
}
function pinPref(c:string){
 if(!prefs.value.includes(c))return
 const copy=[c,...prefs.value.filter(x=>x!==c)]
 prefs.value=copy
 save('watch-v4',copy.join(','))
}
function resetWatchlist(){
 prefs.value=[...defaults]
 save('watch-v4',defaults.join(','))
}
async function show(s:string){
 if(s==='汇率走势'){chartA.value=a.value;chartB.value=b.value}
 modal.value=s;query.value=''
 await nextTick()
 dialog.value?.showModal()
 if(s!=='汇率走势')search.value?.focus()
}
function choose(c:string){
 if(managing.value){
  prefs.value=prefs.value.includes(c)?prefs.value.filter(x=>x!==c):[...prefs.value,c]
  save('watch-v4',prefs.value.join(','))
  return
 }
 undo=undefined
 if(modal.value==='选择原币'){
  if(b.value===c)b.value=a.value
  a.value=c
 }else selectTarget(c)
 dialog.value?.close()
}
// Treat an immediate second swap as undo, even with bank bid/ask spreads.
let undo:{a:string,b:string,amount:D}|undefined
function setAmount(value:D){undo=undefined;quantity.value=value}
function selectTarget(c:string){if(c===a.value){swap();return} undo=undefined;b.value=c}
function swap(){
 if(!point.value)return
 const prev={a:a.value,b:b.value,amount:quantity.value}
 const restore=undo&&undo.a===b.value&&undo.b===a.value
 const next=restore?undo!.amount:converted.value
 undo=restore?undefined:prev
 a.value=prev.b;b.value=prev.a;quantity.value=next
}
const sourceDesc:Record<Provider,string>={
 ecb:'欧元基准 · 欧洲央行官方日参考价（附 90 天历史）',
 cfets:'人民币基准 · 中国外汇交易中心官方中间价（工作日 9:15）',
 fed:'美元基准 · 每周公布的历史参考价',
 bocca:'加元基准 · 加拿大央行 Valet 官方日均汇率（附 90 天历史）',
 rba:'澳元基准 · 澳洲联储官方指示汇率',
 ff:'美元基准 · 多家央行日参考价',
 wise:'美元基准 · Wise 交叉估价',
 td:'美元基准 · 盘中参考价，每 15 分钟检查',
 boc:'在岸人民币 · 中国银行现汇买卖价（含 MOP）',
 cmb:'在岸人民币 · 招商银行现汇买卖价',
 bochk:'港币 · 中银香港电汇买卖价',
 hsbchk:'港币 · 汇丰香港电汇买卖价'
}
const sources=computed(()=>activeProviders.value.map(key=>{
 const p=rate(a.value,b.value,key)
 return {key,p,title:t(providerNames[key]),tag:t(providerTags[key]),desc:t(sourceDesc[key]),sync:checked(key)}
}).sort((a,b)=>Number(!!b.p)-Number(!!a.p)))
const chosen=computed(()=>sources.value.find(s=>s.key===provider.value)||sources.value[0])
const isBank=computed(()=>['boc','cmb','bochk','hsbchk'].includes(provider.value))
const isThirdParty=computed(()=>provider.value==='wise'||provider.value==='td')
const thirdPartyNotice=computed(()=>provider.value==='wise'
 ?t('Wise 交叉估价，未扣汇款费。实际到账请以汇款报价为准。')
 :provider.value==='td'
 ?t('市场估价由 Twelve Data 提供，成交价以机构确认为准。')
 :'')
function chooseSource(key:Provider,close=true){
 undo=undefined
 provider.value=key
 save('provider-v4',key)
 if(close&&dialog.value?.open)dialog.value.close()
}
const clock=ref(Date.now())
const pollNote=ref('')
let noteTimer=0
const remaining=computed(()=>{
 if(offline.value)return t('离线')
 if(busy.value)return t('采集中')
 const delta=Math.max(0,Math.ceil((due.value-clock.value)/1000))
 return Math.floor(delta/60)+':'+String(delta%60).padStart(2,'0')
})
const localClock=computed(()=>{
 const d=new Date(clock.value)
 const pad=(n:number)=>String(n).padStart(2,'0')
 return `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`
})
const localClockTitle=computed(()=>{
 const d=new Date(clock.value)
 const pad=(n:number)=>String(n).padStart(2,'0')
 const off=-d.getTimezoneOffset()
 const tz=`UTC${off>=0?'+':'-'}${Math.floor(Math.abs(off)/60)}${Math.abs(off)%60?':'+pad(Math.abs(off)%60):''}`
 return `${t('系统时间')} · ${d.getFullYear()}-${pad(d.getMonth()+1)}-${pad(d.getDate())} ${localClock.value} ${tz}`
})
async function runPoll(){
 const prev=point.value&&timestamp(provider.value,point.value.date,a.value,b.value)
 await refresh(true)
 pollNote.value=failed.value||offline.value||busy.value?'':point.value&&prev!==timestamp(provider.value,point.value.date,a.value,b.value)?t('已同步'):t('缓存未变')
 clearTimeout(noteTimer)
 noteTimer=window.setTimeout(()=>{pollNote.value=''},4000)
}
function jumpTrend(){
 show('汇率走势')
}
function statusFor(key:Provider,date:string){
 clock.value
 return quoteStatus(key,date,a.value,b.value,serverNow())
}
const status=computed(()=>point.value?statusFor(provider.value,point.value.date):'')
function tick(){
 clock.value=Date.now()
 if(!document.hidden&&clock.value>=due.value&&!polling.value){
  due.value=clock.value+5000
  void runPoll()
 }
}
let poll:number
const replay=ref(0)
provide('roll-board',replay)
// The board starts near its centre, then the lower
// bank engages, followed by the upper bank. Keep daily input responsive.
function wave(i:number){
 const n=list.value.length
 const pivot=Math.floor(n*.38)
 const bank=i<pivot?1390:i<=pivot+Math.floor(n*.16)?0:960
 return Math.round((bank+Math.min(i,12)*42)*(replay.value?1:.38))
}
onMounted(()=>{initAudio();void refresh();poll=window.setInterval(tick,1000);document.addEventListener('visibilitychange',tick)})
onBeforeUnmount(()=>{clearInterval(poll);clearTimeout(noteTimer);document.removeEventListener('visibilitychange',tick);dispose()})
</script>
<template>
<main class="shell">
<div class="note" v-if="failed">{{t('数据服务暂时不可用，')}}{{t(days.length?'显示上次读取的汇率。':'请检查本机服务。')}} <button @click="refresh(true)"><RefreshCw :size="14"/>{{t('重试')}}</button></div>
<template v-if="days.length">
<section class="board jp">
<div class="amounts">
<Amount :code="a" :value="quantity" label="持有金额" @select="show('选择原币')" @input="setAmount(new D($event))"/>
<button class="swap" :disabled="!point" :title="t('互换币种')" :aria-label="t('互换币种')" @click="swap"><ArrowRightLeft :size="22" stroke-width="1.75"/></button>
<Amount class="output" :code="b" :value="converted" :unavailable="!point" label="换算金额" @select="show('选择目标币')" @input="if(point)setAmount(new D($event).div(point.rate));"/>
</div>
<div class="line">
<button class="feed" @click="show('数据来源')" :title="t('切换汇率来源')">{{chosen.title}}<ChevronDown :size="14"/></button>
<template v-if="point"><strong>1 {{a}} = {{price(point.rate)}} {{b}}</strong>
<span class="stamp" :class="{aged:status&&status!=='历史参考'}">{{status?t(status)+' · ':''}}{{timestamp(provider,point.date,a,b)}}</span></template>
<button v-else class="missing" @click="show('数据来源')">{{t('此来源暂无报价，切换来源')}}</button>
<div class="tools">
<span class="sysClock" :title="localClockTitle">{{localClock}}</span>
<button class="interval" @click="show('检查间隔')" :aria-label="t('检查间隔')" :title="t('下次检查')"><Timer :size="15"/>{{polling?'···':pollNote||remaining}}</button>
<button v-if="point" @click="jumpTrend"><ChartNoAxesCombined :size="16"/>{{t('走势')}}</button>
<button @click="replay++"><RefreshCw :size="14"/>{{t('翻牌')}}</button>
<button @click="show('编辑自选')"><SlidersHorizontal :size="15"/>{{t('编辑自选')}}</button>
<button class="audio" :aria-pressed="sound" @click="toggle" :aria-label="t(sound?'关闭翻牌音效':'开启翻牌音效')" :title="t(sound?'关闭翻牌音效':'开启翻牌音效')"><Volume2 v-if="sound" :size="18"/><VolumeX v-else :size="18"/></button>
<button class="langToggle" @click="english=!english" :aria-label="english?'切换到中文':'Switch to English'">{{english?'简中':'EN'}}</button></div></div>
<p class="context warn" v-if="isThirdParty" role="alert"><AlertTriangle :size="14"/><span>{{thirdPartyNotice}}</span></p>
<p class="context" v-else-if="isBank">{{chosen.desc}} · {{t('按客户卖出原币、买入目标币折算。')}}{{t('未计汇款费')}}</p>
<p v-if="audioError" class="muted" role="alert">{{t('无法加载机械音效，请重试。')}}</p>
<div class="gridrow headings">
<span>{{t("币种")}}</span><span>{{t(isBank?'银行汇率':'参考汇率')}}</span><span>{{t("换算金额")}}</span><span class="sparkHead">{{t("走势")}}<em v-if="showEcbDelta" class="ecbTag">ECB</em></span><span class="deltaHead">{{t(showEcbDelta?'日涨跌':'涨跌')}}<em v-if="showEcbDelta" class="ecbTag">ECB</em></span>
</div>
<button class="gridrow row" :aria-pressed="v.c===b" :aria-label="v.p?v.c+' '+currency(v.c)+' '+price(v.p.rate):v.c+' '+currency(v.c)+' '+t('暂无同日汇率')" v-for="(v,i) in list" :key="v.c" :title="v.p?currency(v.c)+' · '+v.p.date+' · '+t('设为目标币种'):t('暂无同日汇率')" @click="selectTarget(v.c);if(!v.p)show('数据来源');">
<span class="ticker"><Flag :code="v.c"/><Flaps :row="i" :wave="wave(i)" :text="v.c"/></span>
<Flaps :row="i" :wave="wave(i)" class="price" :text="v.p?price(v.p.rate):'-'" :size="10" :style="{'--n':Math.max(10,v.p?price(v.p.rate).length:0)}"/>
<Flaps :row="i" :wave="wave(i)" class="sum" money :text="v.amount" :size="14" :style="{'--n':Math.max(14,v.amount.length)}"/>
<span class="sparkCell" :class="v.spark?'hb-'+v.spark.dir:'hb-empty'" :title="v.spark?(v.spark.from+' → '+v.spark.to+' · '+(v.spark.lastPct>0?'+':'')+v.spark.lastPct.toFixed(2)+'% · '+price(v.spark.lo)+'–'+price(v.spark.hi)+(v.spark.fallback?' · '+v.spark.fallback:'')):t(v.p?'该币对在此区间的历史数据不足':'暂无同日汇率')" @click.stop="selectTarget(v.c);show('汇率走势')">
<span v-if="v.spark" class="hbWrap" :class="'hb-'+v.spark.dir" :style="{'--delay':(i*0.24).toFixed(2)+'s'}" aria-hidden="true">
<svg class="hbSvg" viewBox="0 0 100 24" preserveAspectRatio="none">
<defs>
<linearGradient :id="'hb-'+v.c" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="100" y2="0">
<stop offset="0%" stop-color="#d8d2c5" stop-opacity="0.14"/>
<stop offset="62%" stop-color="#d8d2c5" stop-opacity="0.52"/>
<stop offset="86%" :stop-color="v.spark.dir==='up'?'#6ec295':v.spark.dir==='down'?'#df8176':'#e6c586'" stop-opacity="0.86"/>
<stop offset="100%" :stop-color="v.spark.dir==='up'?'#6ec295':v.spark.dir==='down'?'#df8176':'#e6c586'" stop-opacity="1"/>
</linearGradient>
</defs>
<line x1="0" y1="12" x2="100" y2="12" stroke="#ffffff17" stroke-width="0.9" vector-effect="non-scaling-stroke"/>
<path :d="v.spark.d" fill="none" :stroke="`url(#hb-${v.c})`" stroke-width="1.25" vector-effect="non-scaling-stroke" stroke-linejoin="round" stroke-linecap="round"/>
</svg>
<svg class="hbSvgGlow" viewBox="0 0 100 24" preserveAspectRatio="none">
<path :d="v.spark.d" fill="none" :stroke="v.spark.dir==='up'?'#96e5ba':v.spark.dir==='down'?'#f3a49a':'#f4dca6'" stroke-width="1.9" vector-effect="non-scaling-stroke" stroke-linejoin="round" stroke-linecap="round"/>
</svg>
<i class="hbDot" :class="v.spark.dir" :style="{left:v.spark.dotX+'%',top:(v.spark.dotY/24*100).toFixed(1)+'%'}"></i>
</span>
<span v-else class="sparkNone">—</span>
</span>
<span class="delta" :title="v.changeFromEcb?t('当前来源首日暂无前值，涨跌暂取欧洲央行上一工作日'):(!v.change&&v.p?t('本机累计两个日期后显示涨跌'):undefined)" :class="!v.change||v.change.abs().lt(.005)?'flat':v.change.gt(0)?'gain':'loss'">
<template v-if="v.change&&v.change.abs().gte(.005)"><ArrowUpRight v-if="v.change.gt(0)" :size="16"/><ArrowDownRight v-else :size="16"/></template>
{{v.change?v.change.abs().toFixed(2)+'%':'—'}}</span>
</button>
<button v-if="!list.length" class="empty" @click="show('编辑自选')"><Plus :size="16"/> {{t('添加自选币种')}}</button>
</section>
<footer>
<span>{{chosen.title}} · {{provider==='fed'?t('按周公布，仅作历史核验'):provider==='wise'||provider==='td'?t('按汇率折算，未计汇款费。'):isBank?t('银行牌价仅供参考'):t('每日参考汇率，成交以机构确认为准。')}}</span>
<div class="footActions">
<button @click="show('数据质量')"><ChartNoAxesCombined :size="14"/>{{t('数据质量')}}</button>
<button @click="show('数据来源')"><Info :size="14"/>{{t('数据来源')}}</button>
</div>
</footer>
</template>
<p v-else-if="!failed" class="empty">{{t('正在读取汇率…')}}</p>
</main>
<dialog :class="{wide:modal==='汇率走势'||modal==='数据质量',auditDialog:modal==='数据质量',sourceDialog:modal==='数据来源'}" ref="dialog" @click.self="dialog?.close()">
<div class="inside">
<div class="paneltitle"><h2>{{t(modal)}}</h2><button class="close" :aria-label="t('关闭')" @click="dialog?.close()"><X :size="21"/></button></div>
<Monitor v-if="modal==='数据质量'"/>
<template v-else-if="modal==='汇率走势'"><p class="muted">{{chartA}} / {{chartB}} · {{trendData.note||chosen.title}}</p><Trend :points="trendData.points" :a="chartA" :b="chartB" :codes="pickerCodes" @update:a="pickChartA" @update:b="pickChartB" @swap="swapChart"/></template>
<template v-else-if="modal==='数据来源'">
<p class="muted">{{t('选择当前牌面的汇率')}} · {{a}} / {{b}}　<button class="auditLink" @click="modal='数据质量'">{{t('数据质量')}} ↗</button></p>
<div class="sourcelist" v-for="s in sources" :key="s.key">
<button @click="chooseSource(s.key)" :disabled="!s.p" :aria-pressed="provider===s.key" :class="{na:!s.p}">
<span><b>{{s.title}}</b> <em class="badge" :class="{thirdParty:s.key==='wise'||s.key==='td'}">{{s.tag}}</em> <Check v-if="s.key===provider" :size="15"/><small>{{s.desc}}</small><small v-if="s.key==='wise'||s.key==='td'" class="sourceWarn">{{t('非央行官方汇率，请以实际成交为准。')}}</small></span>
<span>{{s.p?price(s.p.rate):'—'}}<small><template v-if="s.p"><b v-if="statusFor(s.key,s.p.date)">{{t(statusFor(s.key,s.p.date))}} · </b>{{timestamp(s.key,s.p.date,a,b)}}</template><template v-else>{{t('暂无同日汇率')}}</template></small></span>
</button>
<div><small>{{s.sync?t('上次成功同步')+' '+localTime(s.sync):t('内置快照，等待首次同步')}}</small><a :href="urls[s.key]" target="_blank" rel="noopener">{{t('原始来源')}} ↗</a></div>
</div>
<p class="muted">{{t('银行牌价按买卖方向折算，未计汇款费。日参考价和市场估价请分开查看。')}}</p>
</template>
<template v-else-if="modal==='检查间隔'">
<p class="muted">{{t('下次检查')}} · {{remaining}}（{{t('已锁定 15 分钟')}}）</p>
<p class="muted">{{t('服务端每 15 分钟采集一次，关闭页面后继续。美联储周报每 12 小时检查一次。')}}</p>
<p class="muted" v-if="board.TDEnabled">Twelve Data · {{board.TDUsed}} / {{board.TDCap}} credits</p>
<button class="primary" @click="modal='数据质量'">{{t('数据质量')}} ↗</button>
</template>
<template v-else>
<label class="search"><Search :size="18"/><input ref="search" :placeholder="t('搜索币种代码或名称')" v-model="query" @keydown.enter="if(filtered.length)choose(filtered[0]);"></label>
<template v-if="managing">
<div class="watchMeta">
<p class="muted">{{t('点选添加或移除，原币自动隐藏。已选')}} {{prefs.length}}</p>
<button type="button" class="auditLink" @click="resetWatchlist">{{t('恢复默认')}}</button>
</div>
<div class="options">
<template v-if="selectedFiltered.length">
<div class="optHead">{{t('已选顺序')}}</div>
<div class="prefRow" v-for="c in selectedFiltered" :key="'s-'+c">
<span class="prefInfo"><Flag :code="c"/><b>{{c}}</b> <span>{{currency(c)}}</span></span>
<span class="prefActs">
<template v-if="!query.trim()">
<button type="button" :disabled="prefs.indexOf(c)===0" :title="t('置顶')" :aria-label="c+' '+t('置顶')" @click="pinPref(c)"><ArrowUpToLine :size="15"/></button>
<button type="button" :disabled="prefs.indexOf(c)===0" :title="t('上移')" :aria-label="c+' '+t('上移')" @click="movePref(c,-1)"><ArrowUp :size="15"/></button>
<button type="button" :disabled="prefs.indexOf(c)===prefs.length-1" :title="t('下移')" :aria-label="c+' '+t('下移')" @click="movePref(c,1)"><ArrowDown :size="15"/></button>
</template>
<button type="button" class="prefDel" :title="t('移除')" :aria-label="c+' '+t('移除')" @click="choose(c)"><Minus :size="16"/></button>
</span>
</div>
</template>
<template v-if="availableFiltered.length">
<div class="optHead">{{t('可添加')}}</div>
<button type="button" v-for="c in availableFiltered" :key="'a-'+c" @click="choose(c)">
<Flag :code="c"/><b>{{c}}</b> {{currency(c)}}
<Plus :size="17"/>
</button>
</template>
<p v-if="!filtered.length">{{t('没有匹配的币种')}}</p>
</div>
<button class="primary" @click="dialog?.close()">{{t('完成')}}</button>
</template>
<template v-else>
<div class="options"><button v-for="c in filtered" :key="c" @click="choose(c)">
<Flag :code="c"/><b>{{c}}</b> {{currency(c)}}
<Check v-if="(modal==='选择原币'?a:b)===c" :size="18"/>
</button><p v-if="!filtered.length">{{t('没有匹配的币种')}}</p></div>
</template>
</template>
</div>
</dialog>
</template>
