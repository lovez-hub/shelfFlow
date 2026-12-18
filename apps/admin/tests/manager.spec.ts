import AxeBuilder from '@axe-core/playwright'
import { expect, test, type Page } from '@playwright/test'
import type { Category, FormSchema, Session } from '../src/api/types'
import { checkAnswers } from '../src/preview/answers'

const user = {
  id: '39aab4fe-d219-4acc-8d85-5a6f2900d0e7',
  role: 'manager',
  store_id: 'fa88ee02-cd80-4330-8624-ecab7f171af6',
} satisfies Session['user']
const categories: Category[] = [
  { form_key: 'dairy', title: 'Молочная продукция', current_version: 0 },
  { form_key: 'produce', title: 'Овощи', current_version: 0 },
]

function signal() {
  let resolve!: () => void
  const promise = new Promise<void>(ready => { resolve = ready })
  return { promise, resolve }
}

async function entry(page: Page) {
  await page.route('**/api/v1/forms/*/drafts/*/review', route => route.fulfill({ json: {
    draft_id: route.request().url().split('/').at(-2), base_version: 0,
    suite_version: 'packaging-v1', review_id: 'a'.repeat(64), cases: [],
  } }))
  await page.route('**/api/v1/sessions', route => route.fulfill({
    status: 201,
    json: { token: 'test-session', user, expires_at: new Date(Date.now() + 28_800_000).toISOString() },
  }))
  await page.route('**/api/v1/sessions/current', route => route.fulfill({ status: 204 }))
  await page.route('**/api/v1/forms', route => route.fulfill({ json: { items: categories } }))
  await page.goto('/')
}

async function login(page: Page) {
  await page.getByLabel('Логин').fill('manager')
  await page.keyboard.press('Tab')
  await expect(page.getByLabel('Пароль', { exact: true })).toBeFocused()
  await page.keyboard.type('test-user-input')
  await page.keyboard.press('Enter')
  await expect(page.getByRole('heading', { name: 'Формы приёмки' })).toBeVisible()
}

async function audit(page: Page, name: string) {
  await page.evaluate(() => document.fonts.ready)
  if (process.env.SHELFFLOW_SCREENSHOTS) await page.screenshot({ path: '.review/' + name + (page.viewportSize()!.width < 700 ? '-narrow' : '') + '.png', fullPage: !(await page.getByRole('dialog').count()), animations: 'disabled' })
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
  const { violations } = await new AxeBuilder({ page }).analyze()
  expect(violations.map(v => [v.id, v.nodes.map(n => [n.target, n.failureSummary])])).toEqual([])
}

test('keyboard login shows two unpublished forms and logout clears the tab', async ({ page }) => {
  await entry(page)
  await expect(page.getByRole('button', { name: 'Войти', exact: true })).toBeVisible()
  await audit(page, 'entry')
  await login(page)
  await expect(page.getByText('Нет версии')).toHaveCount(2)
  await expect(page.getByRole('button', { name: 'Создать форму' })).toHaveCount(2)
  await audit(page, 'forms')
  await page.getByRole('button', { name: 'Выйти' }).click()
  await expect(page.getByLabel('Логин')).toHaveValue('')
  expect(await page.evaluate(() => [localStorage.length, sessionStorage.length])).toEqual([0, 0])
})

async function openDairy(page: Page) {
  await page.route('**/api/v1/forms/*/releases*', route => route.fulfill({ json: { items: [], next_cursor: null } }))
  await entry(page)
  await login(page)
  const dairy = page.getByRole('article', { name: 'Молочная продукция' })
  await dairy.getByRole('button', { name: 'Создать форму' }).press('Enter')
  await expect(page.getByLabel('Подпись', { exact: true })).toHaveValue('Количество упаковок')
}

test('editor and preview support keyboard, clear hidden answers, and guard against losing work', async ({ page }) => {
  await openDairy(page)
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  const modal = page.getByRole('dialog')
  await expect(button('Опубликовать')).toBeDisabled()
  await audit(page, 'editor')
  for (const type of ['Да или нет', 'Текст']) {
    await button('Добавить поле').press('Enter')
    await modal.getByRole('button', { name: type }).press('Enter')
  }
  await page.getByLabel('Условие показа').selectOption({ label: 'Упаковка повреждена' })
  await button('Переместить вверх «Комментарий»').press('Enter')
  await expect(page.getByRole('alert')).toContainText('Комментарий')
  await audit(page, 'condition')
  await button('Предпросмотр').press('Enter')
  await modal.getByLabel(/Количество упаковок/).fill('12')
  await modal.getByLabel(/Годен до/).fill('2026-12-22')
  const note = modal.getByLabel(/Комментарий/)
  await expect(note).toBeHidden()
  await modal.getByRole('radio', { name: 'Да' }).press('Space')
  await button('Проверить').press('Enter')
  await expect(note).toBeFocused()
  await audit(page, 'preview')
  await note.fill('Помят угол коробки')
  await modal.getByRole('radio', { name: 'Нет' }).press('Space')
  await expect(note).toBeHidden()
  await modal.getByRole('radio', { name: 'Да' }).press('Space')
  await expect(note).toHaveValue('')
  await page.keyboard.press('Escape')
  await expect(button('Предпросмотр')).toBeFocused()
  page.once('dialog', dialog => dialog.dismiss())
  await button('Формы').click()
  await expect(page.getByLabel('Подпись', { exact: true })).toHaveValue('Комментарий')
})

