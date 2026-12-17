import { useRef, useState } from 'react'
import { Copy } from 'lucide-react'
import { QRCodeSVG } from 'qrcode.react'
import { Dialog } from '../ui'
import type { Draft } from '../api/types'

type Props = { code: string; draft: Draft; close: () => void }

export function PhonePreview({ code, draft, close }: Props) {
  const [message, setMessage] = useState('')
  const field = useRef<HTMLInputElement>(null)
  async function copy() {
    try {
      await navigator.clipboard.writeText(code)
      setMessage('Код скопирован.')
    } catch {
      field.current?.select()
      setMessage('Скопируйте выделенный код вручную.')
    }
  }

  return <Dialog title="Черновик на телефоне" close={close}>
    <div className="phone-preview">
      <h3>{draft.schema.title}</h3>
      <p>Откройте «Проверить черновик» в ShelfFlow, отсканируйте код и войдите как менеджер этого магазина.</p>
      <QRCodeSVG value={code} level="M" marginSize={4} size={252} fgColor="#123c35"
        role="img" aria-label="QR-код черновика" />
      <small>Откроется эта сохранённая копия. Тестовые ответы не попадут в журнал.</small>
      <label>Код черновика
        <input readOnly ref={field} onFocus={event => event.target.select()} value={code} spellCheck={false} />
      </label>
      <button className="secondary" onClick={copy}><Copy />Скопировать код</button>
      <small role="status">{message}</small>
    </div>
  </Dialog>
}
