import { afterEach, expect, test, vi } from 'vitest'
import type { DraftInput, Session } from '../src/api/types'
import { ManagerApi } from '../src/api/client'

const session: Session = {
  token: 'test-session',
  expires_at: '2099-12-16T00:00:00Z',
  user: { id: '39aab4fe-d219-4acc-8d85-5a6f2900d0e7', role: 'manager', store_id: 'fa88ee02-cd80-4330-8624-ecab7f171af6' },
}
const input: DraftInput = {
  base_version: 0,
  schema: {
    schema_version: 1, title: 'Овощи',
    components: [{ id: 'damaged', label: 'Есть повреждения', required: true, type: 'checkbox' }],
  },
}
const api = () => new ManagerApi(session, () => {})
const resource = (path: string) => ({
  ...input, form_key: 'produce', draft_id: path.split('/').pop(),
  author_id: session.user.id, created_at: '2026-12-16T18:00:00Z',
})
afterEach(() => { vi.unstubAllGlobals() })

test('a lost damage receipt is found on the pinned row without a second write', async () => {
  const calls: string[] = []
  const receipt = { acknowledged_by: session.user.id, acknowledged_at: '2026-12-16T18:00:00Z' }
  vi.stubGlobal('fetch', async (path: string, init: RequestInit) => {
    calls.push(init.method + ' ' + path)
    if (init.method === 'PUT') return Response.json({ code: 'unavailable' }, { status: 503 })
    return Response.json({ inspection_id: 'row', acknowledgement: receipt, schema: input.schema })
  })
  expect(await api().acknowledge('row')).toEqual(receipt)
  expect(calls).toEqual(['PUT /api/v1/inspections/row/acknowledgement', 'GET /api/v1/inspections/row'])
})

test('only an uncertain receipt can be retried, with no supplied manager or time', async () => {
  const writes: [string, string][] = []
  vi.stubGlobal('fetch', async (path: string, init: RequestInit) => {
    if (init.method === 'GET') return Response.json({ inspection_id: 'row', schema: input.schema })
    writes.push([path, String(init.body)])
    if (writes.length === 1) throw new TypeError('Lost receipt')
    return Response.json({ code: 'no_damage' }, { status: 409 })
  })
  await expect(api().acknowledge('row')).rejects.toMatchObject({ code: 'no_damage' })
  expect(writes).toEqual(Array(2).fill(['/api/v1/inspections/row/acknowledgement', '{}']))
})

test('a lost draft response is recovered via GET, then the next save gets a fresh UUID', async () => {
  const calls: string[] = []
  vi.stubGlobal('fetch', async (path: string, init: RequestInit) => {
    calls.push((init.method ?? 'GET') + ' ' + path)
    if (calls.length === 1) throw new TypeError('Connection lost')
    return Response.json(resource(path))
  })
  const client = api()
  const draft = await client.save('produce', input)
  expect(draft).toMatchObject(input)
  expect(draft.draft_id).toMatch(/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/)
  expect(calls).toEqual(['PUT /api/v1/forms/produce/drafts/' + draft.draft_id, 'GET /api/v1/forms/produce/drafts/' + draft.draft_id])
  expect((await client.save('produce', input)).draft_id).not.toEqual(draft.draft_id)
})

test('a 503 from the service after a committed draft is reconciled without a second write', async () => {
  const methods: string[] = []
  vi.stubGlobal('fetch', async (path: string, init: RequestInit) => {
    methods.push(init.method!)
    if (init.method === 'PUT') return Response.json({ code: 'unavailable' }, { status: 503 })
    return Response.json(resource(path))
  })
  expect(await api().save('produce', input)).toMatchObject(input)
  expect(methods).toEqual(['PUT', 'GET'])
})

test('an uncertain result reuses the same address and body across automatic and manual retries', async () => {
  const calls: { path: string; method?: string; body?: BodyInit | null }[] = []
  vi.stubGlobal('fetch', async (path: string, { method, body }: RequestInit) => {
    calls.push({ path, method, body })
    if (calls.length === 2) return Response.json({ code: 'not_found', message: 'Не найдено', request_id: 'a' }, { status: 404 })
    if (calls.length < 4) throw new TypeError('Connection lost')
    return Response.json(resource(path))
  })
  const client = api()
  await expect(client.save('produce', input)).rejects.toMatchObject({ status: 0 })
  const draft = await client.save('produce', input)
  expect(draft).toMatchObject(input)
  expect(calls.map(call => call.method)).toEqual(['PUT', 'GET', 'PUT', 'PUT'])
  expect(calls[0].body).toBe(JSON.stringify(input))
  expect(calls[2]).toEqual(calls[0])
  expect(calls[3]).toEqual(calls[0])
})

test('conflicts are surfaced without silent retries or changing expected_version', async () => {
  const requests: string[] = []
  vi.stubGlobal('fetch', async (_: string, init: RequestInit) => {
    requests.push(String(init.body))
    return Response.json({ code: 'version_conflict', message: 'Версия изменилась', request_id: 'a' }, { status: 409 })
  })
  const restore = { expected_version: 4, restore_version: 2, reason: 'Исправление' }
  await expect(api().release('produce', restore)).rejects.toMatchObject({ code: 'version_conflict' })
  expect(requests).toEqual([JSON.stringify(restore)])
})

