import { useState, type FormEvent } from 'react'
import { Eye, EyeOff, LogIn } from 'lucide-react'
import { signIn } from './api/client'
import type { Session } from './api/types'
import { Brand, Failure, Notice } from './ui'
import { Shelf } from './Shelf'

type Props = { enter: (session: Session) => void; message?: string }

export function Login({ enter, message }: Props) {
  const [busy, setBusy] = useState(false)
  const [reveal, setReveal] = useState(false)
  const [error, setError] = useState<unknown>()

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (busy) return
    const values = new FormData(event.currentTarget)
    setBusy(true)
    setError(undefined)
    try {
      const session = await signIn(String(values.get('login')).trim(), String(values.get('password')))
      enter(session)
    } catch (error) {
      setError(error)
    } finally {
      setBusy(false)
    }
  }

  return <main className="welcome">
    <div className="showcase">
      <Brand />
      <Shelf />
      <div className="showcase-title">Приёмка товаров</div>
      <p>Формы и журнал проверок магазина</p>
    </div>
    <div className="entry">
      <form className="login" onSubmit={submit}>
        <h1>Вход для менеджера</h1>
        <p>Используйте учётную запись магазина.</p>
        {message && <Notice>{message}</Notice>}
        {!!error && <Failure error={error} />}
        <label>Логин<input name="login" autoComplete="username" autoCapitalize="none" required pattern=".*\S.*" /></label>
        <div>
          <label htmlFor="password">Пароль</label>
          <div className="password">
            <input id="password" type={reveal ? 'text' : 'password'} name="password" autoComplete="current-password" required />
            <button type="button" className="icon" aria-label={reveal ? 'Скрыть пароль' : 'Показать пароль'} onClick={() => setReveal(!reveal)}>
              {reveal ? <EyeOff /> : <Eye />}
            </button>
          </div>
        </div>
        <button className="primary" type="submit" disabled={busy}><LogIn />{busy ? 'Вход…' : 'Войти'}</button>
      </form>
    </div>
  </main>
}
