import { AlertCircle, LoaderCircle, X } from 'lucide-react'
import { createContext, useContext, useId, useLayoutEffect, useRef, type ReactNode } from 'react'
import { ApiError } from './api/client'

export function Brand() {
  return <span className="brand"><img src="/mark.svg" alt="" width={38} height={38} />ShelfFlow</span>
}

export function Loading() {
  return <p className="loading" role="status"><LoaderCircle className="spin" />Загрузка…</p>
}

export function Notice({ children, error = false }: { children: ReactNode; error?: boolean }) {
  return <div className={error ? 'notice error' : 'notice'} role={error ? 'alert' : 'status'}>
    {error && <AlertCircle size={19} />}
    <div>{children}</div>
  </div>
}

export function Failure({ error, retry }: { error: unknown; retry?: () => void }) {
  return <Notice error>
    {error instanceof ApiError ? error.message : 'Не удалось получить данные. Повторите попытку.'}
    {error instanceof ApiError && error.requestId && <small>Код запроса {error.requestId}</small>}
    {retry && <button className="link" onClick={retry}>Повторить</button>}
  </Notice>
}

export function Version({ value }: { value: number }) {
  return <span className={value ? 'badge live' : 'badge'}>{value ? 'Версия ' + value : 'Нет версии'}</span>
}

export const SessionLocked = createContext(false)

type DialogProps = {
  title: string
  close: () => void
  children: ReactNode
  busy?: boolean
  wide?: boolean
  expanded?: boolean
}

export function Dialog({ title, children, close, busy, wide, expanded }: DialogProps) {
  const ref = useRef<HTMLDialogElement>(null)
  const locked = useContext(SessionLocked)
  const id = useId()
  useLayoutEffect(() => {
    if (locked) return
    const node = ref.current!
    node.showModal()
    return () => node.close()
  }, [locked])

  return <dialog ref={ref} aria-labelledby={id} className={expanded ? 'expanded' : wide ? 'wide' : undefined}
    onCancel={event => {
      event.preventDefault()
      event.stopPropagation()
      if (!busy) close()
    }}>
    <div className="dialog-head">
      <h2 id={id}>{title}</h2>
      <button className="icon" aria-label="Закрыть" disabled={busy} onClick={close}><X /></button>
    </div>
    <div className="dialog-body">{children}</div>
  </dialog>
}

export function DialogActions({ close, busy, children }: Pick<DialogProps, 'close' | 'busy' | 'children'>) {
  return <div className="dialog-actions">
    <button className="secondary" type="button" disabled={busy} onClick={close}>Отмена</button>
    {children}
  </div>
}

const dateFormatter = new Intl.DateTimeFormat('ru-RU', {
  year: 'numeric', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit',
})

export function Timestamp({ value }: { value: string }) {
  return <time dateTime={value}>{dateFormatter.format(new Date(value))}</time>
}

export function Person({ id, label = 'Автор' }: { id: string; label?: string }) {
  return <details className="person">
    <summary>{label} {id.slice(0, 8)}</summary>
    <small>UUID {id}</small>
  </details>
}
