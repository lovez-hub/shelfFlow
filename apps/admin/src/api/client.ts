import { schemaIssues } from '../editor/schema'
import { compare } from '../history/compare'
import type {
  Category, DamageReceipt, Draft, DraftInput, DraftReview, FieldError, Filters, FormKey, FormSchema, Inspection,
  InspectionSummary, Page, Release, ReleaseInput, Session,
} from './types'

export class ApiError extends Error {
  constructor(
    public status: number,
    public code: string,
    message: string,
    public fields: FieldError[] = [],
    public requestId?: string,
  ) {
    super(message)
  }
}

async function request<T>(
  path: string, method: 'GET' | 'DELETE' | 'POST' | 'PUT', token?: string, body?: string, signal?: AbortSignal,
): Promise<T> {
  const headers = new Headers({ Accept: 'application/json' })
  if (token) headers.set('Authorization', 'Bearer ' + token)
  if (body) {
    if (new TextEncoder().encode(body).length > 65536) {
      throw new ApiError(413, 'payload_too_large', 'Запрос больше 64 КиБ. Сократите текст.')
    }
    headers.set('Content-Type', 'application/json')
  }
  const deadline = AbortSignal.timeout(5000)
  try {
    const response = await fetch('/api/v1' + path, {
      method, headers, body, cache: 'no-store', redirect: 'error',
      signal: signal ? AbortSignal.any([signal, deadline]) : deadline,
    })
    if (!response.ok) {
      const error = await response.json().catch(() => null)
      throw new ApiError(
        response.status, error?.code ?? 'http_error',
        error?.message ?? 'Сервис недоступен. Повторите попытку.',
        error?.field_errors, error?.request_id,
      )
    }
    if (response.status === 204 && method === 'DELETE') return undefined as T
    return await response.json()
  } catch (error) {
    if (error instanceof ApiError || signal?.aborted) throw error
    throw new ApiError(0, 'network', 'Сервер не ответил. Проверьте соединение и повторите попытку.')
  }
}

export async function signIn(login: string, password: string) {
  const session = await request<Session>('/sessions', 'POST', undefined, JSON.stringify({ login, password }))
  if (session.user.role !== 'manager') {
    await signOut(session).catch(() => {})
    throw new ApiError(403, 'role', 'Сотрудники входят через мобильное приложение. Здесь нужна учётная запись менеджера.')
  }
  return session
}

export function signOut(session: Session) {
  return request<void>('/sessions/current', 'DELETE', session.token)
}

function search(filters: Filters, cursor?: string) {
  const params = new URLSearchParams(filters)
  if (cursor) params.set('cursor', cursor)
  return params.size ? '?' + params : ''
}

function supported<T extends { schema: FormSchema }>(resource: T) {
  if (schemaIssues(resource.schema).length) {
    throw new ApiError(422, 'unsupported', 'Эту форму нельзя открыть в текущей версии редактора. Обновите приложение.')
  }
  return resource
}

function invalidResponse() {
  return new ApiError(0, 'invalid_response', 'Сервер не подтвердил операцию. Проверьте данные и повторите попытку.')
}

const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i
const timestamp = /^(\d{4}-\d{2}-\d{2})T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$/i

function validateReceipt(receipt: DamageReceipt) {
  if (!receipt || typeof receipt.acknowledged_by !== 'string' || !uuid.test(receipt.acknowledged_by) ||
      typeof receipt.acknowledged_at !== 'string') throw invalidResponse()
  const day = timestamp.exec(receipt.acknowledged_at)?.[1]
  if (!day || !Number.isFinite(Date.parse(receipt.acknowledged_at)) ||
      new Date(day).toISOString().slice(0, 10) !== day) throw invalidResponse()
}

function uncertain(error: unknown) {
  return error instanceof ApiError && [0, 500, 502, 504].includes(error.status)
}

export class ManagerApi {
  // Go binds cursors to one session. Never put the bearer token in a query key.
  readonly paginationScope = crypto.randomUUID()
  private pending: Map<string, string>
  private session: Session
  private onExpire: () => void

  constructor(session: Session, onExpire: () => void, pending = new Map<string, string>()) {
    this.pending = pending
    this.session = session
    this.onExpire = onExpire
  }

  private async send<T>(path: string, method: 'GET' | 'PUT', body?: string, signal?: AbortSignal) {
    try {
      return await request<T>(path, method, this.session.token, body, signal)
    } catch (error) {
      if (error instanceof ApiError && error.status === 401) this.onExpire()
      throw error
    }
  }

  async categories(signal: AbortSignal) {
    const result = await this.send<{ items: Category[] }>('/forms', 'GET', undefined, signal)
    return result.items
  }

