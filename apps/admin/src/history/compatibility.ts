import type { Field, FormSchema } from '../api/types'

export type Risk = 'type' | 'unit' | 'label' | 'required' | 'condition' | 'limit' | 'range' | 'removed'
export type Warning = { id: string; before?: Field; after?: Field; reasons: Risk[] }

const normalized = (label: string) => label.toLocaleLowerCase('ru').replaceAll('ё', 'е')
  .replace(/[?!.,;:()\s]+/gu, ' ').trim()

// Only explicit units are classified. Other label edits ask for a human check.
const units = [
  /^(г|гр|грамм(?:а|ов|ах)?|g)$/,
  /^(кг|килограмм(?:а|ов|ах)?|kg)$/,
  /^(л|литр(?:а|ов|ах)?|l)$/,
  /^(мл|миллилитр(?:а|ов|ах)?|ml)$/,
  /^(шт|штук(?:а|и|ах)?|единиц(?:а|ы|ах)?)$/,
  /^(уп|упак|упаков(?:ок|ка|ки|ках))$/,
  /^(короб(?:ок|ка|ки|ках))$/,
]

function unit(label: string) {
  const tokens = label.split(/[^\p{L}]+/u)
  return units.findIndex(rule => tokens.some(token => rule.test(token)))
}

function changed(before: Field, after: Field) {
  const reasons: Risk[] = []
  const a = normalized(before.label)
  const b = normalized(after.label)
  if (before.type !== after.type) {
    reasons.push('type')
  } else if (a !== b) {
    reasons.push(before.type === 'number_input' && unit(a) >= 0 && unit(b) >= 0 && unit(a) !== unit(b)
      ? 'unit' : 'label')
  }
  if (!before.required && after.required) reasons.push('required')
  // An answer can become mandatory for a previously hidden branch even when
  // the required flag itself is unchanged.
  if (before.required && after.required && before.visible_if &&
      (before.visible_if.field !== after.visible_if?.field ||
       before.visible_if.equals !== after.visible_if?.equals)) reasons.push('condition')
  if (before.type === 'number_input' && after.type === 'number_input' &&
      (after.min > before.min || after.max < before.max)) reasons.push('range')
  if (before.type === 'text_input' && after.type === 'text_input' &&
      after.max_length < before.max_length) reasons.push('limit')
  return reasons
}

export function compatibility(current: FormSchema | undefined, target: FormSchema): Warning[] {
  if (!current) return []
  const warnings: Warning[] = []
  const previous = new Map(current.components.map(field => [field.id, field]))
  for (const after of target.components) {
    const id = after.id
    const before = previous.get(id)
    previous.delete(id)
    const reasons: Risk[] = before ? changed(before, after) : after.required ? ['required'] : []
    if (reasons.length) warnings.push({ id, before, after, reasons })
  }
  for (const [id, before] of previous) {
    warnings.push({ id, before, reasons: ['removed'] })
  }
  return warnings
}
