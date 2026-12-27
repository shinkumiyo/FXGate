<script setup lang="ts">
import {computed} from 'vue'
const props=defineProps<{code:string}>()
const images=import.meta.glob('../node_modules/flag-icons/flags/4x3/*.svg',{query:'?url&no-inline',eager:true,import:'default'}) as Record<string,string>
const map:Record<string,string>={CNH:'cn',XAF:'cm',XOF:'sn',XCD:'ag',XPF:'pf'}
const src=computed(()=>images['../node_modules/flag-icons/flags/4x3/'+(map[props.code]||props.code.slice(0,2).toLowerCase())+'.svg'])
</script>
<template><img v-if="src" :src class="flag" alt=""><span v-else class="flag">¤</span></template>
