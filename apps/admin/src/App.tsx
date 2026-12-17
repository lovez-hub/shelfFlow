import { useCallback, useEffect, useMemo, useState } from 'react'
import { QueryClient, QueryClientProvider, useQuery } from '@tanstack/react-query'
import { ClipboardList, FilePenLine, History, Layers3, LogOut, Plus, Store } from 'lucide-react'
import { ManagerApi, signOut } from './api/client'
import type { Category, Session } from './api/types'
import { Brand, Failure, Loading, SessionLocked, Version } from './ui'
import { Login } from './Login'
import { Product } from './Shelf'
import type { Section } from './history/Revisions'
import { Journal } from './history/Journal'
import { allowExit, Editor, type Guard } from './editor/Editor'

export function App() {
  const [access, setAccess] = useState<{ session: Session; expired: boolean }>()
  const session = access?.session
  const expired = access?.expired ?? false
  const [message, setMessage] = useState('')
  const [leaving, setLeaving] = useState(false)

  const expire = useCallback(() => {
    setAccess(current => current && current.session === session ? { ...current, expired: true } : current)
  }, [session])

  useEffect(() => {
    if (!session) return
    const timer = window.setTimeout(expire, Date.parse(session.expires_at) - Date.now())
    return () => clearTimeout(timer)
  }, [session, expire])

  function enter(next: Session) {
    setAccess({ session: next, expired: false })
    setMessage('')
  }

  async function leave() {
    if (!session || leaving) return
    setLeaving(true)
    try {
      await signOut(session)
    } catch {
      setMessage('Данные вкладки очищены. Сервер не подтвердил завершение сеанса.')
    } finally {
      setAccess(undefined)
      setLeaving(false)
    }
  }

  return <>
    {(!session || expired) && <Login enter={enter} message={expired
      ? 'Сеанс истёк. Войдите в ту же учётную запись, чтобы продолжить работу.'
      : message} />}
    {session && <div hidden={expired}>
      <SessionLocked value={expired}>
        <Workspace key={session.user.id + session.user.store_id} session={session}
          expire={expire} leave={leave} leaving={leaving} />
      </SessionLocked>
    </div>}
  </>
}

type WorkspaceProps = {
  session: Session
  leave: () => void
  leaving: boolean
  expire: () => void
}

function Workspace({ session, leave, leaving, expire }: WorkspaceProps) {
  const [queries] = useState(() => new QueryClient({
    defaultOptions: { queries: { retry: false, refetchOnWindowFocus: false, networkMode: 'always' } },
  }))
  const [pending] = useState(() => new Map<string, string>())
  const api = useMemo(() => new ManagerApi(session, expire, pending), [session, expire, pending])

  const [page, setPage] = useState<'forms' | 'journal' | EditorPage>('forms')
  const [guard, setGuard] = useState<Guard>('clean')
  function navigate(next: typeof page = 'forms') {
    if (!allowExit(guard)) return
    setGuard('clean')
    setPage(next)
    window.scrollTo(0, 0)
    document.getElementById('content')?.focus()
  }

  return <QueryClientProvider client={queries}>
    <a className="skip" href="#content">Перейти к содержимому</a>
    <header className="masthead">
      <div className="wrap">
        <Brand />
        <nav aria-label="Разделы">
          <button aria-current={page !== 'journal' ? 'page' : undefined} disabled={guard === 'busy'} onClick={() => navigate()}><Layers3 />Формы</button>
          <button aria-current={page === 'journal' ? 'page' : undefined} disabled={guard === 'busy'} onClick={() => navigate('journal')}><ClipboardList />Журнал</button>
        </nav>
        <div className="account">
          <Store />
          <span>Магазин {session.user.store_id.slice(0, 8)}<small>Менеджер {session.user.id.slice(0, 8)}</small></span>
          <button className="icon" title="Выйти" aria-label="Выйти" disabled={leaving || guard === 'busy'} onClick={() => { if (allowExit(guard)) leave() }}><LogOut /></button>
        </div>
      </div>
    </header>
    <main className="wrap" id="content" tabIndex={-1}>
      {page === 'journal' ? <Journal api={api} /> : page === 'forms'
        ? <Forms api={api} open={navigate} />
        : <Editor api={api} category={page.category} section={page.section} back={() => navigate()} setGuard={setGuard} />}
    </main>
  </QueryClientProvider>
}

type EditorPage = { category: Category; section?: Section }
type Open = { open: (page: EditorPage) => void }

function Forms({ api, open }: { api: ManagerApi } & Open) {
  const list = useQuery({ queryKey: ['forms'], queryFn: ({ signal }) => api.categories(signal) })
  return <>
    <div className="page-title">
      <h1>Формы приёмки</h1>
      <p>Выберите категорию, чтобы настроить проверку товара.</p>
    </div>
    {list.isPending && <Loading />}
    {list.error && <Failure error={list.error} retry={list.refetch} />}
    <section className="categories" aria-label="Категории">
      {list.data?.map(category => <FormRow key={category.form_key} category={category} open={open} />)}
    </section>
  </>
}

function FormRow({ category, open }: { category: Category } & Open) {
  return <article className="category" aria-label={category.title}>
    <Product formKey={category.form_key} />
    <div className="category-name">
      <h2>{category.title}</h2>
      <Version value={category.current_version} />
    </div>
    <div className="category-actions">
      <button onClick={() => open({ category, section: 'drafts' })}><FilePenLine />Черновики</button>
      {category.current_version > 0 &&
        <button onClick={() => open({ category, section: 'releases' })}><History />История версий</button>}
      <button className="primary" onClick={() => open({ category })}>
        {category.current_version ? 'Открыть' : <><Plus />Создать форму</>}
      </button>
    </div>
  </article>
}
