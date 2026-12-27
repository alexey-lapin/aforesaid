export interface ServerEvent {
  name: string
  data: string
}

/** Reads server-sent events from an answer that stays open. The browser's own `EventSource` cannot send the key. */
export async function* events(body: ReadableStream<Uint8Array>): AsyncGenerator<ServerEvent> {
  const reader = body.getReader()
  const decoder = new TextDecoder()
  let rest = ''
  try {
    for (;;) {
      const { done, value } = await reader.read()
      if (done) return
      rest += decoder.decode(value, { stream: true })
      const blocks = rest.split('\n\n')
      rest = blocks.pop()!
      for (const block of blocks) {
        let name = 'message'
        const data: string[] = []
        for (const line of block.split('\n')) {
          if (line.startsWith('event: ')) name = line.slice(7)
          else if (line.startsWith('data: ')) data.push(line.slice(6))
        }
        if (data.length) yield { name, data: data.join('\n') }
      }
    }
  } finally {
    // Also when the reader stops early, so that the app gets the place back.
    await reader.cancel().catch(() => {})
  }
}
