import { createRouter, createWebHistory } from 'vue-router'
import OverviewPage from './pages/OverviewPage.vue'
import PeoplePage from './pages/PeoplePage.vue'
import RecordingPage from './pages/RecordingPage.vue'
import SearchPage from './pages/SearchPage.vue'
import SettingsPage from './pages/SettingsPage.vue'
import StatusPage from './pages/StatusPage.vue'
import { useSearchStore } from './stores/search'

/** A function, because the history reads the address at once, and the code must be gone from it by then. */
export function makeRouter() {
  const router = createRouter({
    history: createWebHistory(),
    routes: [
      { path: '/', redirect: '/recordings' },
      { path: '/recordings', name: 'recordings', component: OverviewPage },
      { path: '/recordings/:id', name: 'recording', component: RecordingPage, props: (to) => ({ id: to.params.id, at: Number(to.query.at) || undefined }) },
      { path: '/search', name: 'search', component: SearchPage },
      { path: '/people', name: 'people', component: PeoplePage },
      { path: '/status', name: 'status', component: StatusPage },
      { path: '/settings', name: 'settings', component: SettingsPage },
      { path: '/:rest(.*)*', redirect: '/recordings' }
    ]
  })
  router.afterEach((to) => useSearchStore().arrive(to.name === 'search'))
  return router
}
