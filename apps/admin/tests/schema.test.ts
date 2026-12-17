import { readFileSync } from 'node:fs'
import { expect, test } from 'vitest'
import type { FormSchema } from '../src/api/types'
import { schemaIssues } from '../src/editor/schema'

type SchemaCase = { name: string; valid: boolean; schema: FormSchema }
const cases: SchemaCase[] = JSON.parse(readFileSync('../../contracts/cases/schemas.json', 'utf8'))
test.each(cases)('shared schema — $name', ({ schema, valid }) => {
  expect(schemaIssues(schema).length === 0).toBe(valid)
})