test('a saved draft is compared and explicitly published, while local changes disable publication', async ({ page }) => {
  await openDairy(page)
  let releaseCount = 0
  let draftId: string | undefined
  let saved: { schema: unknown; base_version: number }
  await page.route('**/api/v1/forms/dairy/drafts/*', async route => {
    saved = route.request().postDataJSON()
    draftId = route.request().url().split('/').pop()
    await route.fulfill({ status: 201, json: {
      ...saved, draft_id: draftId, form_key: 'dairy', author_id: user.id, created_at: '2026-12-16T17:10:00Z',
    } })
  })
  await page.route('**/api/v1/forms/dairy/releases/*', async route => {
    expect(route.request().postDataJSON()).toEqual({ expected_version: 0, draft_id: draftId })
    releaseCount++
    await route.fulfill({ status: 201, json: {
      release_id: route.request().url().split('/').pop(), form_key: 'dairy', draft_id: draftId,
      version: 1, schema: saved.schema, published_by: user.id, published_at: '2026-12-16T17:12:00Z',
    } })
  })
  const save = page.getByRole('button', { name: 'Сохранить черновик' })
  const publish = page.getByRole('button', { name: 'Опубликовать', exact: true })
  await save.click()
  await expect(publish).toBeEnabled()
  await page.getByLabel('Подпись', { exact: true }).fill('Единицы')
  await expect(publish).toBeDisabled()
  await page.getByLabel('Подпись', { exact: true }).fill('Количество упаковок')
  await publish.click()
  const modal = page.getByRole('dialog')
  await expect(modal.getByText('Добавлено')).toHaveCount(2)
  await audit(page, 'publish')
  expect(releaseCount).toBe(0)
  await modal.getByRole('button', { name: 'Подтвердить публикацию' }).click()
  await expect(page.getByText('Версия 1', { exact: true })).toBeVisible()
  expect(releaseCount).toBe(1)
  await expect(publish).toBeDisabled()
  await expect(save).toBeDisabled()
})

const draft = {
  draft_id: 'fc49859c-8854-4216-b06a-b90ba16f28a0', form_key: 'dairy', author_id: user.id,
  created_at: '2026-12-16T17:10:00Z', base_version: 0,
  schema: { schema_version: 1, title: 'Молочная продукция', components: [
    { type: 'number_input', id: 'quantity', label: 'Штук', min: 1, max: 100, required: true },
  ] },
}
function publication(version: number, label: string) {
  return {
    version, release_id: '1426b11c-ac19-4603-8ce6-7b6ac8c81df' + version,
    draft_id: draft.draft_id, form_key: 'dairy', published_by: user.id, published_at: '2026-12-16T18:10:00Z',
    schema: { ...draft.schema, components: [{ ...draft.schema.components[0], label }] },
  }
}

test('a later draft from another tab refreshes the base of an unpublished editor', async ({ page }) => {
  await openDairy(page)
  await page.route('**/api/v1/forms/dairy/drafts', route => route.fulfill({
    json: { items: [{ ...draft, base_version: 1 }], next_cursor: null },
  }))
  await page.route('**/api/v1/forms/dairy/releases?limit=1', route => route.fulfill({
    json: { items: [publication(1, 'Коробки')], next_cursor: null },
  }))
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await button('Черновики').click()
  await button('Открыть черновик').click()
  const label = page.getByLabel('Подпись', { exact: true })
  await expect(label).toHaveValue('Штук')
  await expect(label).toBeEnabled()
  await expect(button('Опубликовать')).toBeEnabled()
  await expect(page.getByText('Версия 1', { exact: true })).toBeVisible()
})

test('history marks the most recent release after another tab publishes', async ({ page }) => {
  await openDairy(page)
  await page.route('**/api/v1/forms/dairy/releases', route => route.fulfill({
    json: { items: [publication(2, 'Штук'), publication(1, 'Коробки')], next_cursor: null },
  }))
  await page.getByRole('button', { name: 'История версий' }).click()
  await expect(page.getByRole('dialog').getByRole('heading', { name: /Версия 2.*Рабочая/ })).toBeVisible()
  await page.getByRole('button', { name: 'Открыть версию 1' }).click()
  await expect(page.getByRole('button', { name: 'Восстановить как версию 3' })).toBeVisible()
})

