import { useId } from 'react'
import { TriangleAlert } from 'lucide-react'
import type { Field, FormSchema } from '../api/types'
import { fieldTypes } from '../editor/schema'
import { compatibility, type Risk, type Warning } from './compatibility'
import './compatibility.css'

const explanation: Record<Risk, string> = {
  unit: 'Изменилась единица измерения',
  type: 'Изменился тип ответа',
  label: 'Проверьте смысл новой подписи',
  range: 'Сужен диапазон',
  limit: 'Сокращена длина ответа',
  required: 'Теперь ответ обязателен',
  condition: 'Изменилось условие обязательного ответа',
  removed: 'Поле удаляется',
}

function describe(field: Field, reasons: Risk[]) {
  const parts = ['«' + field.label + '»']
  if (reasons.includes('type')) parts.push(fieldTypes[field.type])
  if (reasons.includes('range') && field.type === 'number_input') parts.push('от ' + field.min + ' до ' + field.max)
  if (reasons.includes('limit') && field.type === 'text_input') parts.push('до ' + field.max_length + ' симв.')
  if (reasons.includes('required') || reasons.includes('condition')) {
    if (field.visible_if) {
      parts.push('если ' + field.visible_if.field + ' = ' + (field.visible_if.equals ? 'Да' : 'Нет'))
    } else if (reasons.includes('condition')) {
      parts.push('при любом ответе')
    }
  }
  return parts.join(', ')
}

function RiskDetail({ item }: { item: Warning }) {
  const { before, after, reasons } = item
  const compare = before && after && reasons.some(reason => reason !== 'required')
  return <li>
    <div><code>{item.id}</code> <strong>{reasons.map(reason => explanation[reason]).join('. ')}</strong></div>
    <p>{compare && <>Было {describe(before, reasons)}. Станет </>}
      {after ? describe(after, reasons) : before && describe(before, reasons)}</p>
  </li>
}

export function CompatibilityNotes({ current, target }: { current?: FormSchema; target: FormSchema }) {
  const id = useId()
  const warnings = compatibility(current, target)
  if (!warnings.length) return null
  const reused = warnings.some(item => item.reasons.some(reason => ['unit', 'type', 'label'].includes(reason)))
  return <section className="compatibility" aria-labelledby={id}>
    <h3 id={id}><TriangleAlert aria-hidden="true" size={19} />Совместимость версий</h3>
    <ul>{warnings.map(item => <RiskDetail key={item.id} item={item} />)}</ul>
    <p>{reused
      ? 'Если смысл изменился, задайте новый идентификатор. Иначе в отчётах можно смешать разные ответы.'
      : 'Проверьте новые требования к ответам. Начатые проверки сохранят свою версию.'}</p>
  </section>
}
