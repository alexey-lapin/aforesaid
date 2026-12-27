export class ApiError extends Error {
  constructor(
    message: string,
    /** 0 when there was no answer at all. */
    readonly status: number
  ) {
    super(message)
  }
}

export async function request<T>(method: string, path: string, body?: unknown, key?: string): Promise<T> {
  let response: Response
  try {
    response = await fetch(path, {
      method,
      headers: key ? { Authorization: `Bearer ${key}` } : {},
      body: body === undefined ? undefined : JSON.stringify(body)
    })
  } catch {
    throw new ApiError('Aforesaid is not running.', 0)
  }
  const answer = await response.json().catch(() => null)
  if (!response.ok) throw new ApiError(answer?.error ?? `Unexpected answer ${response.status}.`, response.status)
  return answer as T
}
