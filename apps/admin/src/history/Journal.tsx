import { useRef, useState, type FormEvent } from 'react'
import { useQueryClient } from '@tanstack/react-query'
import { CheckCheck, ChevronRight, ClipboardList, RefreshCw, Search, TriangleAlert } from 'lucide-react'
import type { ManagerApi } from '../api/client'
import type { Filters, FormKey, InspectionSummary } from '../api/types'
import { Timestamp } from '../ui'
import { InspectionDetails } from './InspectionDetails'
import { Pages } from './Pages'
import './journal.css'

const categories = { dairy: 'Молочная продукция', produce: 'Овощи' }
const statuses = { in_progress: 'В работе', completed: 'Завершена' }

function Status({ value }: { value: InspectionSummary['status'] }) {
  return <span className={value === 'completed' ? 'badge live' : 'badge ongoing'}>{statuses[value]}</span>
}

function Packaging({ row }: { row: InspectionSummary }) {
  switch (row.package_state) {
    case 'damaged':
      return <>
        <span className="package-warning"><TriangleAlert />Повреждена</span>
        {row.acknowledgement && <small className="viewed"><CheckCheck />Просмотрено</small>}
      </>
    case 'intact': return <span>Целая</span>
    case 'not_asked': return <span className="muted">Нет вопроса</span>
    case 'unanswered': return <span className="muted">Нет ответа</span>
    default: return <span className="muted">Нет данных</span>
  }
}

const plurals = new Intl.PluralRules('ru')
function countAnswers(count: number) {
  if (!count) return 'Ответов пока нет'
  const form = plurals.select(count)
  return count + (form === 'one' ? ' ответ' : form === 'few' ? ' ответа' : ' ответов')
}

type RowsProps = {
  items: InspectionSummary[]
  open: (row: InspectionSummary, button: HTMLButtonElement) => void
  selected?: string
}

function Rows({ items, selected, open }: RowsProps) {
  return <table className="journal-table">
    <caption className="sr-only">Проверки по строкам поставок</caption>
    <thead><tr>
      <th>Поставка</th><th>Категория</th><th>Сотрудник</th><th>Начало</th>
      <th>Статус</th><th>Упаковка</th><th><span className="sr-only">Действие</span></th>
    </tr></thead>
    <tbody>{items.map(row => (
      <tr key={row.inspection_id} className={row.inspection_id === selected ? 'selected' : undefined}>
        <th scope="row">{row.delivery_ref}<small>Строка {row.line_no}</small>
          <small className="compact-version">Версия {row.version}</small></th>
        <td>{categories[row.form_key]}<small>Версия {row.version}</small></td>
        <td data-label="Сотрудник">{row.employee_id.slice(0, 8)}</td>
        <td data-label="Начало"><Timestamp value={row.started_at} /></td>
        <td><Status value={row.status} /><small>{countAnswers(row.answer_count)}</small></td>
        <td data-label="Упаковка"><div><Packaging row={row} /></div></td>
        <td>
          <button className="icon" aria-label={'Открыть проверку ' + row.delivery_ref + ', строка ' + row.line_no}
            aria-expanded={row.inspection_id === selected}
            onClick={event => open(row, event.currentTarget)} title="Открыть проверку"><ChevronRight /></button>
        </td>
      </tr>
    ))}</tbody>
  </table>
}