async function packagingEditor(page: Page, min?: number) {
  await openDairy(page)
  if (min !== undefined) await page.getByLabel('Минимум').fill(String(min))
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  const modal = page.getByRole('dialog')
  const revisions = new Map<string, FormSchema>()
  const decisions: unknown[] = []
  const releases: unknown[] = []
  await page.route('**/api/v1/forms/dairy/drafts/*', async route => {
    const id = route.request().url().split('/').pop()!
    const body = route.request().postDataJSON()
    revisions.set(id, body.schema)
    await route.fulfill({ status: 201, json: { ...draft, ...body, draft_id: id } })
  })
  const review = (id: string) => {
    const schema = revisions.get(id)!
    const cases = [
      ['unanswered', {}, 'damaged'], ['intact', { damaged: false }, ''],
      ['missing_comment', { damaged: true }, 'comment'],
      ['described', { damaged: true, comment: 'Помят угол коробки' }, ''],
    ] as const
    return {
      draft_id: id, base_version: 0, review_id: 'a'.repeat(64), suite_version: 'packaging-v1',
      cases: cases.map(([name, extra, issue]) => {
        const answers = { quantity: 8, expires_on: '2026-12-23', ...extra }
        const { visible, errors } = checkAnswers(schema, answers)
        const expected = issue ? [{ path: '/answers/' + issue, code: 'required' }] : []
        const expectComment = name === 'missing_comment' || name === 'described'
        return {
          name, answers, visible, errors, expected_errors: expected, expect_comment: expectComment,
          matches: JSON.stringify(errors) === JSON.stringify(expected) && visible.includes('comment') === expectComment,
        }
      }),
    }
  }
  await page.route('**/api/v1/forms/dairy/drafts/*/review', route => route.fulfill({
    json: review(route.request().url().split('/').at(-2)!),
  }))
  await page.route('**/api/v1/forms/dairy/releases', route => route.fulfill({ json: { items: releases, next_cursor: null } }))
  await page.route('**/api/v1/forms/dairy/releases/*', async route => {
    const body = route.request().postDataJSON()
    decisions.push(body)
    const result = {
      ...publication(1, 'Количество'), release_id: route.request().url().split('/').pop()!,
      draft_id: body.draft_id, schema: revisions.get(body.draft_id),
      review: { ...review(body.draft_id), override_reason: body.acknowledgement?.reason },
    }
    releases.push(result)
    await route.fulfill({ status: 201, json: result })
  })
  for (const type of ['Да или нет', 'Текст']) {
    await button('Добавить поле').click()
    await modal.getByRole('button', { name: type }).click()
  }
  await page.getByLabel('Условие показа').selectOption({ label: 'Упаковка повреждена' })
  await page.getByLabel('Показывать при ответе').selectOption('false')
  await button('Сохранить черновик').click()
  await button('Опубликовать').click()
  return { button, revisions, decisions }
}

test('packaging review requires an explicit reason and preserves it in history', async ({ page }) => {
  const { button, revisions, decisions } = await packagingEditor(page)
  await expect(page.getByText('Совпало 1 из 4')).toBeVisible()
  await expect(button('Подтвердить публикацию')).toHaveCount(0)
  await audit(page, 'mismatches')
  await page.getByRole('button', { name: /Упаковка цела/ }).click()
  await expect(page.getByRole('region', { name: 'Экран сотрудника' })).toContainText('Комментарий')
  await button('Указать причину').click()
  const reason = page.getByLabel('Причина выпуска')
  await expect(reason).toBeFocused()
  await page.keyboard.press('Escape')
  await expect(button('Указать причину')).toBeFocused()
  expect(decisions).toEqual([])
  await button('Указать причину').click()
  const send = button('Выпустить с расхождениями')
  const consent = page.getByRole('checkbox', { name: /Подтверждаю выпуск/ })
  await expect(send).toBeDisabled()
  await consent.check()
  await reason.fill('   \u0085')
  await expect(send).toBeDisabled()
  await consent.uncheck()
  const explanation = 'Учебное правило <текст>'
  await reason.fill(' ' + explanation + ' ')
  await expect(send).toBeDisabled()
  await consent.check()
  await audit(page, 'confirm-review')
  await send.click()
  await expect(page.getByText(/Опубликована версия 1/)).toBeVisible()
  expect(decisions).toEqual([{
    expected_version: 0, draft_id: [...revisions.keys()][0],
    acknowledgement: { review_id: 'a'.repeat(64), confirmed: true, reason: explanation },
  }])
  await button('История версий').click()
  const history = page.getByRole('dialog')
  await expect(history).toContainText(explanation)
  await button('Открыть версию 1').click()
  await expect(history).toContainText(explanation)
  await expect(history).toContainText('3 расхождения')
  await audit(page, 'review-history')
})

test('packaging review lists simultaneous rule and range errors through confirmation and history', async ({ page }) => {
  const { button } = await packagingEditor(page, 10)
  const modal = page.getByRole('dialog')
  const intact = page.getByRole('button', { name: /Упаковка цела/ })
  await expect(modal).toContainText('Совпало 0 из 4')
  await expect(intact).toContainText('Количество упаковок')
  await expect(intact).toContainText('Для целой упаковки требуется текст')
  const missing = page.getByRole('button', { name: /Есть повреждение, текст пуст/ })
  await expect(missing).toContainText('Комментарий скрыт')
  await expect(missing).toContainText('Описание дефекта не требуется')
  await expect(missing).not.toContainText('Можно отправить')
  await expect(page.getByRole('region', { name: 'Экран сотрудника' })).toContainText('Комментарий скрыт')
  if (page.viewportSize()!.width >= 1000) {
    await expect(button('Указать причину')).toBeInViewport({ ratio: 0.95 })
  }
  await audit(page, 'range-rule')
  await button('Указать причину').click()
  async function checkDecision(name: string) {
    const decision = page.getByRole('dialog', { name, exact: true })
    await expect(decision).toContainText('Количество упаковок')
    await expect(decision).toContainText('Для целой упаковки требуется текст')
    await expect(decision).toContainText('Описание дефекта не требуется')
    await expect(decision).toContainText('Ответ в скрытом поле')
  }
  await checkDecision('Подтвердить выпуск v1')
  await page.getByLabel('Причина выпуска').fill('Изменились оба правила приёмки')
  await page.getByRole('checkbox', { name: /Подтверждаю выпуск/ }).check()
  await button('Выпустить с расхождениями').click()
  await expect(page.getByText(/Опубликована версия 1/)).toBeVisible()
  await button('История версий').click()
  await button('Открыть версию 1').click()
  await checkDecision('Версия 1')
})

