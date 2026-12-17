import react from '@vitejs/plugin-react'
import { defineConfig } from 'vitest/config'

export default defineConfig({
  plugins: [react()],
  server: { proxy: { '/api/v1': 'http://localhost:8080' } },
  test: { include: ['tests/**/*.test.ts'] },
})
