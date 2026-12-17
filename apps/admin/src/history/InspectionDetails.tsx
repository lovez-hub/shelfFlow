import { useId, useLayoutEffect, useRef, useSyncExternalStore, type ReactNode } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { Check, CheckCheck, CircleHelp, PackageOpen, X } from 'lucide-react'
import type { ManagerApi } from '../api/client'
import type { Answers, Field, Inspection, InspectionSummary } from '../api/types'
import { Dialog, Failure, Loading, Person, Timestamp, Version } from '../ui'
import { isVisible } from '../preview/answers'

const wide = window.matchMedia('(min-width: 1000px)')
function onWidthChange(update: () => void) {
  wide.addEventListener('change', update)
  return () => wide.removeEventListener('change', update)
}

type FrameProps = { title: string; close: () => void; children: ReactNode }

function Frame({ title, close, children }: FrameProps) {
  const desktop = useSyncExternalStore(onWidthChange, () => wide.matches)
  const panel = useRef<HTMLDivElement>(null)
  const heading = useId()
  useLayoutEffect(() => {
    if (desktop) panel.current?.focus()
  }, [desktop])

  if (!desktop) return <Dialog title={title} close={close}>{children}</Dialog>
  return <div ref={panel} tabIndex={-1} role="dialog" aria-labelledby={heading}
    className="inspection-panel panel" onKeyDown={event => {
      if (event.key === 'Escape') {
        event.preventDefault()
        close()
      }
    }}>
    <div className="panel-title">
      <h2 id={heading}>{title}</h2>
      <button className="icon" aria-label="Закрыть" onClick={close}><X /></button>
    </div>
    {children}
  </div>
}

function displayAnswer(field: Field, answers: Answers) {
  if (!Object.hasOwn(answers, field.id)) return 'Нет ответа'
  const value = answers[field.id]
  if (typeof value === 'boolean') return value ? 'Да' : 'Нет'
  if (field.type === 'date_picker') return String(value).split('-').reverse().join('.')
  return value
}

function PackageNotice({ item }: { item: Inspection }) {
  switch (item.package_state) {
    case 'damaged':
      return <div className="package-note damaged"><PackageOpen /><div><strong>Повреждение упаковки</strong>
        <p>{item.acknowledgement
          ? 'Сообщение просмотрено. Ответы сотрудника сохранены без изменений.'
          : 'Отметьте, что ознакомились с сообщением. Решение о приёмке остаётся за сотрудником.'}</p></div></div>
    case 'not_asked':
      return <div className="package-note"><CircleHelp /><div><strong>Этого вопроса не было</strong>
        <p>В версии {item.version} не спрашивали о повреждении. Состояние упаковки неизвестно.</p></div></div>
    case 'intact':
      return <div className="package-note"><Check />Упаковка целая</div>
    case 'unanswered':
      return <div className="package-note"><CircleHelp />В журнале нет ответа на вопрос об упаковке.</div>
  }
}

function Details({ item, api }: { item: Inspection; api: ManagerApi }) {
  const cache = useQueryClient()
  const answers = item.result?.answers
  const receipt = item.acknowledgement
  const confirmation = useRef<HTMLDivElement>(null)
  const acknowledge = useMutation({
    mutationFn: () => api.acknowledge(item.inspection_id),
    onSuccess: async acknowledgement => {
      const queryKey = ['inspection', item.inspection_id, api.paginationScope]
      // An earlier refresh may still carry the unacknowledged result.
      await cache.cancelQueries({ queryKey, exact: true })
      // A reopened card may not have received its first GET yet. Its result
      // is immutable, so the acknowledged row still supplies the same answers.
      if (cache.getQueryState(queryKey)) {
        cache.setQueryData<Inspection>(queryKey, current => ({ ...(current ?? item), acknowledgement }))
      }
      void cache.invalidateQueries({ queryKey: ['journal'] })
    },
  })
  useLayoutEffect(() => {
    if (acknowledge.isSuccess) confirmation.current?.focus()
  }, [acknowledge.isSuccess, receipt])

  return <div className="inspection-details stack">
    <div>
      <h3>{item.schema.title}</h3>
      <div className="version-line">
        <Version value={item.version} />
        {item.result ? <span className="badge live">Завершена</span> : <span className="badge ongoing">В работе</span>}
      </div>
    </div>
    <PackageNotice item={item} />
    {answers
      ? <dl className="results">
        {item.schema.components.filter(field => isVisible(field, answers)).map(field =>
          <div key={field.id}>
            <dt>{field.label}</dt>
            <dd>{displayAnswer(field, answers)}</dd>
          </div>)}
      </dl>
      : <p className="muted">Проверка ещё идёт. Ответы появятся после её завершения.</p>}
    {item.package_state === 'damaged' && item.result && (receipt
      ? <div ref={confirmation} tabIndex={-1} className="receipt" role="status">
          <strong><CheckCheck /> Менеджер ознакомился</strong>
          <Person label="Менеджер" id={receipt.acknowledged_by} />
          <Timestamp value={receipt.acknowledged_at} />
        </div>
      : <div className="acknowledge">
          {acknowledge.error && <Failure error={acknowledge.error} />}
          <button type="button" className="primary" disabled={acknowledge.isPending}
            onClick={() => acknowledge.mutate()}>
            <Check />{acknowledge.isPending ? 'Сохраняем отметку…' : 'Отметить как просмотренное'}
          </button>
          <small>Отметка хранится отдельно от ответов сотрудника.</small>
        </div>)}
    <div className="inspection-meta">
      <Person label="Сотрудник" id={item.employee_id} />
      <small>Начало <Timestamp value={item.started_at} /></small>
      {item.result && <small>Завершение <Timestamp value={item.result.completed_at} /></small>}
    </div>
  </div>
}

type DetailProps = { api: ManagerApi; row: InspectionSummary; close: () => void }

export function InspectionDetails({ api, row, close }: DetailProps) {
  const item = useQuery({
    queryKey: ['inspection', row.inspection_id, api.paginationScope],
    queryFn: ({ signal }) => api.inspection(row.inspection_id, signal),
    gcTime: 0,
  })
  return <Frame title={row.delivery_ref + ', строка ' + row.line_no} close={close}>
    {item.isPending ? <Loading /> : item.error
      ? <Failure error={item.error} retry={item.refetch} />
      : <Details item={item.data} api={api} />}
  </Frame>
}
