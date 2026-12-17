import type { Field, FormSchema } from '../api/types'
import { fieldTypes } from '../editor/schema'

export type Change = {
  kind: 'added' | 'removed' | 'changed'
  id: string | null
  before?: string
  after?: string
}

export function describe(field: Field) {
  const parts: string[] = [fieldTypes[field.type], field.required ? 'обязательное' : 'необязательное']
  if (field.type === 'number_input') parts.push('от ' + field.min + ' до ' + field.max)
  if (field.type === 'text_input') parts.push('до ' + field.max_length + ' симв.')
  if (field.visible_if) {
    parts.push('если ' + field.visible_if.field + ' = ' + (field.visible_if.equals ? 'Да' : 'Нет'))
  }
  return parts.join(', ')
}

function fieldText(field: Field, index: number) {
  return (index + 1) + '. «' + field.label + '» — ' + describe(field)
}

export function compare(current: FormSchema | undefined, target: FormSchema): Change[] {
  const changes: Change[] = []
  if (current && current.title !== target.title) {
    changes.push({ kind: 'changed', id: null, before: current.title, after: target.title })
  }
  const old = current?.components ?? []
  target.components.forEach((field, index) => {
    const id = field.id
    const previous = old.findIndex(item => item.id === id)
    const after = fieldText(field, index)
    if (previous < 0) {
      changes.push({ kind: 'added', id, after })
    } else {
      const before = fieldText(old[previous], previous)
      if (before !== after) changes.push({ kind: 'changed', id, before, after })
    }
  })
  old.forEach((field, index) => {
    if (!target.components.some(item => item.id === field.id)) {
      changes.push({ kind: 'removed', id: field.id, before: fieldText(field, index) })
    }
  })
  return changes
}
