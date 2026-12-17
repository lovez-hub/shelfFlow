import { expect, test } from 'vitest'
import type { Field, FormSchema } from '../src/api/types'
import { compare } from '../src/history/compare'

const date: Field = { type: 'date_picker', id: 'until', label: 'Годен до', required: true }
const number: Field = { type: 'number_input', id: 'qty', label: 'Количество', required: true, min: 1, max: 99 }
const old: FormSchema = { schema_version: 1, title: 'Молоко', components: [number, date] }

test('a different ID replaces a field, while a changed title or limit is an edit', () => {
  const next = { ...old, title: 'Сыр', components: [{ ...number, max: 666 }, { ...date, id: 'date' }] }
  expect(compare(old, next)).toMatchObject([
    { kind: 'changed', id: null, before: 'Молоко', after: 'Сыр' },
    { kind: 'changed', id: 'qty' },
    { kind: 'added', id: 'date' },
    { kind: 'removed', id: 'until' },
  ])
})

test('comparison ignores JSON object key order but detects reordered fields and rules', () => {
  const choice: Field = { type: 'checkbox', id: 'choice', label: 'Выбор', required: true }
  const first = { ...old, components: [choice, { ...date, visible_if: { field: 'choice', equals: true } }] }
  const flipped = { ...first, components: [choice, { ...date, visible_if: { equals: false, field: 'choice' } }] }
  expect(compare(first, flipped)).toMatchObject([{ kind: 'changed', id: 'until' }])
  expect(compare(old, { ...old, components: [date, number] })).toMatchObject([
    { kind: 'changed', id: 'until' }, { kind: 'changed', id: 'qty' },
  ])
  expect(compare(old, { ...old, components: [number, { required: true, label: 'Годен до', type: 'date_picker', id: 'until' }] })).toEqual([])
})
