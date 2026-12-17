import { RotateCcw } from 'lucide-react'
import { ReviewRecord } from './ReviewRecord'
import type { ManagerApi } from '../api/client'
import type { Draft, FormKey, Release } from '../api/types'
import { Dialog, DialogActions, Failure, Person, Timestamp } from '../ui'
import { Pages } from './Pages'
import { Comparison } from './Comparison'
import { CompatibilityNotes } from './CompatibilityNotes'
import { describe } from './compare'
import { trimText } from '../editor/schema'

export type Section = 'drafts' | 'releases'

type BrowserProps = {
  api: ManagerApi
  form: FormKey
  version: number
  section: Section
  close: () => void
  openDraft: (draft: Draft) => void
  openRelease: (release: Release, latest: Release) => void
}

function Source({ release, details = false }: { release: Release; details?: boolean }) {
  return <div className="source">
    <div className="metadata">
      <Person id={release.published_by} />
      <Timestamp value={release.published_at} />
    </div>
    {'draft_id' in release
      ? <>
        <small>Из черновика {release.draft_id.slice(0, 8)}</small>
        {release.review && <ReviewRecord review={release.review} schema={release.schema} details={details} />}
      </>
      : <><small>Восстановлена версия {release.restore_version}</small><p>{release.reason}</p></>}
  </div>
}

export function Revisions({ api, form, version, section, close, openDraft, openRelease }: BrowserProps) {
  return <Dialog title={section === 'drafts' ? 'Черновики' : 'История версий'} close={close} wide>
    {section === 'drafts' ? (
      <Pages queryKey={['drafts', form]} fetchPage={(cursor, signal) => api.revisions(form, 'drafts', cursor, signal)}
        empty={<p>Пока нет черновиков. Сохраните форму в редакторе, и здесь появится первая редакция.</p>}>
        {items => items.map(draft =>
          <article className="revision" key={draft.draft_id}>
            <div>
              <h3>{draft.schema.title}</h3>
              <div className="metadata">
                <Person id={draft.author_id} />
                <Timestamp value={draft.created_at} />
              </div>
              <small>Черновик {draft.draft_id.slice(0, 8)} {draft.base_version
                ? 'на основе версии ' + draft.base_version : 'до первой публикации'}</small>
              {draft.base_version < version && <small className="stale">На основе прежней версии</small>}
            </div>
            <button className="secondary" onClick={() => openDraft(draft)}>Открыть черновик</button>
          </article>)}
      </Pages>
    ) : (
      <Pages queryKey={['releases', form, api.paginationScope]} fetchPage={(cursor, signal) => api.revisions(form, 'releases', cursor, signal)}
        empty={<p>Форма ещё не опубликована.</p>}>
        {items => items.map(release =>
          <article className="revision" key={release.release_id}>
            <div>
              <h3>Версия {release.version} {release === items[0] && <span className="badge live">Рабочая</span>}</h3>
              <Source release={release} />
            </div>
            <button className="secondary" onClick={() => openRelease(release, items[0])}>Открыть версию {release.version}</button>
          </article>)}
      </Pages>
    )}
  </Dialog>
}

type ActionProps = {
  active?: Release
  busy: boolean
  failure: unknown
  close: () => void
  confirm: () => void
}

type SnapshotProps = ActionProps & { release: Release; reason: string; setReason: (value: string) => void }

export function Snapshot({ active, release, reason, setReason, busy, failure, close, confirm }: SnapshotProps) {
  const version = active?.version ?? 0
  return <Dialog title={'Версия ' + release.version} close={close} busy={busy} wide>
    <div className="stack">
      <div>
        <h3>{release.schema.title}</h3>
        <Source release={release} details />
      </div>
      <ol className="snapshot">
        {release.schema.components.map(field => <li key={field.id}>
          {field.label}<small>{field.id} · {describe(field)}</small>
        </li>)}
      </ol>
      {release.version < version && <>
        <h3>Отличия от версии {version}</h3>
        <CompatibilityNotes current={active?.schema} target={release.schema} />
        <Comparison current={active?.schema} target={release.schema} />
        <label>Причина восстановления
          <textarea value={reason} rows={2} disabled={busy} onChange={event => setReason(event.target.value)} />
        </label>
        <p className="muted">Начатые проверки сохранят свои формы. Новая версия будет действовать только для следующих проверок.</p>
        {!!failure && <Failure error={failure} />}
        <DialogActions close={close} busy={busy}>
          <button className="primary" disabled={busy || !trimText(reason)} onClick={confirm}><RotateCcw />Восстановить как версию {version + 1}</button>
        </DialogActions>
      </>}
    </div>
  </Dialog>
}
