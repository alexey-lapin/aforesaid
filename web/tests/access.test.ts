import { createPinia, setActivePinia } from 'pinia'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { useAccessStore } from '../src/stores/access'

const answer = (status: number, body: unknown) => new Response(JSON.stringify(body), { status })

describe('access', () => {
  const fetch = vi.fn<typeof globalThis.fetch>()
  beforeEach(() => {
    sessionStorage.clear()
    fetch.mockReset()
    vi.stubGlobal('fetch', fetch)
    history.replaceState(null, '', '/')
    setActivePinia(createPinia())
  })

  it('exchanges the code for a key and takes it out of the address', async () => {
    history.replaceState(null, '', '/recordings#code=abc')
    fetch.mockResolvedValueOnce(answer(200, { key: 'k' })).mockResolvedValueOnce(answer(200, []))
    const access = useAccessStore()
    await access.enter()
    expect(location.hash).toBe('')
    expect(fetch.mock.calls[0]![1]!.body).toBe('{"code":"abc"}')
    await access.ask('GET', 'recordings')
    expect(fetch.mock.calls[1]![1]!.headers).toEqual({ Authorization: 'Bearer k' })
  })
  it('says why an old link does not work', async () => {
    history.replaceState(null, '', '/#code=old')
    fetch.mockResolvedValueOnce(answer(409, { error: 'Too old' }))
    const access = useAccessStore()
    await access.enter()
    expect([access.allowed, access.problem]).toEqual([false, 'Too old'])
  })
  it('works without storage until the page is reloaded', async () => {
    const blocked = () => { throw new DOMException('blocked') }
    vi.stubGlobal('sessionStorage', { getItem: blocked, setItem: blocked, removeItem: blocked })
    history.replaceState(null, '', '/#code=abc')
    fetch.mockResolvedValueOnce(answer(200, { key: 'k' }))
    const access = useAccessStore()
    await access.enter()
    expect(access.allowed).toBe(true)
    vi.unstubAllGlobals()
  })
  it('does not take an answer that broke off for success', async () => {
    sessionStorage.setItem('aforesaid-key', 'k')
    fetch.mockResolvedValueOnce(new Response('{"a":', { status: 200 }))
    await expect(useAccessStore().ask('DELETE', 'recordings/x')).rejects.toThrow('did not arrive')
  })
  it('forgets a key that no longer works, but not when the app is away', async () => {
    sessionStorage.setItem('aforesaid-key', 'k')
    const access = useAccessStore()
    fetch.mockRejectedValueOnce(new TypeError('no'))
    await expect(access.ask('GET', 'status')).rejects.toThrow('not running')
    expect(access.allowed).toBe(true)
    fetch.mockResolvedValueOnce(answer(403, { error: 'Not allowed' }))
    await expect(access.ask('GET', 'status')).rejects.toThrow('Not allowed')
    expect([access.allowed, sessionStorage.length]).toEqual([false, 0])
  })
})
