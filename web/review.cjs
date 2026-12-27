// Unit-test the SFC setup logic. No browser, network access or external test dependencies.
const ts=require('typescript'),vue=require('vue'),D=require('decimal.js')
const fs=require('node:fs'),assert=require('node:assert/strict')
const {compileScript,parse}=require('vue/compiler-sfc')
const deps={vue:{...vue,onMounted(){},onBeforeUnmount(){},provide(){}},'decimal.js':D,'lucide-vue-next':{},'./mechanics':{},'./language':{t:x=>x,english:vue.ref(false)}}
function load(file){
 const src=fs.readFileSync(__dirname+'/src/'+file,'utf8')
 const code=file.endsWith('.vue')?compileScript(parse(src,{filename:file}).descriptor,{id:file}).content:src
 const js=ts.transpileModule(code,{compilerOptions:{module:ts.ModuleKind.CommonJS,esModuleInterop:true,target:ts.ScriptTarget.ES2022}}).outputText
 const obj={}
 new Function('require','exports',js)(id=>id.endsWith('.vue')?{}:deps[id],obj)
 return obj
}
const rates=deps['./rates']=load('rates.ts')
const b=rates.board.value
b.History.boc={'2026-12-27':{CNY:['1','1'],HKD:['0.8511','0.8545']}}
rates.provider.value='boc'
const m=load('App.vue').default.setup({}, {expose(){}})
assert.equal(m.prefs.value.length,13)
assert.equal(m.converted.value.toString(),'8511')
m.swap()
assert.equal(m.quantity.value.toString(),'8511')
assert.equal(m.converted.value.toFixed(2),'9960.21')
m.swap()
assert.equal(m.quantity.value.toString(),'10000')
m.swap()
m.setAmount(new D('8545'))
m.swap()
assert.equal(m.quantity.value.toString(),'10000')
const emitted=[]
const ed=load('Amount.vue').default.setup({value:new D(10000)},{expose(){},emit:(k,v)=>emitted.push(v)})
for(const value of ['1,23','1,2,3','1.2.3','-500','1 2','1e3','1.1234567','1234567890123456']){
 ed.oninput({target:{value}})
 assert.equal(ed.invalid.value,true,value)
}
assert.equal(emitted.length,0)
for(const value of ['10,000.50','１０，０００．５０','10 000.50','0.000001']){
 ed.oninput({target:{value}})
 assert.equal(ed.invalid.value,false,value)
}
assert.deepEqual(emitted,['10000.50','10000.50','10000.50','0.000001'])
b.WiseChecked='2026-12-27 16:02:41'
b.WiseAsOf='2026-12-27 16:02:31'
b.Clocks.wise={CNY:'2026-12-27 16:02:29',HKD:'2026-12-27 16:02:31'}
const t=Date.parse('2026-12-27T16:17:29+08:00')
const status=now=>rates.quoteStatus('wise','2026-12-27','HKD','CNY',now)
assert.equal(status(t),'')
assert.equal(status(t+1000),'较早报价')
b.States.wise='error'
assert.equal(status(t),'本轮未更新，显示缓存')
assert.equal(rates.aged('hsbchk','2026-12-26 05:55:44',t),true)
assert.equal(rates.aged('fed','2026-12-18',t),false)
console.log('OK: bank swap, input validation, watchlist, cache and quote age')
