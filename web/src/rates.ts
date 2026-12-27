import D from 'decimal.js'
import {computed,ref,shallowRef} from 'vue'
type TT=Record<string,[string,string]>
type Daily=Record<string,Record<string,string>>
export type Board={
 States:Partial<Record<Provider,string>>
 BanksOff:boolean
 Daily:Daily
 ECB:Daily
 Wise:Record<string,string>
 WiseAsOf:string
 WiseChecked:string
 WiseHistory:Daily
 Fed:Daily
 FedChecked:string
 Clocks:Record<string,Record<string,string>>
 BoCCA:Daily
 BoCCAChecked:string
 RBA:Record<string,string>
 RBAAsOf:string
 RBAChecked:string
 RBAHistory:Daily
 TD:Record<string,string>
 TDAsOf:string
 TDChecked:string
 TDHistory:Daily
 TDEnabled:boolean
 TDUsed:number
 TDCap:number
 CFETS:Record<string,string>
 CFETSAsOf:string
 CFETSChecked:string
 CFETSHistory:Daily
 CMBTT:TT
 CMBAsOf:string
 CMBChecked:string
 HSBCTT:TT
 HSBCAsOf:string
 HSBCChecked:string
 Checked:string
 ECBChecked:string
 HKChecked:string
 CNChecked:string
 TT:TT
 CNTT:TT
 AsOf:string
 CNAsOf:string
 History:Record<string,Record<string,TT>>
}
export const board=shallowRef<Board>({
 States:{},BanksOff:false,Daily:{},ECB:{},
 Wise:{},WiseAsOf:'',WiseChecked:'',WiseHistory:{},
 Fed:{},FedChecked:"",Clocks:{},BoCCA:{},BoCCAChecked:'',
 RBA:{},RBAAsOf:'',RBAChecked:'',RBAHistory:{},
 TD:{},TDAsOf:'',TDChecked:'',TDHistory:{},TDEnabled:false,TDUsed:0,TDCap:768,
 CFETS:{},CFETSAsOf:'',CFETSChecked:'',CFETSHistory:{},
 CMBTT:{},CMBAsOf:'',CMBChecked:'',HSBCTT:{},HSBCAsOf:'',HSBCChecked:'',
 Checked:'',ECBChecked:'',CNChecked:'',HKChecked:'',TT:{},CNTT:{},AsOf:'',CNAsOf:'',History:{}
})
export const providers=['wise','ecb','cfets','bocca','fed','rba','ff','td','boc','cmb','bochk','hsbchk'] as const
export type Provider=typeof providers[number]
export const bankSource=(key:Provider)=>['boc','cmb','bochk','hsbchk'].includes(key)
export const activeProviders=computed<Provider[]>(()=>{
 const hasTD=board.value.TDEnabled
 return providers.filter(k=>(k!=='td'||hasTD)&&(!board.value.BanksOff||!bankSource(k)))
})
const saved=read('provider-v4','') as Provider
export const provider=ref<Provider>(providers.includes(saved)?saved:'wise')
export const providerNames:Record<Provider,string>={
 wise:'Wise',
 ecb:'欧洲央行',
 cfets:'央行中间价',
 fed:'美联储 H.10',
 bocca:'加拿大央行',
 rba:'澳洲联储',
 ff:'Frankfurter',
 td:'Twelve Data',
 boc:'中国银行',
 cmb:'招商银行',
 bochk:'中银香港',
 hsbchk:'汇丰香港'
}
export const providerTags:Record<Provider,string>={
 wise:'市场估价 · 默认',
 ecb:'EU · 央行官方',
 cfets:'CN · CFETS',
 fed:'US · H.10',
 bocca:'CA · 央行官方',
 rba:'AU · 央行官方',
 ff:'央行综合',
 td:'每 15 分钟检查',
 boc:'CN · 银行牌价',
 cmb:'CN · 银行牌价',
 bochk:'HK · 银行牌价',
 hsbchk:'HK · HSBC'
}
export const urls:Record<Provider,string>={
 ecb:'https://www.ecb.europa.eu/stats/policy_and_exchange_rates/euro_reference_exchange_rates/html/index.en.html',
 cfets:'https://www.chinamoney.com.cn/chinese/bkccpr/',
 fed:'https://www.federalreserve.gov/releases/h10/current/',
 bocca:'https://www.bankofcanada.ca/rates/exchange/daily-exchange-rates/',
 rba:'https://www.rba.gov.au/statistics/frequency/exchange-rates.html',
 ff:'https://frankfurter.dev/',
 wise:'https://wise.com/zh-cn/currency-converter/',
 td:'https://twelvedata.com/',
 boc:'https://www.boc.cn/sourcedb/whpj/',
 cmb:'https://fx.cmbchina.com/Hq/',
 bochk:'https://www.bochk.com/whk/rates/exchangeRatesHKD/exchangeRatesHKD-input.action?lang=cn',
 hsbchk:'https://www.hsbc.com.hk/zh-cn/investments/products/foreign-exchange/currency-rate/'
}
export const cmbUrl='https://fx.cmbchina.com/Hq/'
export const hsbcUrl='https://www.hsbc.com.hk/zh-cn/investments/products/foreign-exchange/currency-rate/'
let offset=0
export const serverNow=()=>Date.now()+offset
export const polling=ref(false)
export const failed=ref(false)
export const due=ref(Date.now()+900000),busy=ref(false),offline=ref(false)
export async function refresh(poll=false){
 if(polling.value)return
 polling.value=true
 try{
  const r=await fetch('/api/board',{signal:AbortSignal.timeout(9000),cache:'no-store'})
  if(!r.ok) throw Error()
  const b:Board=await r.json()
  if(!Object.keys(b.Daily).length)throw Error()
  const server=Number(r.headers.get('X-FX-Time'))
  offset=server>0?server*1000-Date.now():0
  board.value=b
  const sec=Number(r.headers.get('X-Next-Seconds')??900)
  busy.value=r.headers.get('X-FX-Busy')==='true'
  offline.value=sec===0
  due.value=Date.now()+(sec||900)*1000
  if(!activeProviders.value.includes(provider.value)){
   provider.value='wise'
  }
  failed.value=false
 }catch{failed.value=true;due.value=Date.now()+30000}finally{polling.value=false}
}
const names=new Intl.DisplayNames('zh-CN',{type:'currency'})
const english=new Intl.DisplayNames('en',{type:'currency'})
const zh:Record<string,string>={HKD:'港币',CNY:'人民币',CNH:'离岸人民币',USD:'美元',GBP:'英镑',SGD:'新加坡元',TWD:'新台币',KRW:'韩元',MOP:'澳门元',AUD:'澳元',JPY:'日元',CHF:'瑞士法郎'}
const en:Record<string,string>={CNH:'Offshore Yuan',CNY:'Chinese Yuan',GBP:'Pound Sterling',KRW:'Korean Won',TWD:'Taiwan Dollar',NZD:'NZ Dollar'}
export function name(c:string){return zh[c]||names.of(c)||c}
export function full(c:string){return (en[c]||english.of(c)||c).toUpperCase()}
export const popular='HKD CNY USD JPY EUR GBP SGD AUD CHF CAD TWD MOP CNH KRW THB'.split(' ')
const fiat=new Set([...Intl.supportedValuesOf('currency'),...popular,'XCG','ZWG'])
export const days=computed(()=>Object.keys(board.value.Daily).sort().reverse())
export const codes=computed(()=>{
 const available=new Set([
  ...days.value.flatMap(d=>Object.keys(board.value.Daily[d])),
  ...Object.keys(board.value.TD||{}),
  ...Object.keys(board.value.CFETS||{}),
  ...Object.keys(board.value.Wise||{}),
  ...Object.keys(board.value.RBA||{}),
  ...Object.keys(board.value.TT),
  ...Object.keys(board.value.CNTT),
  ...Object.keys(board.value.CMBTT||{}),
  ...Object.keys(board.value.HSBCTT||{}),
  ...Object.keys(Object.values(board.value.ECB)[0]||{}),
  ...Object.keys(Object.values(board.value.Fed||{})[0]||{}),
  ...Object.keys(Object.values(board.value.BoCCA||{})[0]||{})
 ].filter(c=>fiat.has(c)))
 return [...new Set([...popular,...Array.from(available).sort()])].filter(c=>available.has(c))
})
export function bankRate(q:TT,a:string,b:string){
 return q&&q[a]&&q[b]?new D(q[a][0]).div(q[b][1]):null
}
export const schedule=computed(()=>({
 ecb:Object.keys(board.value.ECB).sort().reverse(),
 cfets:Object.keys(board.value.CFETSHistory||{}).sort().reverse(),
 fed:Object.keys(board.value.Fed||{}).sort().reverse(),
 bocca:Object.keys(board.value.BoCCA||{}).sort().reverse(),
 rba:Object.keys(board.value.RBAHistory||{}).sort().reverse(),
 ff:days.value,
 wise:Object.keys(board.value.WiseHistory||{}).sort().reverse(),
 td:Object.keys(board.value.TDHistory||{}).sort().reverse(),
 boc:Object.keys(board.value.History.boc||{}).sort().reverse(),
 cmb:board.value.CMBAsOf?[board.value.CMBAsOf.slice(0,10)]:[],
 bochk:Object.keys(board.value.History.bochk||{}).sort().reverse(),
 hsbchk:board.value.HSBCAsOf?[board.value.HSBCAsOf.slice(0,10)]:[]
}))
export function series(a:string,b:string,key:Provider=provider.value){
 const data=board.value
 if(key==='cmb'||key==='hsbchk'){
  const table=key==='cmb'?data.CMBTT:data.HSBCTT
  const ts=key==='cmb'?data.CMBAsOf:data.HSBCAsOf
  const r=bankRate(table,a,b)
  return r&&ts?[{date:ts.slice(0,10),rate:r}]:[]
 }
 if(key==='wise'||key==='rba'||key==='td'||key==='cfets'){
  const hist=key==='wise'?data.WiseHistory:key==='rba'?data.RBAHistory:key==='td'?data.TDHistory:data.CFETSHistory
  return schedule.value[key].flatMap(date=>{
   const day=hist[date]
   return day&&day[a]&&day[b]?[{date,rate:new D(day[b]).div(day[a])}]:[]
  })
 }
 const tt=key==='boc'||key==='bochk'
 return schedule.value[key].flatMap(date=>{
  if(tt){
   const rate=bankRate(data.History[key][date],a,b)
   return rate?[{date,rate}]:[]
  }
  const day=(key==='ecb'?data.ECB:key==='fed'?data.Fed:key==='bocca'?data.BoCCA:data.Daily)[date]
  return day&&day[a]&&day[b]?[{date,rate:new D(day[b]).div(day[a])}]:[]
 })
}
export function rate(a:string,b:string,key:Provider=provider.value){return series(a,b,key)[0]}
export function tzLabel(d=new Date()){
 const off=-d.getTimezoneOffset()
 const sign=off>=0?'+':'-'
 const abs=Math.abs(off),h=Math.floor(abs/60),m=abs%60
 return `UTC${sign}${h}${m?':'+String(m).padStart(2,'0'):''}`
}
const pad2=(n:number)=>String(n).padStart(2,'0')
export function localTime(ts:string,withTz=true){
 if(!ts)return '—'
 if(ts.length===10)return ts
 const parsed=new Date(ts.replace(' ','T')+'+08:00')
 if(Number.isNaN(parsed.getTime()))return ts
 const base=`${parsed.getFullYear()}-${pad2(parsed.getMonth()+1)}-${pad2(parsed.getDate())} ${pad2(parsed.getHours())}:${pad2(parsed.getMinutes())}:${pad2(parsed.getSeconds())}`
 return withTz?`${base} ${tzLabel(parsed)}`:base
}
export function localShort(ts:string){
 if(!ts)return '—'
 if(ts.length===10)return ts.slice(5)
 const parsed=new Date(ts.replace(' ','T')+'+08:00')
 if(Number.isNaN(parsed.getTime()))return ts.slice(5,16)
 return `${pad2(parsed.getMonth()+1)}-${pad2(parsed.getDate())} ${pad2(parsed.getHours())}:${pad2(parsed.getMinutes())}`
}
export function localEpoch(sec:number){
 if(!sec)return '—'
 const d=new Date(sec*1000)
 return `${pad2(d.getMonth()+1)}-${pad2(d.getDate())} ${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}`
}
export function pairStamp(key:Provider,a:string,b:string){
 const m=board.value.Clocks?.[key]
 return [m?.[a],m?.[b]].filter(Boolean).sort()[0]
}
function quoteTime(key:Provider,date:string,a:string,b:string){
 const ts=pairStamp(key,a,b)||(key==='wise'?board.value.WiseAsOf:key==='rba'?board.value.RBAAsOf:key==='td'?board.value.TDAsOf:key==='cfets'?board.value.CFETSAsOf:key==='boc'?board.value.CNAsOf:key==='cmb'?board.value.CMBAsOf:key==='bochk'?board.value.AsOf:key==='hsbchk'?board.value.HSBCAsOf:'')
 return ts&&(ts.startsWith(date)||pairStamp(key,a,b))?ts:date
}
export function aged(key:Provider,stamp:string,now:number){
 if(!stamp||key==='fed')return false
 const ts=Date.parse(stamp.length===10?stamp+'T00:00:00Z':stamp.replace(' ','T')+'+08:00')
 const maxMinutes=key==='wise'||key==='td'?15:bankSource(key)?1440:5760
 return !Number.isFinite(ts)||now-ts>maxMinutes*60000
}
export function quoteStatus(key:Provider,date:string,a:string,b:string,now:number){
 const state=board.value.States[key]
 if(offline.value||!checked(key))return '快照'
 if(state&&state!=='ok'&&state!=='pending')return '本轮未更新，显示缓存'
 if(key==='fed')return '历史参考'
 return aged(key,quoteTime(key,date,a,b),now)?'较早报价':''
}
export function timestamp(key:Provider,date:string,a='',b=''){
 const ts=quoteTime(key,date,a,b)
 return localTime(ts)
}
export function checked(key:Provider){
 const d=board.value
 return {fed:d.FedChecked,ecb:d.ECBChecked,cfets:d.CFETSChecked,bocca:d.BoCCAChecked,rba:d.RBAChecked,ff:d.Checked,wise:d.WiseChecked,td:d.TDChecked,boc:d.CNChecked,cmb:d.CMBChecked,bochk:d.HKChecked,hsbchk:d.HSBCChecked}[key]
}
export function fmt(x:D.Value,dp=2){
 return new D(x).toFixed(dp).replace(/\B(?=(\d{3})+\b)(?=.*\.)/g,',')
}
export function price(x:D){return x.toFixed(Math.max(6,4-x.e))}
export function read(key:string,backup:string){try{return localStorage.getItem(key)??backup}catch{return backup}}
export function save(key:string,v:string){try{localStorage.setItem(key,v)}catch{}}
