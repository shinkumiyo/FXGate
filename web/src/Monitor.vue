<script setup lang="ts">
import {ref,computed,watch,onMounted,onBeforeUnmount} from 'vue'
import {english,t} from './language'
import {serverNow,aged,providerNames,series,board,price,busy,offline,tzLabel,localEpoch,localTime,localShort,type Provider} from './rates'
import {Download,ChevronDown} from 'lucide-vue-next'
type Point={Rate:string,Stamp:string,End:string}
type Source={Source:Provider,State:string,Attempts:number,Success:number,MS:number,P95:number,Last:number,LastOK:number,AsOf:string,Values:Point[]}
type Dist={Pair:string,N:number,Median:number,P95:number,Max:number,Last:number,At:number,Alert:number,Review:number,Watch:number}
type Summary={Rounds:number,Start:number,Last:number,Sources:Source[],Stats:Dist[]}
const lang=(cn:string,en:string)=>english.value?en:cn
const log=ref<Summary>(),error=ref(false),sel=ref(1),tab=ref(0),active=ref<Provider>()
const current=computed(()=>log.value?.Stats[sel.value])
const labels:Record<string,[string,string]>={
 skew:['时间不一致','Time mismatch'],ok:['成功','OK'],error:['失败','Failed'],off:['未启用','Off'],partial:['缺项','Partial'],rollback:['旧批次','Older'],pending:['等待','Waiting'],limit:['额度用尽','Quota']
}
const tzNow=computed(()=>tzLabel(new Date()))
function clock(n:number){return localEpoch(n)}
function clockTz(n:number){return tzLabel(n?new Date(n*1000):new Date())}
function pct(x:number){return x.toFixed(4)+'%'}
function level(v:number){return v>.30?'alert':v>.10?'review':v>.05?'watch':'normal'}
function health(s:Source){return labels[s.State]?.[english.value?1:0]||s.State}
async function read(){
 try{
  const r=await fetch('/api/monitor',{cache:'no-store',signal:AbortSignal.timeout(8000)})
  if(!r.ok)throw Error()
  log.value=await r.json();error.value=false
 }catch{error.value=true}
}
const now=ref(serverNow())
let timer=0
onMounted(()=>{void read();timer=window.setInterval(()=>{now.value=serverNow()},1000)})
onBeforeUnmount(()=>clearInterval(timer))
const stop=watch(board,read)
onBeforeUnmount(stop)
const checks=computed(()=>{
 const [a,b]=(current.value?.Pair||'HKD/CNY').split('/')
 const baseline=series(a,b,'ecb')
 return (['fed','bocca','ff','cfets','rba'] as Provider[]).map(key=>{
 const samples=series(a,b,key)
 const byDay=new Map(samples.map(x=>[x.date,x.rate]))
 const match=baseline.find(x=>byDay.has(x.date))
 if(!match)return {key}
 const other=byDay.get(match.date)!
 return {key,date:match.date,v:price(other),ref:price(match.rate),gap:pct(other.div(match.rate).minus(1).abs().times(100).toNumber())}
 })
})
</script>
<template>
<div class="mon">
<p v-if="error">{{lang('报告读取失败，已保留上次结果。','Unable to load. Previous results retained.')}} <button @click="read">{{lang('重试','Retry')}}</button></p>
<template v-if="log">
<div class="rail"><div><b>{{lang('近 7 天','Last 7 days')}}　{{log.Rounds}} / 672</b><span v-if="busy"> · {{lang('采集中','Sampling')}}</span><span v-if="offline"> · {{lang('离线','Offline')}}</span>
<small>{{lang('最近采集','Last run')}}　{{clock(log.Last)}}　{{clockTz(log.Last)}}</small></div>
<a href="/api/monitor.csv" download><Download :size="14"/> CSV</a></div>
<div class="rule"><i :style="{width:Math.min(100,log.Rounds/6.72)+'%'}"></i></div>
<div class="pairlist"><button v-for="(d,i) in log.Stats" :key="d.Pair" :aria-pressed="sel===i" @click="sel=i">{{d.Pair}}</button></div>
<div class="mtabs"><button v-for="(v,i) in [lang('来源状态','Sources'),lang('市场偏差','Market'),lang('同日核对','Daily')]" :key="i" :aria-pressed="tab===i" @click="tab=i">{{v}}</button></div>
<template v-if="tab===0">
<div class="mrow mhead"><span>{{lang('机构','Source')}}</span><span>{{lang('报价','Rate')}}</span><span>{{lang('采集成功率','Fetch success')}}</span><span>{{lang('延迟','Latency')}}</span></div>
<template v-for="s in log.Sources" :key="s.Source">
<button class="mrow" :aria-expanded="active===s.Source" @click="active=active===s.Source?undefined:s.Source">
<span><ChevronDown :size="12"/>{{t(providerNames[s.Source])}}</span>
<span v-if="s.State==='ok'">{{s.Values[sel]?.Rate?Number(s.Values[sel].Rate).toPrecision(6):'—'}}<small>{{localShort(s.Values[sel]?.Stamp||'')}}</small><small v-if="s.Source==='fed'">{{lang('历史参考','Historical')}}</small><small class="err" v-else-if="aged(s.Source,s.Values[sel]?.Stamp,now)">{{lang('较早报价','Older quote')}}</small></span>
<span v-else :class="{err:!['pending','off'].includes(s.State)}">{{health(s)}}</span>
<span>{{s.Attempts?(100*s.Success/s.Attempts).toFixed(s.Success===s.Attempts?0:1)+'%':'—'}}</span>
<span>{{s.Attempts?s.MS+' ms':'—'}}</span>
</button>
<div class="mdetail" v-if="active===s.Source">
{{health(s)}} · {{s.Success}} / {{s.Attempts}} · P95 {{s.Attempts?s.P95+' ms':'—'}}<br>
{{lang('上次成功','Last success')}}　{{clock(s.LastOK)}}　{{clockTz(s.LastOK)}}<br>
{{lang('最近有效报价','Last accepted')}}　{{localTime(s.Values[sel]?.Stamp||'')}}<span v-if="s.Values[sel]?.End!==s.Values[sel]?.Stamp"> — {{localTime(s.Values[sel].End)}}</span>
</div>
</template>
<p>{{lang(`点机构看详情。采集成功率按整批计算。市场估价超过 15 分钟、银行牌价超过 24 小时、日参考价超过 4 天会标为较早报价。报价下方为数据日或报价时间（按浏览器时区 ${tzNow}）。银行为客户卖出原币的估价。`,`Tap a source for details. Success counts accepted batches. Older quotes exceed 15 minutes for markets, 24 hours for banks or 4 days for daily rates. Dates reflect publication day or quote time (browser timezone ${tzNow}). Bank prices use the customer sell direction.`)}}</p>
</template>
<template v-else-if="tab===1">
<h4>Wise / Twelve Data</h4>
<p v-if="!board.TDEnabled">{{lang('未配置 Twelve Data。Wise 继续采集，市场偏差需要第二家同期报价。可在「同日核对」查看免费官方参考价。','Twelve Data is off. Wise collection continues. A second market quote is needed. Daily checks remain available.')}}</p>
<template v-if="current">
<div class="mstats"><div v-for="x in [[lang('可比样本','Matched'),current.N],[lang('中位数','Median'),current.N?pct(current.Median):'—'],['P95',current.N?pct(current.P95):'—'],[lang('最大值','Max'),current.N?pct(current.Max):'—']]" :key="x[0]">{{x[0]}}<strong>{{x[1]}}</strong></div></div>
<p v-if="current.N">{{lang('最近可比','Last match')}}　{{clock(current.At)}}　<b :class="level(current.Last)">{{pct(current.Last)}}</b></p>
<p v-else>{{lang('暂无符合条件的样本。','No matching observations yet.')}}</p>
<div class="bands">
<div>≤ 0.05%　{{lang('正常','Normal')}} <b>{{current.N-current.Watch-current.Review-current.Alert}}</b></div>
<div class="watch">0.05–0.10%　{{lang('关注','Watch')}} <b>{{current.Watch}}</b></div>
<div class="review">0.10–0.30%　{{lang('复核','Review')}} <b>{{current.Review}}</b></div>
<div class="alert">&gt; 0.30%　{{lang('异常','Alert')}} <b>{{current.Alert}}</b></div></div>
</template>
<p>{{lang('以 Twelve Data 为分母，计算绝对相对偏差。两家必须同轮成功，所有报价时间相差不超过 5 分钟，采集时最早报价不超过 15 分钟。分档包含右端点。复核及异常留在导出记录中，下一轮重查。','Absolute difference relative to Twelve Data. Both batches must succeed, quote times must be within 5 minutes and no more than 15 minutes old at collection. Upper limits are inclusive. Alerts are logged and checked again next round.')}}</p>
</template>
<template v-else>
<p>{{lang('按每家与欧洲央行最近的共同数据日核对。同日定价时间仍可能不同，差异仅供参考。美联储 H.10 按周公布。','Latest common day with the ECB per source. Fixing times differ. Fed H.10 is published weekly.')}}</p>
<div class="mrow daily mhead"><span>{{lang('来源 / 日期','Source / day')}}</span><span>{{lang('参考价','Rate')}}</span><span>ECB</span><span>{{lang('差异','Gap')}}</span></div>
<div class="mrow daily" v-for="c in checks" :key="c.key"><span>{{t(providerNames[c.key])}}<small>{{c.date||'—'}}</small></span><span>{{c.v||'—'}}</span><span>{{c.ref||'—'}}</span><span>{{c.gap||'—'}}</span></div>
</template>
</template>
<p v-else-if="!error">{{lang('读取中…','Loading…')}}</p>
</div>
</template>
<style>
dialog.auditDialog{width:min(720px,96vw)}
.mon{font:450 14px/1.4 var(--sans);font-variant-numeric:tabular-nums;color:#252b2e}
.mon .rail{display:flex;align-items:center;justify-content:space-between;margin-top:18px}
.mon .rail b,.mon h4{font:600 18px var(--roman);margin:18px 0 8px}
.mon small{display:block;color:#68665c;font-size:12px}
.mon .rail a,.auditLink{color:#795827;font-weight:600;display:inline-flex;align-items:center;gap:5px;padding:8px}
.mon .rule{height:2px;margin:10px 0 16px;background:#dedad0}
.mon .rule i{display:block;background:#8f6b33;min-width:1px;height:100%}
.pairlist,.mtabs{display:flex;align-items:stretch}
.pairlist{gap:3px}
.pairlist button{flex:1;font-size:14px;background:#f0eee6;min-height:38px;border:1px solid #ddd9cc}
.pairlist button[aria-pressed=true]{background:#262b30;border-color:#262b30;color:#f7eddb}
.mtabs{gap:24px;margin:12px 0;border-bottom:1px solid #dad5ca}
.mtabs button{padding:12px 0;border-bottom:2px solid transparent}
.mtabs button[aria-pressed=true]{color:#735323;font-weight:600;border-color:#97763a}
.mrow{display:grid;grid-template-columns:1.28fr 1.04fr .84fr .8fr;width:100%;text-align:right;align-items:center;padding:6px 2px;min-height:43px;gap:4px;border-bottom:1px solid #e1ded5}
.mrow span:first-child{text-align:left;font-weight:550}
.mrow svg{display:inline;margin-right:4px;vertical-align:middle}
.mrow[aria-expanded=true] svg{transform:rotate(180deg)}
button.mrow:hover,.mdetail,.mrow[aria-expanded=true]{background:#f1eee5}
.mdetail{padding:10px 14px;font-size:13px;line-height:1.75}
.mrow.mhead{color:#716a5d;min-height:28px;font-size:12px}
.mon p{line-height:1.65;color:#68665c;font-size:13px;margin:14px 0}
.mstats{margin:18px 0;display:grid;grid-template-columns:repeat(4,1fr);gap:10px;font-size:13px;color:#68665c}
.mstats strong{font:600 19px var(--roman);color:#252b2e;display:block;margin-top:4px}
.bands div{border-bottom:1px solid #dedacf;padding:10px 0}
.bands b{float:right}
.mon .err,.mon .alert{color:#9a3527}
.mon .watch,.mon .review{color:#896328}
@media(max-width:600px){.mon,.mrow,.mtabs button{font-size:12px}.pairlist button{font-size:clamp(10px,2.85vw,13px);padding:0}.mon small{font-size:10px}.mrow.daily{grid-template-columns:1.2fr 1fr 1fr .85fr;font-size:11px}.mstats{grid-template-columns:1fr 1fr}.mrow span{overflow-wrap:anywhere}.mtabs{gap:18px}.footActions{flex-wrap:wrap}.mon .rail b{font-size:16px}}
</style>
