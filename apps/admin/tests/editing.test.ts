import { expect, test } from 'vitest'
import type { Field } from '../src/api/types'
import { edit, initialForm, newField } from '../src/editor/fields'

const damaged: Field = { type: 'checkbox', id: 'damaged', label: 'Повреждение', required: true }
const comment: Field = {
  type: 'text_input', id: 'comment', label: 'Комментарий', required: true,
  max_length: 240, visible_if: { field: 'damaged', equals: true },
}

test('removing, moving or weakening a condition source reports the affected field', () => {
  const fields = [damaged, comment]
  expect(edit(fields, 0, 'remove')).toEqual({ blockedBy: 'Комментарий' })
  expect(edit(fields, 0, 'down')).toEqual({ blockedBy: 'Комментарий' })
  expect(edit(fields, 1, 'up')).toEqual({ blockedBy: 'Комментарий' })
  expect(edit(fields, 0, { ...damaged, required: false })).toEqual({ blockedBy: 'Комментарий' })
  expect(edit(fields, 1, 'remove')).toEqual({ fields: [damaged], selected: 0 })
})

test('renaming a source preserves all references, including equals false', () => {
  const no = { ...comment, id: 'ok', visible_if: { field: 'damaged', equals: false } }
  const renamed = { ...damaged, id: 'broken' }
  expect(edit([damaged, comment, no], 0, renamed)).toEqual({
    fields: [
      renamed,
      { ...comment, visible_if: { field: 'broken', equals: true } },
      { ...no, visible_if: { field: 'broken', equals: false } },
    ],
    selected: 0,
  })
})

test('new forms start with category-specific required fields and independent limits', () => {
  expect(initialForm('dairy', 'Молочная продукция').components).toMatchObject([
    { type: 'number_input', id: 'quantity', min: 1, max: 9999, required: true },
    { type: 'date_picker', id: 'expires_on', required: true },
  ])
  expect(initialForm('produce', 'Овощи').components).toMatchObject([
    { type: 'number_input', id: 'weight_g', min: 1, max: 1000000, required: true },
    { type: 'checkbox', id: 'damaged', required: true },
  ])
})

test('changing component type proposes a fresh ID without carrying stale numeric constraints', () => {
  const existing: Field = { type: 'number_input', id: 'value', label: 'Описание', required: false, min: 0, max: 1 }
  const created = newField('text_input', [comment, existing], existing)
  expect(created.id).not.toBe('value')
  expect(created.id).not.toBe('comment')
  expect(created).toMatchObject({ type: 'text_input', label: 'Описание', required: false, max_length: 240 })
  expect(created).not.toHaveProperty('min')
  expect(created).not.toHaveProperty('max')
})

test('two referenced checkbox identifiers cannot be merged while renaming', () => {
  const inspected = { ...damaged, id: 'checked', label: 'Проверено' }
  const checkNote = { ...comment, id: 'check_note', visible_if: { field: 'checked', equals: true } }
  expect(edit([damaged, inspected, comment, checkNote], 0, { ...damaged, id: 'checked' })).toEqual({ duplicate: true })
})