test('packaging correction saves a new draft and rechecks before release', async ({ page }) => {
  const { button, revisions, decisions } = await packagingEditor(page)
  await expect(page.getByText('Совпало 1 из 4')).toBeVisible()
  await button('Сменить на «Да»').click()
  await expect(page.getByText('Совпало 4 из 4')).toBeVisible()
  expect([...revisions.values()].map(item => item.components[3].visible_if?.equals)).toEqual([false, true])
  expect(decisions).toEqual([])
  await expect(button('Указать причину')).toHaveCount(0)
  await audit(page, 'review-corrected')
  await button('Подтвердить публикацию').click()
  await expect(page.getByText(/Опубликована версия 1/)).toBeVisible()
  expect(decisions).toEqual([{ expected_version: 0, draft_id: [...revisions.keys()][1] }])
})

test('packaging review fails closed and retries a read without publishing', async ({ page }) => {
  let reads = 0
  let online = false
  await openDairy(page)
  await page.route('**/api/v1/forms/dairy/drafts', route => route.fulfill({ json: { items: [draft], next_cursor: null } }))
  await page.route('**/api/v1/forms/dairy/drafts/*/review', route => {
    reads++
    if (online) return route.fallback()
    return route.fulfill({ status: 503, json: { code: 'unavailable', message: 'Повторите проверку позже' } })
  })
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await button('Черновики').click()
  await button('Открыть черновик').click()
  await button('Опубликовать').click()
  await expect(page.getByText('Повторите проверку позже')).toBeVisible()
  await expect(button('Подтвердить публикацию')).toHaveCount(0)
  const failedReads = reads
  online = true
  await button('Повторить').click()
  await expect(button('Подтвердить публикацию')).toBeEnabled()
  expect(reads).toBe(failedReads + 1)
})

test('reopened draft survives a publish conflict and remains visible for manual transfer', async ({ page }) => {
  await openDairy(page)
  await page.route('**/api/v1/forms/dairy/drafts', route => route.fulfill({ json: { items: [draft], next_cursor: null } }))
  await page.route('**/api/v1/forms/dairy/releases?limit=1', route => route.fulfill({ json: { items: [publication(1, 'Коробки')], next_cursor: null } }))
  await page.route('**/api/v1/forms/dairy/releases/*', route => route.fulfill({
    status: 409, json: { code: 'version_conflict', message: 'Форма изменилась', request_id: 'publish-test' },
  }))
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await button('Черновики').click()
  const modal = page.getByRole('dialog')
  await modal.getByText('Автор ' + user.id.slice(0, 8)).click()
  await expect(modal.getByText('UUID ' + user.id)).toBeVisible()
  await audit(page, 'drafts')
  await button('Открыть черновик').click()
  const label = page.getByLabel('Подпись', { exact: true })
  await expect(label).toHaveValue('Штук')
  await button('Опубликовать').click()
  await button('Подтвердить публикацию').click()
  await expect(page.getByRole('alert')).toContainText('Рабочая версия изменилась')
  await expect(button('Опубликовать')).toBeDisabled()
  await expect(label).toHaveValue('Штук')
  await button('Сравнить с актуальной').click()
  await expect(page.getByText(/«Коробки»/)).toBeVisible()
  await audit(page, 'conflict')
  await button('Открыть актуальную форму').click()
  await expect(label).toHaveValue('Коробки')
  await expect(page.getByText(/«Штук»/)).toBeVisible()
  await expect(button('Опубликовать')).toBeDisabled()
})

test('restoring an earlier release requires a reason and never calls the authoring service', async ({ page }) => {
  await entry(page)
  const prior = publication(1, 'Упаковок')
  const active = publication(2, 'Штук')
  await page.route('**/api/v1/forms', route => route.fulfill({ json: { items: [{ ...categories[0], current_version: 2 }, categories[1]] } }))
  await page.route('**/api/v1/forms/dairy/releases*', route => route.fulfill({ json: {
    items: route.request().url().includes('limit=1') ? [active] : [active, prior], next_cursor: null,
  } }))
  const draftRequests: string[] = []
  page.on('request', request => { if (request.url().includes('/drafts')) draftRequests.push(request.url()) })
  const reason = 'Вернуть исходную единицу измерения'
  await page.route('**/api/v1/forms/dairy/releases/*', route => {
    expect(route.request().postDataJSON()).toEqual({ expected_version: 2, restore_version: 1, reason })
    return route.fulfill({ status: 201, json: { ...prior, version: 3, restore_version: 1, reason,
      release_id: route.request().url().split('/').pop(), draft_id: undefined,
    } })
  })
  await login(page)
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await button('Открыть').click()
  await button('История версий').click()
  await button('Открыть версию 1').click()
  const restore = button('Восстановить как версию 3')
  await expect(restore).toBeDisabled()
  await page.getByLabel('Причина восстановления').fill(reason)
  await audit(page, 'restore')
  await restore.click()
  await expect(page.getByText('Версия 3', { exact: true })).toBeVisible()
  await expect(page.getByLabel('Подпись', { exact: true })).toHaveValue('Упаковок')
  expect(draftRequests).toEqual([])
})

