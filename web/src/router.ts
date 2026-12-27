import { createRouter, createWebHistory } from 'vue-router'
import NoRecording from './pages/NoRecording.vue'
import RecordingPage from './pages/RecordingPage.vue'
import SettingsPage from './pages/SettingsPage.vue'
import StatusPage from './pages/StatusPage.vue'

/** A function, because the history reads the address at once, and the code must be gone from it by then. */
export const makeRouter = () => createRouter({
  history: createWebHistory(),
  routes: [
    { path: '/', redirect: '/recordings' },
    { path: '/recordings', name: 'recordings', component: NoRecording },
    { path: '/recordings/:id', name: 'recording', component: RecordingPage, props: true },
    { path: '/status', name: 'status', component: StatusPage },
    { path: '/settings', name: 'settings', component: SettingsPage },
    { path: '/:rest(.*)*', redirect: '/recordings' }
  ]
})
