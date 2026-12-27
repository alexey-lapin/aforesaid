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
await useAccessStore().enter()
app.use(makeRouter())
app.use(ui)
app.mount('#app')