test('damage filter, pinned answers and a single manager receipt work by keyboard', async ({ page }) => {
  await entry(page)
  const shared = {
    form_key: 'dairy', delivery_ref: 'SF-204', employee_id: '2de3717b-00d2-48f4-a073-f3eed08c71af',
    status: 'completed', started_at: '2026-12-16T13:00:00Z',
  }
  const lines = [
    { ...shared, line_no: 9, version: 3, inspection_id: crypto.randomUUID(), package_state: 'not_asked', status: 'in_progress', answer_count: 0 },
    { ...shared, line_no: 8, version: 2, inspection_id: crypto.randomUUID(), package_state: 'damaged', answer_count: 2 },
    { ...shared, line_no: 7, version: 1, inspection_id: crypto.randomUUID(), package_state: 'unanswered', answer_count: 0 },
  ]
  let viewed = false
  let pauseRefresh = false
  const started = signal()
  const resume = signal()
  const stale = signal()
  let puts = 0
  let filtered = false
  const ack = { acknowledged_by: user.id, acknowledged_at: '2026-12-16T14:00:00Z' }
  const currentRows = () => lines.map(line => ({
    ...line, ...(viewed && line.line_no === 8 && { acknowledgement: ack }),
  }))
  await page.route('**/api/v1/inspections*', route => {
    const params = new URL(route.request().url()).searchParams
    const damage = params.get('package_state')
    if (damage) {
      expect(damage).toBe('damaged')
      expect(params.get('delivery_ref')).toBe('SF-204')
      filtered = true
    }
    const items = currentRows().filter(row => !damage || row.package_state === damage)
    return route.fulfill({ json: { items, next_cursor: null } })
  })
  await page.route('**/api/v1/inspections/**', async route => {
    const request = route.request()
    if (request.method() === 'PUT') {
      expect(request.url()).toContain('/' + lines[1].inspection_id + '/acknowledgement')
      expect(request.postDataJSON()).toEqual({})
      puts++
      viewed = true
      return route.abort('failed')
    }
    const line = currentRows().find(row => request.url().endsWith(row.inspection_id))!
    const delayed = pauseRefresh
    if (delayed) {
      pauseRefresh = false
      started.resolve()
      await resume.promise
    }
    const fields = [
      { type: 'checkbox', id: 'damaged', label: 'Упаковка повреждена?', required: true },
      { type: 'text_input', id: 'comment', label: 'Комментарий', required: true, max_length: 240, visible_if: { field: 'damaged', equals: true } },
    ]
    await route.fulfill({ json: { ...line,
      schema: { schema_version: 1, title: 'Молочная продукция', components: line.line_no === 9
        ? [{ type: 'date_picker', id: 'expires_on', label: 'Годен до', required: true }] : fields },
      ...(line.line_no === 8 && { result: { inspection_id: line.inspection_id, version: line.version,
        answers: { damaged: true, comment: 'Помят угол коробки' }, completed_at: '2026-12-16T13:02:06Z' } }),
    } })
    if (delayed) stale.resolve()
  })
  await login(page)
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await button('Журнал').click()
  await page.getByLabel('Поставка', { exact: true }).fill('sf-204')
  await button('Применить').click()
  const modal = page.getByRole('dialog')
  await expect(page.getByText('Нет вопроса', { exact: true })).toBeVisible()
  await expect(page.getByText('Нет ответа', { exact: true })).toBeVisible()
  await button('Открыть проверку SF-204, строка 9').press('Enter')
  await expect(modal).toContainText('Этого вопроса не было')
  await expect(button('Отметить как просмотренное')).toHaveCount(0)
  await page.keyboard.press('Escape')
  await expect(button('Открыть проверку SF-204, строка 9')).toBeFocused()
  await page.getByRole('button', { name: /^Повреждены/ }).press('Enter')
  await expect(page.locator('tbody tr')).toHaveCount(1)
  expect(filtered).toBe(true)
  await button('Открыть проверку SF-204, строка 8').press('Enter')
  await expect(modal).toContainText('Помят угол коробки')
  await expect(modal).toContainText('Версия 2')
  await audit(page, 'damage')
  const desktop = page.viewportSize()!.width >= 1000
  if (desktop) {
    // Desktop keeps the detail panel open while refreshing the journal.
    pauseRefresh = true
    await button('Обновить').click()
    await started.promise
  }
  await button('Отметить как просмотренное').press('Enter')
  await expect(modal).toContainText('Менеджер ознакомился')
  await expect(modal).toContainText(user.id.slice(0, 8))
  await expect(modal.locator('time[datetime="' + ack.acknowledged_at + '"]')).toBeVisible()
  await expect(button('Отметить как просмотренное')).toHaveCount(0)
  if (desktop) {
    resume.resolve()
    await stale.promise
  }
  await audit(page, 'viewed')
  await expect(modal).toContainText('Менеджер ознакомился')
  await expect(button('Отметить как просмотренное')).toHaveCount(0)
  await page.keyboard.press('Escape')
  await expect(page.locator('tbody')).toContainText('Просмотрено')
  await page.getByRole('button', { name: /^Все/ }).click()
  await expect(page.locator('tbody tr')).toHaveCount(3)
  expect(puts).toBe(1)
})

