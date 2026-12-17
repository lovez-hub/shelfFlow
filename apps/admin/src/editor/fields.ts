import type { Field, FormKey, FormSchema } from '../api/types'
import { sources } from './schema'

export function initialForm(key: FormKey, title: string): FormSchema {
  const components: Field[] = key === 'dairy' ? [
    { type: 'number_input', id: 'quantity', label: 'Количество упаковок', required: true, min: 1, max: 9999 },
    { type: 'date_picker', id: 'expires_on', label: 'Годен до', required: true },
  ] : [
    { type: 'number_input', id: 'weight_g', label: 'Вес в граммах', required: true, min: 1, max: 1_000_000 },
    { type: 'checkbox', id: 'damaged', label: 'Есть повреждения', required: true },
  ]
  return { schema_version: 1, title, components }
}

export type Edit = 'up' | 'down' | 'remove' | Field

export function edit(current: Field[], index: number, action: Edit) {
  let fields = current.slice()
  let selected = index
  if (action === 'remove') {
    fields.splice(index, 1)
    selected = Math.max(0, Math.min(index, fields.length - 1))
  } else if (action === 'up' || action === 'down') {
    selected = index + (action === 'up' ? -1 : 1)
    fields.splice(selected, 0, ...fields.splice(index, 1))
  } else {
    const previous = current[index]
    if (previous.type === 'checkbox' && previous.id !== action.id) {
      const collision = fields.some(field => field.type === 'checkbox' && field.id === action.id)
      if (collision && fields.some(field => field.visible_if?.field === previous.id || field.visible_if?.field === action.id)) {
        return { duplicate: true }
      }
      fields = fields.map(field => field.visible_if?.field === previous.id
        ? { ...field, visible_if: { ...field.visible_if, field: action.id } }
        : field)
    }
    fields[index] = action
  }
  const orphan = fields.find((field, i) => field.visible_if &&
    !sources(fields, i).some(source => source.id === field.visible_if?.field))
  if (orphan) return { blockedBy: orphan.label || orphan.id }
  return { fields, selected }
}

const defaults: Record<Field['type'], Field> = {
  number_input: { type: 'number_input', id: 'quantity', label: 'Количество', required: true, min: 1, max: 9999 },
  date_picker: { type: 'date_picker', id: 'date', label: 'Дата', required: true },
  checkbox: { type: 'checkbox', id: 'damaged', label: 'Упаковка повреждена', required: true },
  text_input: { type: 'text_input', id: 'comment', label: 'Комментарий', required: true, max_length: 240 },
}

export function newField(type: Field['type'], fields: Field[], previous?: Field): Field {
  const template = defaults[type]
  let id = template.id
  let number = 2
  while (fields.some(field => field.id === id)) id = template.id + '_' + number++
  if (!previous) return { ...template, id }
  const { label, required, visible_if } = previous
  return { ...template, id, label, required, visible_if }
}

export function barcodeFields(fields: Field[]) {
  const options: Field[] = [
    { type: 'text_input', id: 'gtin', label: 'Код товара GTIN', required: false, max_length: 14 },
    { type: 'date_picker', id: 'expires_on', label: 'Годен до', required: false },
  ]
  return options.filter(option => !fields.some(field => field.id === option.id))
}
