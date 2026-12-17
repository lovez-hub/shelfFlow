import type { Answers, Field, FieldError, FormSchema } from '../api/types'
import { trimText } from '../editor/schema'

export function isVisible(field: Field, answers: Record<string, unknown>) {
  const rule = field.visible_if
  return !rule || (Object.hasOwn(answers, rule.field) && answers[rule.field] === rule.equals)
}

function validDate(value: string) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || value.startsWith('0000')) return false
  const date = new Date(value + 'T00:00:00Z')
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value
}

function checkValue(field: Field, value: unknown) {
  switch (field.type) {
    case 'checkbox':
      if (typeof value !== 'boolean') return 'invalid_type'
      break
    case 'number_input':
      if (typeof value !== 'number' || !Number.isInteger(value)) return 'invalid_type'
      if (value < field.min || value > field.max) return 'out_of_range'
      break
    case 'text_input':
      if (typeof value !== 'string') return 'invalid_type'
      if (!trimText(value) && field.required) return 'required'
      if ([...trimText(value)].length > field.max_length) return 'too_long'
      break
    case 'date_picker':
      if (typeof value !== 'string') return 'invalid_type'
      if (!validDate(value)) return 'invalid_date'
  }
}

export function checkAnswers(schema: FormSchema, answers: Record<string, unknown>) {
  const visible: string[] = []
  const errors: FieldError[] = []
  const issue = (id: string, code: string) => {
    const key = id.replaceAll('~', '~0').replaceAll('/', '~1')
    errors.push({ path: '/answers/' + key, code })
  }

  for (const field of schema.components) {
    const exists = Object.hasOwn(answers, field.id)
    if (!isVisible(field, answers)) {
      if (exists) issue(field.id, 'hidden')
      continue
    }
    visible.push(field.id)
    if (!exists) {
      if (field.required) issue(field.id, 'required')
      continue
    }
    const code = checkValue(field, answers[field.id])
    if (code) issue(field.id, code)
  }
  for (const id of Object.keys(answers)) {
    if (!schema.components.some(field => field.id === id)) issue(id, 'unknown')
  }
  return { visible, errors }
}

export function setAnswer(schema: FormSchema, answers: Answers, key: string, value: Answers[string] | undefined) {
  const next = { ...answers }
  if (value === undefined || value === '') delete next[key]
  else next[key] = value
  for (const field of schema.components) {
    if (!isVisible(field, next)) delete next[field.id]
  }
  return next
}
