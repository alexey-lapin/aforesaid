export class ApiError extends Error {
  constructor(
    message: string,
    /** 0 when there was no answer at all. */
    readonly status: number
  ) {
    super(message)
  }
}

export async function request<T>(method: string, path: string, body?: unknown, key?: string, signal?: AbortSignal): Promise<T> {
  let response: Response
  try {
    response = await fetch(path, {
      method,
      headers: key ? { Authorization: `Bearer ${key}` } : {},
      signal,
      body: body === undefined ? undefined : JSON.stringify(body)
    })
  } catch (error) {
    if (signal?.aborted) throw error
    throw new ApiError('Aforesaid is not running.', 0)
  }
  const answer = await response.json().catch(() => null)
  if (!response.ok) throw new ApiError(answer?.error ?? `Unexpected answer ${response.status}.`, response.status)
  // The answer broke off, so nobody knows whether the action was carried out.
  if (answer === null) throw new ApiError('The answer of Aforesaid did not arrive. Check whether it worked before you try again.', 0)
  return answer as T
}
