import type { Field, FieldError, FormSchema } from '../api/types'

export const fieldTypes = {
  number_input: 'Целое число',
  date_picker: 'Дата',
  checkbox: 'Да или нет',
  text_input: 'Текст',
}

function hasExtra(object: object, allowed: string[]) {
  return Object.keys(object).some(key => !allowed.includes(key))
}

export function trimText(value: string) {
  // ECMAScript trim omits NEXT LINE (U+0085). Dart and Go include it.
  return value.replace(/^[\p{White_Space}\uFEFF]+|[\p{White_Space}\uFEFF]+$/gu, '')
}

function validTitle(value: string) {
  if (typeof value !== 'string') return false
  const title = trimText(value)
  return title !== '' && [...title].length <= 100
}

function validNumber(value: number) {
  return Number.isInteger(value) && Math.abs(value) <= 1_000_000
}

export function sources(fields: Field[], index: number) {
  return fields.slice(0, index).filter(other =>
    other?.type === 'checkbox' && other.required === true && !other.visible_if,
  )
}

export function schemaIssues(schema: FormSchema): FieldError[] {
  const issues: FieldError[] = []
  if (!schema || schema.schema_version !== 1 || !Array.isArray(schema.components) ||
    hasExtra(schema, ['title', 'components', 'schema_version'])) {
    return [{ path: '/schema', code: 'unsupported' }]
  }
  if (!validTitle(schema.title)) issues.push({ path: '/schema/title', code: 'invalid_title' })

  const fields = schema.components
  if (fields.length < 1 || fields.length > 30) {
    issues.push({ path: '/schema/components', code: 'field_count' })
  }
  const ids = new Set<string>()
  fields.forEach((field, index) => {
    const issue = (name: string, code: string) => {
      issues.push({ path: '/schema/components/' + index + '/' + name, code })
    }
    if (!field || !Object.hasOwn(fieldTypes, field.type)) {
      issue('type', 'unsupported')
      return
    }
    if (!validTitle(field.label)) issue('label', 'invalid_title')
    if (typeof field.id !== 'string' || !/^[a-z][a-z0-9_]{0,39}$/.test(field.id)) {
      issue('id', 'invalid_id')
    } else if (ids.has(field.id)) issue('id', 'duplicate_id')
    ids.add(field.id)
    if (typeof field.required !== 'boolean') issue('required', 'invalid_type')

    const keys = ['id', 'label', 'required', 'type', 'visible_if']
    if (field.type === 'number_input') {
      keys.push('min', 'max')
      if (!validNumber(field.min)) issue('min', 'invalid_bound')
      if (!validNumber(field.max)) issue('max', 'invalid_bound')
      if (field.min > field.max) issue('max', 'reversed_bounds')
    }
    if (field.type === 'text_input') {
      keys.push('max_length')
      if (!Number.isInteger(field.max_length) || field.max_length < 1 || field.max_length > 500) {
        issue('max_length', 'invalid_length')
      }
    }
    if (hasExtra(field, keys)) issue('type', 'unsupported')
    const rule = field.visible_if
    if (rule !== undefined && (!rule || typeof rule.equals !== 'boolean' ||
      hasExtra(rule, ['field', 'equals']) || !sources(fields, index).some(source => source.id === rule.field))) {
      issue('visible_if', 'invalid_condition')
    }
  })
  return issues
}