test('a late receipt completes a reopened damage card even when its first read is pending', async ({ page }) => {
  await entry(page)
  const row = {
    form_key: 'dairy', delivery_ref: 'SF-204', employee_id: crypto.randomUUID(), line_no: 8,
    version: 2, inspection_id: crypto.randomUUID(), package_state: 'damaged', answer_count: 1,
    status: 'completed', started_at: '2026-12-16T13:00:00Z',
  }
  const ack = { acknowledged_by: user.id, acknowledged_at: '2026-12-16T14:00:00Z' }
  const sending = signal()
  const finish = signal()
  const reopening = signal()
  const completeRead = signal()
  let writes = 0
  let viewed = false
  await page.route('**/api/v1/inspections*', route => route.fulfill({ json: {
    items: [viewed ? { ...row, acknowledgement: ack } : row], next_cursor: null,
  } }))
  await page.route('**/api/v1/inspections/**', async route => {
    if (route.request().method() === 'PUT') {
      writes++
      sending.resolve()
      await finish.promise
      viewed = true
      return route.fulfill({ status: 201, json: ack })
    }
    const before = viewed
    if (writes && !viewed) {
      reopening.resolve()
      await completeRead.promise
    }
    return route.fulfill({ json: {
      ...row, ...(before && { acknowledgement: ack }),
      schema: { schema_version: 1, title: 'Молочная продукция', components: [
        { type: 'checkbox', id: 'damaged', label: 'Упаковка повреждена?', required: true },
      ] },
      result: { inspection_id: row.inspection_id, version: 2, answers: { damaged: true }, completed_at: '2026-12-16T13:02:06Z' },
    } })
  })
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await login(page)
  await button('Журнал').click()
  const open = button('Открыть проверку SF-204, строка 8')
  await open.click()
  await button('Отметить как просмотренное').click()
  await sending.promise
  await button('Закрыть').click()
  await expect(page.getByRole('dialog')).toHaveCount(0)
  await open.click()
  await reopening.promise
  finish.resolve()
  await expect(page.locator('tbody')).toContainText('Просмотрено')
  completeRead.resolve()
  await expect(page.getByRole('dialog')).toContainText('Менеджер ознакомился')
  await expect(button('Отметить как просмотренное')).toHaveCount(0)
  expect(writes).toBe(1)
})

test('the journal preserves all filters across pages and renders pinned labels and false read-only', async ({ page }) => {
  await entry(page)
  const inspection = {
    inspection_id: '13ccc9b8-d7ee-4221-8c8a-5aea97913f0a', form_key: 'dairy',
    delivery_ref: 'SF-204', line_no: 7, version: 1, employee_id: '2de3717b-00d2-48f4-a073-f3eed08c71af',
    status: 'completed', started_at: '2026-12-16T13:00:00Z', package_state: 'intact', answer_count: 2,
  }
  await page.route('**/api/v1/inspections*', route => {
    const params = new URL(route.request().url()).searchParams
    if (!params.size) return route.fulfill({ json: { items: [], next_cursor: null } })
    const { cursor, ...filters } = Object.fromEntries(params)
    expect(filters).toEqual({ delivery_ref: 'SF-204', form_key: 'dairy', status: 'completed' })
    if (!cursor) return route.fulfill({ json: {
      items: [{ ...inspection, inspection_id: '7c5190f6-ba00-4451-b4ab-c8d23e00c88a', line_no: 8, version: 2 }],
      next_cursor: 'cursor+/=',
    } })
    expect(cursor).toBe('cursor+/=')
    return route.fulfill({ json: { items: [inspection], next_cursor: null } })
  })
  await page.route('**/api/v1/inspections/' + inspection.inspection_id, route => route.fulfill({ json: {
    ...inspection,
    schema: { schema_version: 1, title: 'Молочная продукция', components: [
      { type: 'checkbox', id: 'damaged', label: 'Старая подпись', required: true },
      { type: 'date_picker', id: 'expires_on', label: 'Годен до', required: true },
      { type: 'text_input', id: 'note', label: 'Скрытый текст', required: true, max_length: 240, visible_if: { field: 'damaged', equals: true } },
    ] },
    result: { inspection_id: inspection.inspection_id, version: 1,
      answers: { damaged: false, expires_on: '2026-12-23' }, completed_at: '2026-12-16T13:02:06Z' },
  } }))
  await login(page)
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await button('Журнал').click()
  await page.getByLabel('Поставка', { exact: true }).fill('sf-204')
  await page.getByLabel('Категория', { exact: true }).selectOption('dairy')
  await page.getByLabel('Статус', { exact: true }).selectOption('completed')
  await button('Применить').click()
  await button('Показать ещё').click()
  await expect(button('Открыть проверку SF-204, строка 8')).toBeVisible()
  await audit(page, 'journal')
  await button('Открыть проверку SF-204, строка 7').click()
  const modal = page.getByRole('dialog')
  await expect(modal.getByText('Старая подпись')).toBeVisible()
  await expect(modal).toContainText('Упаковка целая')
  await expect(button('Отметить как просмотренное')).toHaveCount(0)
  await expect(modal.getByText('Нет', { exact: true })).toBeVisible()
  await expect(modal.getByText('23.12.2026')).toBeVisible()
  await expect(modal.getByText('Скрытый текст')).toHaveCount(0)
  await expect(modal.getByRole('textbox')).toHaveCount(0)
  await audit(page, 'inspection')
})

