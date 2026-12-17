import { useEffect, useRef, useState } from 'react'
import { useQuery } from '@tanstack/react-query'
import { Send } from 'lucide-react'
import { ApiError, type ManagerApi } from '../api/client'
import type { Acknowledgement, Draft, DraftReview, FormSchema, Release } from '../api/types'
import { trimText } from '../editor/schema'
import { Dialog, DialogActions, Failure, Loading, Notice, Person, Timestamp } from '../ui'
import { Comparison } from './Comparison'
import { CompatibilityNotes } from './CompatibilityNotes'
import { Consequences, discrepancyCount } from './ReviewRecord'
import { Scenarios } from './Scenarios'
import './review.css'

type Props = {
  draft: Draft
  api: ManagerApi
  active?: Release
  busy: boolean
  failure: unknown
  correct: (schema: FormSchema) => void
  confirm: (acknowledgement?: Acknowledgement) => void
  close: () => void
  conflict: () => void
}

type ApprovalProps = Pick<Props, 'busy' | 'failure' | 'draft' | 'close' | 'confirm'> & { review: DraftReview }

function Approval({ review, draft, busy, failure, close, confirm }: ApprovalProps) {
  const [consent, setConsent] = useState(false)
  const [reason, setReason] = useState('')
  const input = useRef<HTMLTextAreaElement>(null)
  useEffect(() => { input.current?.focus() }, [])
  const text = trimText(reason)
  const canSend = consent && !!text && [...text].length <= 400 && !busy
  const count = review.cases.filter(item => !item.matches).length
  return <Dialog title={'Подтвердить выпуск v' + (review.base_version + 1)} close={close} busy={busy}>
    <form className="stack" onSubmit={event => {
      event.preventDefault()
      if (canSend) confirm({ confirmed: true, review_id: review.review_id, reason: text })
    }}>
      <div className="review-warning"><b>{discrepancyCount(count)} из {review.cases.length}</b>
        <p>Проверьте, как изменятся правила для новых строк.</p>
      </div>
      <Consequences review={review} schema={draft.schema} />
      <div>
        <label>Причина выпуска <span className="required" aria-hidden="true">*</span>
          <textarea ref={input} rows={3} maxLength={400} required disabled={busy}
            value={reason} onChange={event => setReason(event.target.value)}
            placeholder="Почему условие нужно оставить?" aria-describedby="reason-help" />
        </label>
        <small id="reason-help">Причину увидят менеджеры магазина в истории версий. До 400 символов.</small>
      </div>
      <label className="review-consent">
        <input type="checkbox" required disabled={busy} checked={consent} onChange={event => setConsent(event.target.checked)} />
        Подтверждаю выпуск с указанными расхождениями
      </label>
      {!!failure && <Failure error={failure} />}
      <DialogActions close={close} busy={busy}>
        <button type="submit" className="primary" disabled={!canSend}><Send />Выпустить с расхождениями</button>
      </DialogActions>
    </form>
  </Dialog>
}

export function Publish({ api, draft, active, busy, failure, correct, confirm, close, conflict }: Props) {
  const [approving, setApproving] = useState(false)
  const version = draft.base_version
  const query = useQuery({
    queryKey: ['review', api.paginationScope, draft.form_key, draft.draft_id],
    queryFn: ({ signal }) => api.review(draft, signal),
    retry: false, gcTime: 0, staleTime: Infinity,
  })
  const review = query.data
  const hasCases = !!review?.cases.length
  const mismatch = review?.cases.some(item => !item.matches)
  const stale = query.error instanceof ApiError && query.error.code === 'version_conflict'
  const comparison = <>
    <div className="metadata"><Person id={draft.author_id} /><Timestamp value={draft.created_at} /></div>
    <Comparison current={active?.schema} target={draft.schema} />
  </>
  return <Dialog title={hasCases ? 'Проверка перед публикацией' : 'Публикация формы'} close={close}
    busy={busy} wide expanded={hasCases}>
    <div className="stack">
      {query.isPending && <Loading />}
      {query.error && <>
        <Failure error={query.error} retry={stale ? undefined : () => void query.refetch()} />
        {stale && <button className="secondary" onClick={conflict}>Вернуться к сравнению версий</button>}
      </>}
      {review && !query.error && <>
        <CompatibilityNotes current={active?.schema} target={draft.schema} />
        {hasCases ? <>
          <Scenarios draft={draft} review={review} busy={busy} changeRule={correct} />
          <details className="review-changes">
            <summary>{version ? 'Что изменится по сравнению с версией ' + version : 'Поля первой версии'}</summary>
            {comparison}
          </details>
        </> : <>
          <h3>{draft.schema.title}</h3>
          <p>{version ? 'Сравнение с версией ' + version + '.' : 'Первая публикация.'} После подтверждения сотрудники начнут новые проверки по версии {version + 1}.</p>
          {comparison}
          <small>В этой форме нет пары вопросов о повреждении и комментарии. Примеры для неё не применяются.</small>
        </>}
        {!!failure && !approving && <Failure error={failure} />}
        {mismatch ? <div className="review-decide">
          <Notice error>Для выпуска с расхождениями укажите причину.</Notice>
          <button className="secondary" disabled={busy} onClick={close}>К редактированию</button>
          <button className="secondary" disabled={busy} aria-haspopup="dialog"
            onClick={() => setApproving(true)}>Указать причину</button>
        </div> :
          <DialogActions close={close} busy={busy}>
            {hasCases && <small>Начатые проверки сохранят свои версии.</small>}
            <button className="primary" disabled={busy} onClick={() => confirm()}><Send />Подтвердить публикацию</button>
          </DialogActions>}
        {approving && mismatch && <Approval review={review} draft={draft} busy={busy} failure={failure}
          confirm={confirm} close={() => setApproving(false)} />}
      </>}
    </div>
  </Dialog>
}