export function Journal({ api }: { api: ManagerApi }) {
  const cache = useQueryClient()
  const [filters, setFilters] = useState<Filters>({})
  const origin = useRef<HTMLButtonElement>(null)
  const [selected, setSelected] = useState<InspectionSummary>()
  const [error, setError] = useState('')
  const active = Object.keys(filters).length > 0

  const damaged = filters.package_state === 'damaged'

  function showDamage(onlyDamaged: boolean) {
    if (damaged === onlyDamaged) return
    const next = { ...filters }
    if (onlyDamaged) next.package_state = 'damaged'
    else delete next.package_state
    setFilters(next)
    setSelected(undefined)
  }

  function close() {
    setSelected(undefined)
    origin.current?.focus()
  }

  function refresh() {
    if (selected) void cache.invalidateQueries({ queryKey: ['inspection', selected.inspection_id] })
    void cache.invalidateQueries({ queryKey: ['journal', filters] })
  }

  function apply(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = event.currentTarget
    const values = new FormData(form)
    const delivery = String(values.get('delivery_ref')).trim().toUpperCase()
    const category = String(values.get('form_key'))
    const status = String(values.get('status'))
    if (delivery && !/^[A-Z0-9-]{1,32}$/.test(delivery)) {
      setError('Используйте до 32 латинских букв, цифр или дефисов.')
      form.querySelector('input')?.focus()
      return
    }
    const next: Filters = {}
    if (delivery) next.delivery_ref = delivery
    if (category) next.form_key = category as FormKey
    if (status) next.status = status as InspectionSummary['status']
    if (damaged) next.package_state = 'damaged'
    setError('')
    if (JSON.stringify(filters) === JSON.stringify(next)) refresh()
    else {
      setSelected(undefined)
      setFilters(next)
    }
  }

  return <>
    <div className="page-title panel-title">
      <h1>Журнал проверок</h1>
      <button className="secondary" onClick={refresh}><RefreshCw />Обновить</button>
    </div>
    <form className="filters" onSubmit={apply} onReset={() => { setFilters({}); setSelected(undefined); setError('') }}>
      <div>
        <label>Поставка
          <input name="delivery_ref" placeholder="Номер поставки" spellCheck={false} autoCapitalize="characters"
            aria-invalid={Boolean(error)} aria-describedby={error ? 'delivery-error' : undefined} onChange={() => setError('')} />
        </label>
        {error && <small role="alert" id="delivery-error">{error}</small>}
      </div>
      <div>
        <label htmlFor="form_key">Категория</label>
        <select id="form_key" name="form_key">
          <option value="">Все категории</option>
          {Object.entries(categories).map(([key, title]) => <option key={key} value={key}>{title}</option>)}
        </select>
      </div>
      <div>
        <label htmlFor="status">Статус</label>
        <select id="status" name="status">
          <option value="">Все статусы</option>
          {Object.entries(statuses).map(([key, title]) => <option key={key} value={key}>{title}</option>)}
        </select>
      </div>
      <div className="filter-actions">
        <button type="submit" className="primary"><Search />Применить</button>
        <button type="reset">Сбросить</button>
      </div>
    </form>
    <div className={selected ? 'journal-layout inspecting' : 'journal-layout'}>
      <div className="journal-list">
        <Pages queryKey={['journal', filters, api.paginationScope]}
          fetchPage={(cursor, signal) => api.inspections(filters, cursor, signal)}
          toolbar={items => <div className="journal-tools">
            <h2>{filters.delivery_ref ? 'Поставка ' + filters.delivery_ref : 'Строки поставок'}</h2>
            <div className="package-switch" role="group" aria-label="Состояние упаковки">
              <button onClick={() => showDamage(false)} aria-pressed={!damaged}>
                Все{items && !damaged && ' · ' + items.length}
              </button>
              <button onClick={() => showDamage(true)} aria-pressed={damaged}>
                Повреждены{items && ' · ' + items.filter(item => item.package_state === 'damaged').length}
              </button>
            </div>
          </div>}
          empty={<div className="empty panel" role="status">
            <ClipboardList />
            <h2>{damaged ? 'Повреждений не найдено' : active ? 'Проверок не найдено' : 'Проверок пока нет'}</h2>
            <p>{active ? 'Измените или сбросьте фильтры.' : 'Записи появятся, когда сотрудники начнут проверять поставки.'}</p>
          </div>}>
          {items => <Rows items={items} selected={selected?.inspection_id}
            open={(row, button) => { origin.current = button; setSelected(row) }} />}
        </Pages>
        {damaged && <p className="journal-hint">Показаны только строки, где сотрудник подтвердил повреждение упаковки.</p>}
      </div>
      {selected && <InspectionDetails key={selected.inspection_id} api={api} row={selected} close={close} />}
    </div>
  </>
}
