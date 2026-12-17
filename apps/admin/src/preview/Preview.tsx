import { useState, type FormEvent } from 'react'
import { Check, RotateCcw } from 'lucide-react'
import type { Answers, Field, FormSchema } from '../api/types'
import { trimText } from '../editor/schema'
import { Dialog, Notice } from '../ui'
import { checkAnswers, isVisible, setAnswer } from './answers'

function message(field: Field, code?: string) {
  if (!code) return ''
  if (code === 'required') return field.type === 'checkbox' ? 'Выберите «Да» или «Нет».' : 'Заполните поле.'
  switch (field.type) {
    case 'number_input': return 'Введите целое число от ' + field.min + ' до ' + field.max + '.'
    case 'text_input': return 'Сократите текст до ' + field.max_length + ' символов.'
    case 'date_picker': return 'Укажите существующую дату.'
    case 'checkbox': return 'Выберите «Да» или «Нет».'
  }
}

type AnswerProps = {
  field: Field
  value?: Answers[string]
  change: (value?: Answers[string]) => void
  error?: string
}

function Answer({ field, value, change, error }: AnswerProps) {
  const id = 'answer-' + field.id
  const label = <>{field.label}{field.required && <span className="required" aria-hidden="true"> *</span>}</>
  const help = error ? message(field, error) : field.type === 'number_input'
    ? 'От ' + field.min + ' до ' + field.max
    : field.type === 'text_input' ? [...trimText(String(value ?? ''))].length + ' из ' + field.max_length : ''
  const attributes = {
    'aria-invalid': Boolean(error),
    'aria-describedby': help ? id + '-help' : undefined,
    required: field.required,
  }
  const text = String(value ?? '')

  return <div className="answer">
    {field.type === 'checkbox' ? (
      <fieldset>
        <legend>{label}</legend>
        <div className="choices">
          {[true, false].map(option => <label key={String(option)}>
            <input id={option ? id : undefined} type="radio" name={id} {...attributes}
              checked={value === option} onChange={() => change(option)} />
            {option ? 'Да' : 'Нет'}
          </label>)}
          {!field.required && value !== undefined &&
            <button type="button" className="link" onClick={() => change()}>Снять выбор</button>}
        </div>
      </fieldset>
    ) : (
      <label>{label}
        {field.type === 'number_input' &&
          <input id={id} type="text" inputMode="numeric" {...attributes} value={text}
            onChange={event => {
              const raw = event.target.value
              change(/^-?\d+$/.test(raw) ? Number(raw) : raw)
            }} />}
        {field.type === 'date_picker' &&
          <input id={id} type="date" {...attributes} value={text} onChange={event => change(event.target.value)} />}
        {field.type === 'text_input' &&
          <textarea id={id} rows={3} {...attributes} value={text} onChange={event => change(event.target.value)} />}
      </label>
    )}
    {help && <small id={id + '-help'} role={error ? 'alert' : undefined}>{help}</small>}
  </div>
}

export function Preview({ schema, close }: { schema: FormSchema; close: () => void }) {
  const [values, setValues] = useState<Answers>({})
  const [checked, setChecked] = useState(false)
  const [success, setSuccess] = useState(false)
  const { errors } = checkAnswers(schema, values)
  function check(event: FormEvent) {
    event.preventDefault()
    setChecked(true)
    setSuccess(errors.length === 0)
    if (errors.length) document.getElementById('answer-' + errors[0].path.slice('/answers/'.length))?.focus()
  }

  return <Dialog title="Предпросмотр" close={close}>
    <form className="stack" onSubmit={check} noValidate>
      <div>
        <h3>{schema.title}</h3>
        <p className="muted">Ответы не сохраняются. Звёздочкой отмечены обязательные поля.</p>
      </div>
      {schema.components.filter(field => isVisible(field, values)).map(field =>
        <Answer key={field.id} field={field}
          value={Object.hasOwn(values, field.id) ? values[field.id] : undefined}
          change={value => {
            setValues(setAnswer(schema, values, field.id, value))
            setSuccess(false)
          }}
          error={checked ? errors.find(issue => issue.path === '/answers/' + field.id)?.code : undefined} />)}
      {success && <Notice>Форма заполнена без ошибок. Проверка не создана.</Notice>}
      <div className="dialog-actions">
        <button type="button" onClick={() => { setValues({}); setChecked(false); setSuccess(false) }}>
          <RotateCcw />Очистить
        </button>
        <button className="primary" type="submit"><Check />Проверить</button>
      </div>
    </form>
  </Dialog>
}