test('a session boundary between a lost write and recovery cannot generate a duplicate draft', async () => {
  const calls: string[] = []
  vi.stubGlobal('fetch', async (path: string) => {
    calls.push(path)
    if (calls.length === 1) throw new TypeError('Connection lost')
    if (calls.length === 2) return Response.json({ code: 'unauthorized', message: 'Сеанс истёк', request_id: 'stop' }, { status: 401 })
    return Response.json(resource(path))
  })
  const pending = new Map<string, string>()
  const first = new ManagerApi(session, () => {}, pending)
  await expect(first.save('produce', input)).rejects.toMatchObject({ status: 401 })
  const second = new ManagerApi({ ...session, token: 'new-session' }, () => {}, pending)
  const draft = await second.save('produce', input)
  expect(calls[0]).toBe('/api/v1/forms/produce/drafts/' + draft.draft_id)
})

test.each([
  ['wrong UUID', { draft_id: 'other' }],
  ['another category', { form_key: 'dairy' }],
  ['another author', { author_id: 'other' }],
  ['changed answers', { schema: { ...input.schema, title: 'Другой заголовок' } }],
  ['missing schema', { schema: null }],
])('a draft with %s cannot confirm a save or discard its retry address', async (_, patch) => {
  const paths: string[] = []
  vi.stubGlobal('fetch', async (path: string) => {
    paths.push(path)
    return Response.json({ ...resource(path), ...(paths.length === 1 ? patch : {}) })
  })
  const client = api()
  await expect(client.save('produce', input)).rejects.toMatchObject({ code: 'invalid_response' })
  await expect(client.save('produce', input)).resolves.toMatchObject(input)
  expect(paths).toEqual([paths[0], paths[0]])
})

test('reconciliation cannot accept a different resource with matching content', async () => {
  const methods: string[] = []
  vi.stubGlobal('fetch', async (path: string, init: RequestInit) => {
    methods.push(init.method!)
    if (init.method === 'PUT') throw new TypeError('Lost reply')
    return Response.json({ ...resource(path), draft_id: 'different' })
  })
  await expect(api().save('produce', input)).rejects.toMatchObject({ code: 'invalid_response' })
  expect(methods).toEqual(['PUT', 'GET'])
})

test('a publication needs its own release id and the requested version', async () => {
  vi.stubGlobal('fetch', async () => Response.json({
    ...resource('/forms/produce/drafts/first'), release_id: 'different',
    published_by: session.user.id, version: 1,
  }))
  await expect(api().release('produce', { expected_version: 0, draft_id: 'first' }))
    .rejects.toMatchObject({ code: 'invalid_response' })
})

test('a malformed confirmation cannot hide a damage report', async () => {
  vi.stubGlobal('fetch', async () => Response.json({ acknowledged_by: session.user.id }))
  await expect(api().acknowledge('row')).rejects.toMatchObject({ code: 'invalid_response' })
})

test.each([
  ['invalid manager id', 'x', '2026-12-17T00:00:00Z'],
  ['date without time', session.user.id, '2026-12-17'],
  ['missing offset', session.user.id, '2026-12-17T00:00:00'],
  ['nonexistent day', session.user.id, '2026-02-29T14:00:00Z'],
  ['invalid hour', session.user.id, '2026-01-30T24:00:00Z'],
])('a damage receipt rejects %s', async (_, acknowledged_by, acknowledged_at) => {
  vi.stubGlobal('fetch', async () => Response.json({ acknowledged_by, acknowledged_at }))
  await expect(api().acknowledge('row')).rejects.toMatchObject({ code: 'invalid_response' })
})

test('the first manager can acknowledge a row in another time zone', async () => {
  const receipt = {
    acknowledged_by: '55ab1dd7-b5d9-42e5-bc99-a38062dce669',
    acknowledged_at: '2024-02-29T23:59:54.231631+03:00',
  }
  vi.stubGlobal('fetch', async () => Response.json(receipt))
  await expect(api().acknowledge('row')).resolves.toEqual(receipt)
})

test('a malformed receipt cannot mark a journal row or its details as viewed', async () => {
  const row = {
    inspection_id: 'row', schema: input.schema,
    acknowledgement: { acknowledged_by: 'x', acknowledged_at: '2026-12-17' },
  }
  vi.stubGlobal('fetch', async (path: string) => Response.json(path.endsWith('/row') ? row : { items: [row] }))
  await expect(api().inspections({})).rejects.toMatchObject({ code: 'invalid_response' })
  await expect(api().inspection('row')).rejects.toMatchObject({ code: 'invalid_response' })
})

test('draft and release ids cannot be coerced from arrays', async () => {
  vi.stubGlobal('fetch', async (path: string) => {
    const id = [path.split('/').pop()]
    return Response.json(path.includes('/drafts/')
      ? { ...resource(path), draft_id: id }
      : { ...resource('/forms/produce/drafts/first'), release_id: id, published_by: session.user.id, version: 1 })
  })
  await expect(api().save('produce', input)).rejects.toMatchObject({ code: 'invalid_response' })
  await expect(api().release('produce', { expected_version: 0, draft_id: 'first' }))
    .rejects.toMatchObject({ code: 'invalid_response' })
})
