import './assets/main.css'
import ui from '@nuxt/ui/vue-plugin'
import { PiniaColada } from '@pinia/colada'
import { createPinia } from 'pinia'
import { createApp } from 'vue'
import App from './App.vue'
import { makeRouter } from './router'
import { useAccessStore } from './stores/access'

const app = createApp(App)
app.use(createPinia())
app.use(PiniaColada, {})
// Before anything is waited for, so that the page is dark from the start.
app.use(ui)
await useAccessStore().enter()
app.use(makeRouter())
app.mount('#app')
