// Capture the provisioned dashboard on the isolated stack, after its query checks.
import { strict as assert } from 'node:assert'
import { mkdir } from 'node:fs/promises'
import { createRequire } from 'node:module'
import { join } from 'node:path'

const require = createRequire(new URL('../../apps/admin/package.json', import.meta.url))
const { chromium, expect } = require('@playwright/test')
const env = process.env
assert(env.COMPOSE_PROJECT_NAME?.startsWith('shelfflow-e2e-monitor-'))
const base = new URL(env.GRAFANA_URL)
assert.equal(base.hostname, '127.0.0.1')
const browser = await chromium.launch({ channel: env.PLAYWRIGHT_CHANNEL })
try {
  const page = await browser.newPage({ viewport: { width: 1680, height: 1100 }, locale: 'ru-RU' })
  const login = await page.request.post(new URL('/login', base).href, {
    data: { user: 'shelfflow', password: env.GRAFANA_LOGIN_PASSWORD },
  })
  assert.equal(login.status(), 200)
  const dashboard = new URL('/d/shelfflow/receiving?orgId=1&kiosk&from=now-1m&to=now&theme=light', base)
  await page.goto(dashboard.href)
  await expect(page.getByText('Публикации и откаты', { exact: true }).first()).toBeVisible({ timeout: 20000 })
  await expect(page.getByText('Доступен', { exact: true }).first()).toBeVisible()
  await page.evaluate(() => document.fonts.ready)
  const labels = page.getByText('Принято', { exact: true })
  await expect(labels).toHaveCount(2)
  await expect.poll(() => labels.evaluateAll(nodes => nodes.every(node =>
    node.getBoundingClientRect().height >= 12 && node.getBoundingClientRect().width >= 40,
  ))).toBe(true)
  await mkdir(env.SHELFFLOW_SCREENSHOTS, { recursive: true })
  await page.screenshot({ path: join(env.SHELFFLOW_SCREENSHOTS, 'monitoring.png'), animations: 'disabled' })
} finally {
  await browser.close()
}
