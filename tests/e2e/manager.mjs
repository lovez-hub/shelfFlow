// Use the checked-in Playwright version from the admin package. No route mocks.
import { createRequire } from 'node:module'
import { mkdir } from 'node:fs/promises'
import { strict as assert } from 'node:assert'
import { join } from 'node:path'

const require = createRequire(new URL('../../apps/admin/package.json', import.meta.url))
const { chromium, expect } = require('@playwright/test')
const command = process.argv[2]
const snapshots = process.env.SHELFFLOW_SCREENSHOTS
let previewImage
if (['preview', 'label', 'rotate', 'verify-offline'].includes(command)) {
  assert(process.env.COMPOSE_PROJECT_NAME?.startsWith('shelfflow-e2e-'))
}
const base = new URL(process.env.ADMIN_URL)
assert(['localhost', '127.0.0.1'].includes(base.hostname))
assert(process.env.DEMO_PASSWORD)
const browser = await chromium.launch({ channel: process.env.PLAYWRIGHT_CHANNEL })
const page = await browser.newPage({ locale: 'ru-RU', viewport: { width: 1440, height: 900 } })
const button = name => page.getByRole('button', { name, exact: true })
const dialog = page.getByRole('dialog')
const errors = []
page.on('pageerror', error => errors.push(error.message))
page.setDefaultTimeout(7500)

async function capture(name) {
  if (!snapshots) return
  await mkdir(snapshots, { recursive: true })
  await page.evaluate(() => document.fonts.ready)
  const modal = await dialog.isVisible()
  await page.screenshot({ path: join(snapshots, name + '.png'), fullPage: !modal || await page.locator('.inspection-panel').isVisible(), animations: 'disabled' })
  if (modal) await dialog.screenshot({ path: join(snapshots, name + '-dialog.png'), animations: 'disabled' })
}

async function publishException() {
  await button('Формы').click()
  await page.getByRole('article', { name: 'Овощи' }).getByRole('button', { name: 'Создать форму' }).click()
  await button('Добавить поле').click()
  await dialog.getByRole('button', { name: 'Текст' }).click()
  await page.getByLabel('Условие показа').selectOption({ label: 'Есть повреждения' })
  await page.getByLabel('Показывать при ответе').selectOption('false')
  await button('Сохранить черновик').click()
  await button('Опубликовать').click()
  await expect(dialog).toContainText('Совпало 1 из 4')
  await button('Указать причину').click()
  const explanation = 'Поставщику нужен комментарий к целым упаковкам для сверки возвратов.'
  await page.getByLabel('Причина выпуска').fill(explanation)
  const release = button('Выпустить с расхождениями')
  await expect(release).toBeDisabled()
  await page.getByRole('checkbox', { name: /Подтверждаю выпуск/ }).check()
  await expect(release).toBeEnabled()
  if (snapshots) {
    await page.getByRole('dialog', { name: 'Подтвердить выпуск v1' }).screenshot({
      path: join(snapshots, 'override-confirmation.png'), animations: 'disabled',
    })
  }
  await release.click()
  await expect(page.getByText('Опубликована версия 1', { exact: false })).toBeVisible()
  await button('История версий').click()
  await button('Открыть версию 1').click()
  await expect(dialog).toContainText(explanation)
  await expect(dialog).toContainText('3 расхождения')
  await capture('override-record')
  await page.keyboard.press('Escape')
}

async function publish(version) {
  if (version === 2) await page.getByLabel('Показывать при ответе').selectOption('false')
  await button('Сохранить черновик').click()
  await button('Опубликовать').click()
  if (version === 2) {
    await expect(dialog).toContainText('Совпало 1 из 4')
    await capture('review-mismatch')
    await button('Указать причину').click()
    await expect(button('Выпустить с расхождениями')).toBeDisabled()
    await page.keyboard.press('Escape')
    await button('Сменить на «Да»').click()
    await expect(dialog).toContainText('Совпало 4 из 4')
  } else {
    await expect(dialog).toContainText('Публикация формы')
  }
  await expect(button('Подтвердить публикацию')).toBeEnabled()
  await capture('publish-v' + version)
  const response = page.waitForResponse(r => r.url().includes('/releases/') && r.request().method() === 'PUT')
  await button('Подтвердить публикацию').click()
  const release = await response
  assert.equal(release.status(), 201)
  const json = await release.json()
  assert.equal(json.version, version)
  if (version === 2) {
    assert.equal(json.review.cases.length, 4)
    assert(json.review.cases.every(c => c.matches))
    assert.equal(json.review.override_reason, undefined)
  }
  assert.deepEqual(json.schema.components.map(field => field.id), version === 1
    ? ['quantity', 'expires_on'] : ['quantity', 'expires_on', 'damaged', 'comment'])
  await expect(page.getByText('Версия ' + version, { exact: true }).first()).toBeVisible()
  await capture('editor-v' + version)
}