  async revisions<K extends 'drafts' | 'releases'>(
    key: FormKey, kind: K, cursor?: string, signal?: AbortSignal, latest = false,
  ) {
    type T = K extends 'drafts' ? Draft : Release
    const path = '/forms/' + key + '/' + kind + (latest ? '?limit=1' : search({}, cursor))
    const page = await this.send<Page<T>>(path, 'GET', undefined, signal)
    page.items.forEach(supported)
    return page
  }

  async current(key: FormKey, signal?: AbortSignal): Promise<Release | undefined> {
    return (await this.revisions(key, 'releases', undefined, signal, true)).items[0]
  }

  async inspections(filters: Filters, cursor?: string, signal?: AbortSignal) {
    const page = await this.send<Page<InspectionSummary>>('/inspections' + search(filters, cursor), 'GET', undefined, signal)
    if (!Array.isArray(page?.items)) throw invalidResponse()
    for (const row of page.items) {
      if (row.acknowledgement !== undefined) validateReceipt(row.acknowledgement)
    }
    return page
  }

  async inspection(id: string, signal?: AbortSignal) {
    const row = supported(await this.send<Inspection>('/inspections/' + encodeURIComponent(id), 'GET', undefined, signal))
    if (row.inspection_id !== id) throw new ApiError(409, 'wrong_row', 'Запись изменилась. Обновите журнал.')
    if (row.acknowledgement !== undefined) validateReceipt(row.acknowledgement)
    return row
  }

  async acknowledge(id: string) {
    const path = '/inspections/' + encodeURIComponent(id) + '/acknowledgement'
    const write = () => this.send<DamageReceipt>(path, 'PUT', '{}')
    let receipt: DamageReceipt
    try {
      receipt = await write()
    } catch (error) {
      if (!uncertain(error) && !(error instanceof ApiError && error.status === 503)) throw error
      const row = await this.inspection(id)
      receipt = row.acknowledgement ?? await write()
    }
    validateReceipt(receipt)
    return receipt
  }

  save(key: FormKey, input: DraftInput) {
    return this.write<Draft>('/forms/' + key + '/drafts', input, draft =>
      draft.form_key === key && draft.author_id === this.session.user.id && draft.base_version === input.base_version &&
      compare(input.schema, draft.schema).length === 0)
  }

  async review(draft: Draft, signal: AbortSignal) {
    const path = '/forms/' + draft.form_key + '/drafts/' + encodeURIComponent(draft.draft_id) + '/review'
    const report = await this.send<DraftReview>(path, 'GET', undefined, signal)
    if (report.draft_id !== draft.draft_id || report.base_version !== draft.base_version ||
      !/^[a-f0-9]{64}$/.test(report.review_id) || !Array.isArray(report.cases)) {
      throw new ApiError(409, 'review_changed', 'Проверка не соответствует черновику. Повторите запрос.')
    }
    return report
  }

  release(key: FormKey, input: ReleaseInput) {
    return this.write<Release>('/forms/' + key + '/releases', input, release =>
      release.form_key === key && release.published_by === this.session.user.id && release.version === input.expected_version + 1 &&
      ('draft_id' in input
        ? 'draft_id' in release && input.draft_id === release.draft_id &&
          input.acknowledgement?.reason === release.review?.override_reason &&
          (!input.acknowledgement || input.acknowledgement.review_id === release.review?.review_id)
        : 'restore_version' in release && input.restore_version === release.restore_version && input.reason === release.reason))
  }

  private async write<T extends Draft | Release>(
    collection: string, input: DraftInput | ReleaseInput, matches: (item: T) => boolean,
  ) {
    const body = JSON.stringify(input)
    const key = collection + body
    const path = this.pending.get(key) ?? collection + '/' + crypto.randomUUID()
    this.pending.set(key, path)

    try {
      let result: T
      try {
        result = await this.send<T>(path, 'PUT', body)
      } catch (error) {
        const unavailable = error instanceof ApiError && error.status === 503
        if (!uncertain(error) && !unavailable) throw error
        // A downstream timeout can surface as 503 after the write has committed.
        const existing = await this.send<T>(path, 'GET').catch(error => {
          if (uncertain(error) || (error instanceof ApiError && [404, 503].includes(error.status))) return
          throw error
        })
        if (existing !== undefined) result = existing
        else if (unavailable) throw error
        else result = await this.send<T>(path, 'PUT', body)
      }
      if (!result || typeof result !== 'object' || schemaIssues(result.schema).length) throw invalidResponse()
      const id = 'schema' in input
        ? ('draft_id' in result && result.draft_id)
        : ('release_id' in result && result.release_id)
      if (typeof id !== 'string' || path !== collection + '/' + id || !matches(result)) throw invalidResponse()
      if (this.pending.get(key) === path) this.pending.delete(key)
      return result
    } catch (error) {
      if (error instanceof ApiError && error.status !== 401 && error.status >= 400 && error.status < 500 &&
          this.pending.get(key) === path) this.pending.delete(key)
      throw error
    }
  }
}
