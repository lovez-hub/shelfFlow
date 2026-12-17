import {
  ArrowDown, ArrowUp, CalendarDays, CircleCheck, CircleAlert,
  GitBranch, Hash, Pilcrow, Plus, ScanBarcode, Trash2,
} from 'lucide-react'
import type { RefObject } from 'react'
import type { Field, FieldError } from '../api/types'
import { Dialog } from '../ui'
import { barcodeFields, newField, type Edit } from './fields'
import { fieldTypes, sources } from './schema'

const icons = { number_input: Hash, date_picker: CalendarDays, checkbox: CircleCheck, text_input: Pilcrow }
const types = Object.keys(fieldTypes) as Field['type'][]
const issues: Record<string, string> = {
  invalid_title: 'Введите от 1 до 100 символов.',
  invalid_id: 'Начните со строчной латинской буквы. Допустимы a–z, цифры и знак _ до 40 символов.',
  duplicate_id: 'Это имя уже занято. Выберите другое.',
  invalid_condition: 'Выберите обязательный вопрос «Да или нет» выше по форме.',
  invalid_bound: 'Введите целое число от −1 000 000 до 1 000 000.',
  reversed_bounds: 'Максимум не может быть меньше минимума.',
  invalid_length: 'Допустимо от 1 до 500 символов.',
  field_count: 'В форме должно быть от 1 до 30 полей.',
}

export function problem(errors: FieldError[], path: string) {
  const match = errors.find(error => error.path === path)
  return match && (issues[match.code] ?? 'Проверьте значение.')
}

type ControlsProps = {
  fields: Field[]
  selected: number
  errors: FieldError[]
  update: (index: number, action: Edit) => void
}

type ListProps = ControlsProps & { choose: (index: number) => void; add: () => void }

export function FieldList({ fields, selected, errors, choose, add, update }: ListProps) {
  return <section className="fields" aria-labelledby="fields-title">
    <div className="panel-title">
      <h2 id="fields-title">Поля формы</h2>
      <small>{fields.length} из 30</small>
    </div>
    <ol className="field-list">
      {fields.map((field, index) => {
        const Icon = icons[field.type]
        const name = field.label || field.id || 'Без подписи'
        const invalid = errors.some(issue => issue.path.startsWith('/schema/components/' + index + '/'))
        const duplicate = fields.findIndex(item => item.id === field.id) !== index
        return <li key={duplicate ? '#' + index : field.id} className={index === selected ? 'selected' : ''}>
          <button onClick={() => choose(index)} aria-pressed={selected === index} className="field-select">
            <span className="field-icon"><Icon /></span>
            <span>
              <span>{name}{field.required && <span className="required" aria-hidden="true"> *</span>}</span>
              <small>{fieldTypes[field.type]}{field.visible_if && <><GitBranch size={14} /> По условию</>}</small>
              {field.required && <span className="sr-only"> Обязательное поле</span>}
            </span>
            {invalid && <CircleAlert className="required" aria-label="Ошибка" />}
          </button>
          <div className="row-tools">
            <button className="icon" title="Вверх" aria-label={'Переместить вверх «' + name + '»'} disabled={index === 0} onClick={() => update(index, 'up')}><ArrowUp /></button>
            <button className="icon" title="Вниз" aria-label={'Переместить вниз «' + name + '»'} disabled={index === fields.length - 1} onClick={() => update(index, 'down')}><ArrowDown /></button>
            <button className="icon remove" title="Удалить" aria-label={'Удалить «' + name + '»'} onClick={() => update(index, 'remove')}><Trash2 /></button>
          </div>
        </li>
      })}
    </ol>
    <button className="add-field" disabled={fields.length >= 30} onClick={add}><Plus />Добавить поле</button>
    {fields.length === 0 && <small role="alert">{issues.field_count}</small>}
  </section>
}