test('a new session restarts journal pagination without losing applied filters', async ({ page }) => {
  await entry(page)
  let logins = 0
  await page.route('**/api/v1/sessions', route => route.fulfill({
    status: 201,
    json: { token: 'test-' + ++logins, user, expires_at: new Date(Date.now() + 28_800_000).toISOString() },
  }))
  const cursors: (string | null)[] = []
  await page.route('**/api/v1/inspections*', route => {
    const params = new URL(route.request().url()).searchParams
    if (params.get('delivery_ref') !== 'SF-204') return route.fulfill({ json: { items: [], next_cursor: null } })
    const cursor = params.get('cursor')
    cursors.push(cursor)
    if (cursor === 'session-1') return route.fulfill({ status: logins === 1 ? 401 : 400, json: { code: 'expired' } })
    const item = {
      inspection_id: crypto.randomUUID(), form_key: 'dairy', delivery_ref: 'SF-204', line_no: cursor ? 7 : 8,
      version: 1, employee_id: user.id, status: 'completed', started_at: '2026-12-16T13:00:00Z',
    }
    return route.fulfill({ json: { items: [item], next_cursor: cursor ? null : 'session-' + logins } })
  })
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await login(page)
  await button('Журнал').click()
  await page.getByLabel('Поставка', { exact: true }).fill('SF-204')
  await button('Применить').click()
  await button('Показать ещё').click()
  await page.getByLabel('Логин').fill('manager')
  await page.getByLabel('Пароль', { exact: true }).fill('test-user-input')
  await button('Войти').click()
  await button('Показать ещё').click()
  await expect(button('Открыть проверку SF-204, строка 7')).toBeVisible()
  expect(cursors).toEqual([null, 'session-1', null, 'session-2'])
})

test('a session that expires inside a modal allows re-authentication to the same editor', async ({ page }) => {
  await openDairy(page)
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await page.getByLabel('Подпись', { exact: true }).fill('Сохранить после повторного входа')
  await page.route('**/api/v1/forms/dairy/drafts', route => route.fulfill({
    status: 401, json: { code: 'unauthorized', message: 'Сеанс истёк', request_id: 'reauth' },
  }))
  await button('Черновики').click()
  await expect(page.getByRole('heading', { name: 'Вход для менеджера' })).toBeVisible()
  await expect(page.locator('dialog[open]')).toHaveCount(0)
  await page.getByLabel('Логин').fill('manager')
  await page.getByLabel('Пароль', { exact: true }).fill('test-user-input')
  await button('Войти').click()
  await expect(button('Войти')).toHaveCount(0)
  await page.keyboard.press('Escape')
  await expect(page.getByLabel('Подпись', { exact: true })).toHaveValue('Сохранить после повторного входа')
})

test('a restore conflict never silently rebases the old form onto a newer version', async ({ page }) => {
  await entry(page)
  const older = publication(1, 'Упаковок')
  const active = publication(2, 'Штук')
  const current = publication(3, 'Коробок')
  let loaded = false
  await page.route('**/api/v1/forms/dairy/releases*', async route => {
    const latest = route.request().url().includes('limit=1')
    const items = latest ? [loaded ? current : active] : [active, older]
    await route.fulfill({ json: { items, next_cursor: null } })
  })
  await page.route('**/api/v1/forms/dairy/releases/*', route => {
    loaded = true
    return route.fulfill({
      status: 409, json: { code: 'version_conflict', message: 'Форма изменилась', request_id: 'restore-test' },
    })
  })
  await login(page)
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await page.getByRole('article', { name: 'Молочная продукция' }).getByRole('button', { name: 'Создать форму' }).click()
  await button('История версий').click()
  await button('Открыть версию 1').click()
  await page.getByLabel('Причина восстановления').fill('Причина')
  await button('Восстановить как версию 3').click()
  await button('Сравнить с актуальной').click()
  await expect(page.getByText('Версия 3', { exact: true })).toBeVisible()
  await expect(page.getByLabel('Подпись', { exact: true })).toBeDisabled()
  await expect(button('Открыть актуальную форму')).toBeVisible()
})

test('drafts are reachable before first publication and retry preserves edits through a 503', async ({ page }) => {
  await entry(page)
  await page.route('**/api/v1/forms/dairy/releases*', route => route.fulfill({ json: { items: [], next_cursor: null } }))
  await page.route('**/api/v1/forms/dairy/drafts', route => route.fulfill({ json: { items: [draft], next_cursor: null } }))
  let firstAddress = ''
  await page.route('**/api/v1/forms/dairy/drafts/*', async route => {
    if (!firstAddress) {
      firstAddress = route.request().url()
      return route.fulfill({ status: 503, json: { code: 'unavailable', message: 'Сервис недоступен', request_id: 'outage' } })
    }
    expect(route.request().url()).toBe(firstAddress)
    if (route.request().method() === 'GET') return route.fulfill({ status: 503, json: { code: 'unavailable' } })
    const input = route.request().postDataJSON()
    expect(input.schema.components[0].label).toBe('Число пачек')
    return route.fulfill({ status: 201, json: { ...draft, ...input, draft_id: firstAddress.split('/').pop() } })
  })
  await login(page)
  const dairy = page.getByRole('article', { name: 'Молочная продукция' })
  await dairy.getByRole('button', { name: 'Черновики' }).click()
  await page.getByRole('button', { name: 'Открыть черновик' }).click()
  await page.getByLabel('Подпись', { exact: true }).fill('Число пачек')
  const save = page.getByRole('button', { name: 'Сохранить черновик' })
  await save.click()
  await expect(page.getByRole('alert')).toContainText('Сервис недоступен')
  await expect(page.getByLabel('Подпись', { exact: true })).toHaveValue('Число пачек')
  await save.click()
  await expect(page.getByRole('button', { name: 'Опубликовать' })).toBeEnabled()
})

