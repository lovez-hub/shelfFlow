import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { expect, test } from 'vitest'
import { CompatibilityNotes } from '../src/history/CompatibilityNotes'
import type { Field, FormSchema } from '../src/api/types'
import { compatibility } from '../src/history/compatibility'
import { draftCode } from '../src/editor/draftCode'
import { barcodeFields } from '../src/editor/fields'

const quantity: Field = { type: 'number_input', id: 'quantity', label: 'Количество упаковок', min: 1, max: 100, required: true }
const comment: Field = { type: 'text_input', id: 'note', label: 'Комментарий', required: false, max_length: 120 }
const form = (...components: Field[]): FormSchema => ({ schema_version: 1, title: 'Поставка', components })

test('changing a unit or type on the same identifier keeps both meanings in the warning', () => {
  const weight = { ...quantity, label: 'Вес в граммах' }
  const changed = compatibility(form(quantity), form(weight))
  expect(changed).toEqual([{ id: 'quantity', before: quantity, after: weight, reasons: ['unit'] }])
  expect(compatibility(form(quantity), form({ ...comment, id: 'quantity' }))[0].reasons).toContain('type')
  expect(compatibility(form(comment), form({ ...comment, label: 'Партия' }))[0].reasons).toContain('label')
})

test('units are distinguished even when the kind of measure stays the same', () => {
  for (const [a, b] of [['Вес, г', 'Вес, кг'], ['Объём (л)', 'Объем в мл'], ['Шт.', 'Упаковок']]) {
    expect(compatibility(form({ ...quantity, label: a }), form({ ...quantity, label: b }))[0].reasons).toEqual(['unit'])
  }
})

test('no alert for the first version, reorder, typography, wider input or optional additions', () => {
  expect(compatibility(undefined, form(quantity))).toEqual([])
  expect(compatibility(form(quantity, comment), form(
    { ...comment, max_length: 250 }, { ...quantity, label: '  количество   УПАКОВОК? ', min: 0, max: 1000 },
    { ...comment, id: 'batch' },
  ))).toEqual([])
})

test('collects concrete risks once per field and compares in the restore direction', () => {
  const target = form({ ...comment, required: true, max_length: 45 }, { ...quantity, id: 'n' })
  const before = form(quantity, comment)
  expect(compatibility(before, target).map(item => [item.id, item.reasons])).toEqual([
    ['note', ['required', 'limit']], ['n', ['required']], ['quantity', ['removed']],
  ])
  expect(compatibility(target, before).map(item => item.id)).toEqual(['quantity', 'n'])
  expect(compatibility(before, form({ ...quantity, max: 80 }, comment))[0].reasons).toEqual(['range'])
})

test('a required answer on a previously hidden branch is explained in the publication direction', () => {
  const box: Field = { type: 'checkbox', id: 'damaged', label: 'Есть повреждение', required: true }
  const always = { ...comment, required: true }
  const rule = (equals: boolean) => ({ ...always, visible_if: { field: 'damaged', equals } })
  const current = form(box, rule(true))
  for (const [next, message] of [[always, 'при любом ответе'], [rule(false), 'если damaged = Нет']] as const) {
    const target = form(box, next)
    expect(compatibility(current, target)).toEqual([
      { id: 'note', before: rule(true), after: next, reasons: ['condition'] },
    ])
    const output = renderToStaticMarkup(createElement(CompatibilityNotes, { current, target }))
    expect(output).toContain('если damaged = Да')
    expect(output).toContain(message)
  }
  expect(compatibility(current, form(box, rule(true)))).toEqual([])
  expect(compatibility(form(box, always), current)).toEqual([])
  expect(compatibility(current, form(box, comment))).toEqual([])
})

test('preset maps a GTIN to optional text, handles the expiration date and never shadows an ID', () => {
  expect(barcodeFields([])).toMatchObject([
    { type: 'text_input', id: 'gtin', max_length: 14, required: false },
    { type: 'date_picker', id: 'expires_on' },
  ])
  expect(barcodeFields([{ ...quantity, id: 'gtin' }, { ...quantity, id: 'expires_on' }])).toEqual([])
})

test('preview codes are a fixed local protocol, without an origin or any user or session data', () => {
  const id = 'fc49859c-8854-4216-b06a-b90ba16f28a0'
  expect(draftCode('dairy', id)).toBe('shelfflow:preview:1:dairy:' + id)
  expect(draftCode('dairy', id + '?token=extra')).toBeNull()
  expect(draftCode('https://example.invalid', id)).toBeNull()
})
