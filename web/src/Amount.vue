<script setup lang="ts">
import {currency,t,english} from './language'
import {ref,computed} from 'vue'
import {ChevronDown, Pencil} from 'lucide-vue-next'
import Flag from './Flag.vue'
import Flaps from './Flaps.vue'
import {fmt} from './rates'
import D from 'decimal.js'
const props=defineProps<{code:string,value:D,label:string,unavailable?:boolean}>()
const emit=defineEmits<{select:[],input:[string]}>()
const invalid=ref(false)
const editing=ref(false),draft=ref('')
const str=computed(()=>props.unavailable?'-':fmt(props.value))
function edit(e:FocusEvent){
 invalid.value=false
 editing.value=true
 const el=e.target as HTMLInputElement
 draft.value=props.value.toDecimalPlaces(6).toFixed()
 el.value=draft.value
 el.select()
}
function oninput(e:Event){
 const el=e.target as HTMLInputElement
 const raw=el.value.normalize('NFKC').trim().replace(/。/g,'.')
 const grouped=/^\d{1,3}([, ])\d{3}(?:\1\d{3})*(?:\.\d{0,6})?$/.test(raw)
 const s=grouped?raw.replace(/[, ]/g,''):raw
 invalid.value=!/^\d{0,15}(\.\d{0,6})?$/.test(s)
 draft.value=el.value
 if(!invalid.value)emit('input',s==='.'||!s?'0':s)
}
</script>
<template>
<div class="currency">
<div class="pickerline"><button type="button" class="picker" @click="emit('select')" :title="currency(code)" :aria-label="t(label)+' · '+code">
<Flag :code/><strong>{{code}}</strong> <ChevronDown :size="18"/></button>
<label :for="label">{{english&&label==='换算金额'?'To':t(label)}} <Pencil :size="12"/></label></div>
<div class="amount" :style="{'--count':Math.max(14,str.length)}">
<Flaps big money :text="str" :size="14" :quiet="editing"/>
<input :aria-invalid="invalid" :disabled="unavailable" :id="label" :aria-label="t(label)" inputmode="decimal" autocomplete="off" :value="editing?draft:str" @focus="edit" @input="oninput" @blur="editing=false" @keydown.enter="($event.target as HTMLInputElement).blur()">
</div>
<p v-if="invalid" class="inputHint" role="alert">{{t('请输入最多 15 位整数和 6 位小数，千位用逗号，小数用点。')}}</p>
</div>
</template>
<style scoped>.inputHint{font-size:13px;color:#ffd68b;margin:6px 0 0}</style>