try {
  await page.goto(base.href)
  await page.getByLabel('Логин').fill('other-manager')
  await page.getByLabel('Пароль', { exact: true }).fill(process.env.DEMO_PASSWORD)
  await button('Войти').click()
  const category = page.getByRole('article', { name: 'Молочная продукция' })
  await expect(category).toBeVisible()
  if (command === 'first') {
    await capture('forms')
    await category.getByRole('button', { name: 'Создать форму' }).click()
    await publish(1)
  } else if (command === 'second') {
    await category.getByRole('button', { name: 'Открыть' }).click()
    for (const type of ['Да или нет', 'Текст']) {
      await button('Добавить поле').click()
      await dialog.getByRole('button', { name: type }).click()
    }
    await page.getByLabel('Условие показа').selectOption({ label: 'Упаковка повреждена' })
    await capture('new-fields')
    await button('Предпросмотр').click()
    await dialog.getByLabel(/Количество упаковок/).fill('8')
    await dialog.getByLabel(/Годен до/).fill('2026-12-23')
    await dialog.getByRole('radio', { name: 'Да' }).click()
    await button('Проверить').click()
    const comment = dialog.getByLabel(/Комментарий/)
    await expect(comment).toBeFocused()
    await capture('preview')
    await comment.fill('Помят угол коробки')
    await dialog.getByRole('radio', { name: 'Нет' }).click()
    await expect(comment).toBeHidden()
    await page.keyboard.press('Escape')
    await publish(2)
  } else if (command === 'restore') {
    await category.getByRole('button', { name: 'Открыть', exact: true }).click()
    await button('История версий').click()
    await button('Открыть версию 1').click()
    await dialog.getByLabel('Причина восстановления').fill('Уточнить формулировку вопроса об упаковке')
    await capture('restore')
    await button('Восстановить как версию 3').click()
    await expect(page.getByText('Версия 3', { exact: true }).first()).toBeVisible()
    await capture('restored')
  } else if (command === 'preview') {
    await category.getByRole('button', { name: 'Открыть', exact: true }).click()
    await expect(button('На телефоне')).toBeDisabled()
    const label = page.getByLabel('Подпись', { exact: true })
    await label.fill('Вес в граммах')
    await button('Сохранить черновик').click()
    await button('Опубликовать').click()
    await expect(dialog).toContainText('Изменилась единица измерения')
    await expect(dialog).toContainText('новый идентификатор')
    await capture('compatibility')
    await page.keyboard.press('Escape')
    await label.fill('Количество упаковок')
    await button('Добавить поле').click()
    await button('Код товара GTIN').click()
    await expect(button('На телефоне')).toBeDisabled()
    await button('Сохранить черновик').click()
    await button('На телефоне').click()
    await capture('phone-code')
    previewImage = await dialog.getByRole('img', { name: 'QR-код черновика' }).screenshot()
    await page.keyboard.press('Escape')
  } else if (command === 'label') {
    await category.getByRole('button', { name: 'Открыть', exact: true }).click()
    await button('Черновики').click()
    await button('Открыть черновик').first().click()
    await expect(page.getByText('Код товара GTIN', { exact: false }).first()).toBeVisible()
    await button('Опубликовать').click()
    await expect(dialog).toContainText('Сравнение с версией 3')
    await button('Подтвердить публикацию').click()
    await expect(page.getByText('Версия 4', { exact: true }).first()).toBeVisible()
    await capture('version-four')
  } else if (command === 'rotate') {
    await category.getByRole('button', { name: 'Открыть', exact: true }).click()
    await button('История версий').click()
    await button('Открыть версию 3').click()
    await expect(dialog).toContainText('Поле удаляется')
    await dialog.getByLabel('Причина восстановления').fill('Вернуть короткую форму для новой смены')
    await capture('restore-with-warning')
    await button('Восстановить как версию 5').click()
    await expect(page.getByText('Версия 5', { exact: true }).first()).toBeVisible()
    await capture('version-five')
  } else if (command === 'verify-offline') {
    await button('Журнал').click()
    await page.getByLabel('Поставка', { exact: true }).fill('SF-205')
    await page.getByLabel('Статус', { exact: true }).selectOption('completed')
    await button('Применить').click()
    await expect(page.locator('tbody tr')).toHaveCount(2)
    for (const [line, amount] of [[10, '4'], [11, '15']]) {
      await button('Открыть проверку SF-205, строка ' + line).click()
      await expect(dialog).toContainText('Версия 4')
      await expect(dialog.getByText(amount, { exact: true })).toBeVisible()
      await expect(dialog).toContainText('04601234567893')
      if (line === 11) await capture('synced-line')
      await page.keyboard.press('Escape')
    }
    await capture('synced-journal')
  } else if (command === 'journal') {
    await button('Журнал').click()
    await page.getByLabel('Поставка', { exact: true }).fill('SF-204')
    await page.getByLabel('Категория', { exact: true }).selectOption('dairy')
    await page.getByLabel('Статус', { exact: true }).selectOption('completed')
    await button('Применить').click()
    await expect(page.locator('tbody tr')).toHaveCount(2)
    await capture('journal')
    for (const [line, version, quantity] of [[7, 1, '12'], [8, 2, '8']]) {
      await button('Открыть проверку SF-204, строка ' + line).click()
      await expect(dialog).toContainText('Версия ' + version)
      await expect(dialog.getByText('Количество упаковок', { exact: true })).toBeVisible()
      await expect(dialog.getByText(quantity, { exact: true })).toBeVisible()
      await expect(dialog.locator('dd')).toHaveCount(version === 1 ? 2 : 4)
      if (version === 2) await expect(dialog).toContainText('Помят угол коробки')
      if (version === 1) {
        await expect(dialog).toContainText('Этого вопроса не было')
        await expect(button('Отметить как просмотренное')).toHaveCount(0)
      }
      await capture('result-v' + version)
      await page.keyboard.press('Escape')
    }
    if (process.env.COMPOSE_PROJECT_NAME?.startsWith('shelfflow-e2e-')) {
      await page.getByLabel('Статус', { exact: true }).selectOption('')
      await button('Применить').click()
      await expect(page.locator('tbody tr')).toHaveCount(3)
      await expect(button('Все · 3')).toBeVisible()
      await button('Повреждены · 1').click()
      await expect(page.locator('tbody tr')).toHaveCount(1)
      await button('Открыть проверку SF-204, строка 8').click()
      await expect(dialog).toContainText('Помят угол коробки')
      await capture('damage')
      const writing = page.waitForResponse(r => r.url().endsWith('/acknowledgement') && r.request().method() === 'PUT')
      await button('Отметить как просмотренное').click()
      assert.equal((await writing).status(), 201)
      await expect(dialog).toContainText('Менеджер ознакомился')
      await expect(dialog).toContainText('Помят угол коробки')
      await expect(page.locator('tbody')).toContainText('Просмотрено')
      await capture('acknowledged')
      await page.keyboard.press('Escape')
      await page.getByRole('button', { name: /^Все/ }).click()
      await expect(page.locator('tbody tr')).toHaveCount(3)
      await button('Открыть проверку SF-204, строка 8').click()
      await expect(dialog).toContainText('Менеджер ознакомился')
      await expect(dialog.locator('dd')).toHaveCount(4)
      await expect(button('Отметить как просмотренное')).toHaveCount(0)
      await capture('journal-reviewed')
      await page.keyboard.press('Escape')
      await publishException()
    }
  } else {
    throw new Error('Unknown manager action')
  }
  await button('Выйти').click()
  await expect(page.getByLabel('Логин')).toHaveValue('')
  assert.deepEqual(errors, [])
  if (previewImage) process.stdout.write(previewImage.toString('base64'))
  else console.log('Manager UI passed:', command)
} finally {
  await browser.close()
}