test('employee credentials cannot open the manager workspace and the session is revoked', async ({ page }) => {
  await entry(page)
  let revoked = false
  let opened = false
  await page.route('**/api/v1/sessions', route => route.fulfill({
    status: 201,
    json: { token: 'employee-test', user: { ...user, role: 'employee' }, expires_at: new Date(Date.now() + 28_800_000).toISOString() },
  }))
  page.on('request', request => {
    if (request.url().endsWith('/sessions/current') && request.method() === 'DELETE') revoked = true
    if (request.url().endsWith('/forms')) opened = true
  })
  await page.getByLabel('Логин').fill('employee')
  await page.getByLabel('Пароль', { exact: true }).fill('test-user-input')
  await page.getByRole('button', { name: 'Войти' }).click()
  await expect(page.getByRole('alert')).toContainText('мобильное приложение')
  await expect(page.getByRole('navigation')).toHaveCount(0)
  expect(opened).toBe(false)
  expect(revoked).toBe(true)
})

test('unsupported schema blocks editing rather than omitting unknown fields', async ({ page }) => {
  await entry(page)
  const future = publication(1, 'Новая версия')
  await page.route('**/api/v1/forms/dairy/releases*', route => route.fulfill({
    json: { items: [{ ...future, schema: { ...future.schema, schema_version: 2 } }], next_cursor: null },
  }))
  await login(page)
  await page.getByRole('article', { name: 'Молочная продукция' }).getByRole('button', { name: 'Создать форму' }).click()
  await expect(page.getByRole('alert')).toContainText('Обновите приложение')
  await expect(page.getByRole('button', { name: 'Сохранить черновик' })).toHaveCount(0)
  await expect(page.getByRole('button', { name: 'Опубликовать' })).toHaveCount(0)
})

test('QR preview only exposes a saved copy and the GS1 field is not duplicated', async ({ page }) => {
  await openDairy(page)
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  const preview = button('На телефоне')
  await expect(preview).toBeDisabled()
  await button('Добавить поле').click()
  await button('Код товара GTIN').click()
  await expect(page.getByLabel('Идентификатор')).toHaveValue('gtin')
  await expect(page.getByLabel('Максимум символов')).toHaveValue('14')
  await button('Добавить поле').click()
  await expect(button('Код товара GTIN')).toHaveCount(0)
  await page.keyboard.press('Escape')
  let draftId = ''
  await page.route('**/api/v1/forms/dairy/drafts/*', async route => {
    const saved = route.request().postDataJSON()
    draftId = route.request().url().split('/').pop()!
    await route.fulfill({ status: 201, json: { ...draft, ...saved, draft_id: draftId } })
  })
  await button('Сохранить черновик').click()
  await expect(preview).toBeEnabled()
  await preview.press('Enter')
  const box = page.getByRole('dialog', { name: 'Черновик на телефоне' })
  await expect(box.getByRole('img', { name: 'QR-код черновика' })).toBeVisible()
  await expect(box.getByLabel('Код черновика', { exact: true })).toHaveValue('shelfflow:preview:1:dairy:' + draftId)
  await audit(page, 'phone-preview')
  await page.keyboard.press('Escape')
  await expect(preview).toBeFocused()
  await page.getByLabel('Подпись', { exact: true }).fill('Код с упаковки')
  await expect(preview).toBeDisabled()
})

test('a change from packs to weight remains visible before publication and does not block consent', async ({ page }) => {
  await openDairy(page)
  await page.route('**/api/v1/forms/dairy/drafts', route => route.fulfill({ json: {
    items: [{ ...draft, base_version: 1, schema: publication(1, 'Вес в граммах').schema }], next_cursor: null,
  } }))
  await page.route('**/api/v1/forms/dairy/releases?limit=1', route => route.fulfill({ json: {
    items: [publication(1, 'Количество упаковок')], next_cursor: null,
  } }))
  await page.route('**/api/v1/forms/dairy/drafts/*/review', route => route.fulfill({ json: {
    draft_id: draft.draft_id, base_version: 1, suite_version: 'packaging-v1', review_id: 'a'.repeat(64), cases: [],
  } }))
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await button('Черновики').click()
  await button('Открыть черновик').click()
  await button('Опубликовать').click()
  const box = page.getByRole('region', { name: 'Совместимость версий' })
  await expect(box).toBeVisible()
  await expect(box).toContainText('Количество упаковок')
  await expect(box).toContainText('Вес в граммах')
  await expect(box).toContainText('новый идентификатор')
  await expect(button('Подтвердить публикацию')).toBeEnabled()
  await audit(page, 'compatibility')
})
