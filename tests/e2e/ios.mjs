// The simulator can reach the host loopback. Keep the ephemeral database
// credentials off the Flutter command line and out of the compiled binary.
import { strict as assert } from 'node:assert'
import { spawn } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { createServer } from 'node:http'
import { mkdir, writeFile } from 'node:fs/promises'
import { once } from 'node:events'
import { join, resolve } from 'node:path'

const env = process.env
assert(env.COMPOSE_PROJECT_NAME?.startsWith('shelfflow-e2e-'))
assert(env.SIMULATOR_ID && env.DEMO_PASSWORD)
assert.equal(new URL(env.API_BASE_URL).hostname, '127.0.0.1')
const prefix = '/' + randomUUID() + '/'
const steps = ['setup', 'second', 'restore', 'journal', 'preview', 'label', 'rotate']
const screens = env.SHELFFLOW_SCREENSHOTS && resolve(env.SHELFFLOW_SCREENSHOTS)
const frames = new Set([
  'line7', 'line8', 'required-comment', 'line8-filled', 'line8-resume', 'line8-lost',
  'line8-done', 'line7-done', 'employee-journal', 'line9', 'phone-draft', 'phone-draft-ok',
  'label-input', 'label-check', 'start-offline', 'offline-filled', 'queue', 'synced-phone',
  'conflict', 'confirmed',
])
if (screens) await mkdir(screens, { recursive: true })
const server = createServer(async (req, res) => {
  res.setHeader('Cache-Control', 'no-store')
  // Write one bounded PNG at a time instead of tunnelling all screenshots
  // through the driver's final JSON response.
  if (screens && req.method === 'POST' && req.url.startsWith(prefix + 'frames/')) {
    const name = req.url.slice((prefix + 'frames/').length)
    const length = Number(req.headers['content-length'])
    if (!frames.delete(name) || req.headers['content-type'] !== 'image/png' ||
        !Number.isInteger(length) || length < 8 || length > 4 * 1024 * 1024) {
      res.writeHead(400).end()
      return
    }
    const chunks = []
    for await (const chunk of req) chunks.push(chunk)
    const bytes = Buffer.concat(chunks)
    if (!bytes.subarray(0, 8).equals(Buffer.from('89504e470d0a1a0a', 'hex'))) {
      res.writeHead(400).end()
      return
    }
    try {
      await writeFile(join(screens, name + '.png'), bytes)
      console.log('Captured', name, bytes.length, 'bytes')
      res.writeHead(204).end()
    } catch {
      res.writeHead(500).end()
    }
    return
  }
  if (req.method !== 'POST' || !steps.length || req.url !== prefix + steps[0]) {
    res.writeHead(404).end()
    return
  }
  const action = steps.shift()
  if (action === 'setup') {
    res.setHeader('Content-Type', 'application/json')
    res.end(JSON.stringify({
      base: env.API_BASE_URL, password: env.DEMO_PASSWORD, screenshots: Boolean(env.SHELFFLOW_SCREENSHOTS)
    }))
    return
  }
  const manager = spawn(process.execPath, ['tests/e2e/manager.mjs', action], {
    stdio: action === 'preview' ? ['ignore', 'pipe', 'inherit'] : 'inherit',
  })
  const chunks = []
  manager.stdout?.on('data', chunk => chunks.push(chunk))
  const [code] = await once(manager, 'close')
  res.writeHead(code === 0 ? 200 : 500).end(Buffer.concat(chunks))
})
server.listen(0, '127.0.0.1')
await once(server, 'listening')
try {
  const coordinator = 'http://127.0.0.1:' + server.address().port + prefix
  const flutterEnv = { ...env }
  for (const key of ['DEMO_PASSWORD', 'POSTGRES_PASSWORD', 'SERVICE_TOKEN', 'SHELFFLOW_EMPLOYEE_PASSWORD']) {
    delete flutterEnv[key]
  }
  delete flutterEnv.SHELFFLOW_SCREENSHOTS
  const driver = spawn('flutter', [
    'drive', '-d', env.SIMULATOR_ID, '--driver=test_driver/inspection.dart',
    '--target=integration_test/inspection_test.dart', '--dart-define=TEST_COORDINATOR=' + coordinator
  ], { cwd: 'apps/mobile', stdio: 'inherit', env: flutterEnv, timeout: 420000 })
  const [code] = await once(driver, 'exit')
  assert.equal(code, 0, 'Flutter driver failed')
  assert.equal(steps.length, 0, 'An expected manager action did not run')
  if (screens) assert.equal(frames.size, 0, 'Missing iPhone screenshots')
} finally {
  server.close()
}
