import { Check, CircleAlert, CircleCheck, ChevronRight, Smartphone } from 'lucide-react'
import { useRef, useState } from 'react'
import type { Draft, DraftReview, FormSchema, ReviewCase } from '../api/types'
import { consequence, expected, titles } from './ReviewRecord'

function sample(value: string | boolean | number | undefined, date: boolean) {
  if (typeof value === 'boolean') return value ? 'Да' : 'Нет'
  if (value === undefined) return 'Нет ответа'
  return date ? String(value).split('-').reverse().join('.') : value
}

function EmployeePreview({ item, draft, index }: { item: ReviewCase; draft: Draft; index: number }) {
  const fields = draft.schema.components.filter(field => item.visible.includes(field.id))
  return <section className="review-phone" aria-label="Экран сотрудника">
    <div className="review-row"><span><Smartphone /> Предпросмотр</span><small>Пример {index + 1}</small></div>
    <div className="review-ticket">
      <div className="review-row"><strong>SF-204</strong><span aria-hidden="true" /></div>
      <div className="review-row">Строка 8 <b>Версия {draft.base_version + 1}</b></div>
    </div>
    <h3>{draft.schema.title}</h3>
    <dl>{fields.map(field => {
      const value = Object.hasOwn(item.answers, field.id) ? item.answers[field.id] : undefined
      const invalid = item.errors.some(error => error.path === '/answers/' + field.id)
      return <div key={field.id} className={field.type === 'checkbox' || field.type === 'text_input' ? 'full' : ''}>
        <dt>{field.label}{field.required && <span className="required">&nbsp;*</span>}</dt>
        <dd className={field.type === 'checkbox' ? 'review-bool' : invalid ? 'invalid' : undefined}>
          {field.type === 'checkbox' ? [true, false].map(option =>
            <span className={option === value ? 'chosen' : undefined} key={String(option)}>
              {value === option && <Check aria-label="Выбрано" />}{option ? 'Да' : 'Нет'}
            </span>) : sample(value, field.type === 'date_picker')}
        </dd>
      </div>
    })}</dl>
    <div className={'review-summary' + (item.matches ? '' : ' mismatch')} aria-live="polite">
      <strong>{item.matches ? 'Правило выполнено' : consequence(item, draft.schema)}</strong>
      <p>{item.matches ? expected[item.name] : 'По правилу ' + expected[item.name][0].toLowerCase() + expected[item.name].slice(1)}.</p>
    </div>
  </section>
}

type ScenarioProps = {
  draft: Draft
  review: DraftReview
  busy: boolean
  changeRule: (next: FormSchema) => void
}

export function Scenarios({ draft, review, busy, changeRule }: ScenarioProps) {
  const cases = review.cases
  const matched = cases.filter(item => item.matches).length
  const [index, setIndex] = useState(() => {
    const first = cases.findIndex(c => !c.matches)
    if (cases[2] && (first < 0 || !cases[2].matches)) return 2
    return Math.max(first, 0)
  })
  const preview = useRef<HTMLDivElement>(null)
  const rule = draft.schema.components.find(f => f.id === 'comment' && f.type === 'text_input')?.visible_if
  const question = draft.schema.components.find(f => f.id === 'damaged')
  const canSwitch = rule?.field === 'damaged'
  function change(equals: boolean) {
    if (!canSwitch || rule.equals === equals || busy) return
    const components = draft.schema.components.map(field => field.id === 'comment'
      ? { ...field, visible_if: { field: 'damaged', equals } } : field)
    changeRule({ ...draft.schema, components })
  }

  return <div className="review-grid">
    <section className="review-list" aria-label="Примеры приёмки">
      <div className="review-row"><h3>{draft.schema.title}</h3><span className="badge">Черновик v{draft.base_version + 1}</span></div>
      {canSwitch && <div>
        <div className="review-row review-rule">
          <div><strong>Когда показать комментарий?</strong><small>Ответ на вопрос «{question?.label}»</small></div>
          <div role="group" aria-label="Показывать комментарий при ответе">
            {[true, false].map(value => <button key={String(value)} aria-pressed={rule.equals === value}
              disabled={busy} onClick={() => change(value)}>{value ? 'Да' : 'Нет'}</button>)}
          </div>
        </div>
        <small>Смена условия сохранит новый черновик.</small>
      </div>}
      <div className="review-row">
        <strong>Сценарии приёмки</strong>
        <strong className={matched === cases.length ? 'match' : 'mismatch'} role="status">Совпало {matched} из {cases.length}</strong>
      </div>
      <div className="review-cases">
        {cases.map((item, i) => <button key={item.name} aria-pressed={index === i} disabled={busy}
          className={item.matches ? 'match' : 'mismatch'} onClick={() => {
            setIndex(i)
            if (window.matchMedia('(max-width: 800px)').matches) preview.current?.scrollIntoView({ block: 'nearest' })
          }}>
          {item.matches ? <CircleCheck /> : <CircleAlert />}
          <span><span className="sr-only">{item.matches ? 'Совпало. ' : 'Расхождение. '}</span>
            <b>{titles[item.name]}</b><small>{consequence(item, draft.schema)}</small></span>
          <ChevronRight />
        </button>)}
      </div>
      {canSwitch && !rule.equals && matched < cases.length &&
        <button className="primary" onClick={() => change(true)} disabled={busy}>Сменить на «Да» <Check /></button>}
    </section>
    <div className="review-stage" ref={preview}>
      <EmployeePreview item={cases[index]} draft={draft} index={index} />
    </div>
  </div>
}