export function AddField({ fields, add, close }: { fields: Field[]; add: (field: Field) => void; close: () => void }) {
  const presets = barcodeFields(fields)
  return <Dialog title="Добавить поле" close={close}>
    <div className="type-options">
      {types.map(type => {
        const Icon = icons[type]
        return <button key={type} className="secondary" onClick={() => add(newField(type, fields))}>
          <span className="field-icon"><Icon /></span>{fieldTypes[type]}
        </button>
      })}
    </div>
    {!!presets.length && <div className="scan-presets">
      <h3>С этикетки GS1</h3>
      <small>Сотрудник сканирует код и проверяет значения перед заполнением.</small>
      <div className="type-options">
        {presets.map(field => <button key={field.id} className="secondary" onClick={() => add(field)}>
          <span className="field-icon"><ScanBarcode /></span>{field.label}
        </button>)}
      </div>
    </div>}
  </Dialog>
}

type SettingsProps = ControlsProps & { labelRef: RefObject<HTMLInputElement | null> }

export function Settings({ fields, selected, errors, update, labelRef }: SettingsProps) {
  const field = fields[selected]
  if (!field) return null
  const allowed = sources(fields, selected)
  const set = (next: Field) => update(selected, next)
  function error(key: string) {
    return problem(errors, '/schema/components/' + selected + '/' + key)
  }
  function attrs(key: string) {
    return { 'aria-invalid': Boolean(error(key)), 'aria-describedby': error(key) ? key + '-error' : undefined }
  }
  function hint(key: string) {
    return error(key) && <small role="alert" id={key + '-error'}>{error(key)}</small>
  }
  const rule = field.visible_if
  return <section className="panel settings stack" aria-labelledby="settings-title">
    <h2 id="settings-title">Настройки поля</h2>
    <label>Тип поля
      <select value={field.type} onChange={event => set(newField(event.target.value as Field['type'], fields, field))}>
        {types.map(type => <option key={type} value={type}>{fieldTypes[type]}</option>)}
      </select>
    </label>
    <div>
      <label>Подпись
        <input ref={labelRef} value={field.label} {...attrs('label')} onChange={event => set({ ...field, label: event.target.value })} />
      </label>
      {hint('label')}
    </div>
    <div>
      <label>Идентификатор
        <input value={field.id} autoCapitalize="none" spellCheck={false} {...attrs('id')} onChange={event => set({ ...field, id: event.target.value })} />
      </label>
      {hint('id') || <small>{field.id === 'gtin'
        ? 'Для сканирования GTIN нужен текст длиной от 14 символов. Так сохранятся начальные нули.'
        : field.id === 'expires_on'
          ? 'Для срока годности с этикетки GS1 используйте тип «Дата».'
          : 'Если смысл поля изменился, задайте новый идентификатор.'}</small>}
    </div>
    {field.type === 'number_input' &&
      <div className="bounds">
        {(['min', 'max'] as const).map(key => (
          <div key={key}>
            <label>{key === 'min' ? 'Минимум' : 'Максимум'}
              <input type="number" step={1} value={Number.isNaN(field[key]) ? '' : field[key]}
                {...attrs(key)} onChange={event => set({ ...field, [key]: event.target.valueAsNumber })} />
            </label>
            {hint(key)}
          </div>
        ))}
      </div>}
    {field.type === 'text_input' && <div>
      <label>Максимум символов
        <input type="number" step={1} value={Number.isNaN(field.max_length) ? '' : field.max_length}
          {...attrs('max_length')} onChange={event => set({ ...field, max_length: event.target.valueAsNumber })} />
      </label>
      {hint('max_length')}
    </div>}
    <label className="check"><input type="checkbox" checked={field.required} onChange={event => set({ ...field, required: event.target.checked })} />
      Обязательное поле</label>
    <div>
      <label>Условие показа
        <select value={rule?.field ?? ''} disabled={!allowed.length} {...attrs('visible_if')}
          onChange={event => set({ ...field, visible_if: event.target.value
            ? { field: event.target.value, equals: rule?.equals ?? true }
            : undefined })}>
          <option value="">Показывать всегда</option>
          {allowed.map((source, i) => <option key={i} value={source.id}>{source.label || source.id}</option>)}
        </select>
      </label>
      {hint('visible_if')}
      {!allowed.length && <small>Для условия добавьте выше обязательное поле «Да или нет» без собственного условия.</small>}
    </div>
    {rule && <label>Показывать при ответе
      <select value={String(rule.equals)} onChange={event => set({ ...field, visible_if: { ...rule, equals: event.target.value === 'true' } })}>
        <option value="true">Да</option>
        <option value="false">Нет</option>
      </select>
    </label>}
  </section>
}
