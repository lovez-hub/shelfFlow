import { useEffect, useRef, useState } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { ArrowLeft, Eye, FilePenLine, History, Save, Send, Smartphone } from 'lucide-react'
import type { Category, Draft, Field, FormSchema, Release, ReleaseInput } from '../api/types'
import { ApiError, type ManagerApi } from '../api/client'
import { Failure, Loading, Notice, Version } from '../ui'
import { Revisions, Snapshot, type Section } from '../history/Revisions'
import { Publish } from '../history/Publish'
import { Comparison } from '../history/Comparison'
import { Preview } from '../preview/Preview'
import { draftCode } from './draftCode'
import { PhonePreview } from './PhonePreview'
import { edit, initialForm, type Edit } from './fields'
import { schemaIssues, trimText } from './schema'
import { AddField, FieldList, problem, Settings } from './Controls'
import './editor.css'

export type Guard = 'clean' | 'dirty' | 'busy'

export function allowExit(guard: Guard) {
  return guard === 'clean' || (guard === 'dirty' && window.confirm('Выйти без сохранения? Изменения будут потеряны.'))
}

type Props = {
  api: ManagerApi
  category: Category
  section?: Section
  back: () => void
  setGuard: (guard: Guard) => void
}

export function Editor(props: Props) {
  const { api, category } = props
  const current = useQuery({
    queryKey: ['active', category.form_key],
    queryFn: async ({ signal }) => (await api.current(category.form_key, signal)) ?? null,
    gcTime: 0,
    staleTime: Infinity,
  })
  if (current.isPending) return <Loading />
  if (current.error) return <Failure error={current.error} retry={current.refetch} />
  return <EditorBody {...props} initial={current.data ?? undefined} />
}

function EditorBody({ api, initial, category, section, back, setGuard }: Props & { initial?: Release }) {
  const cache = useQueryClient()
  const [active, setActive] = useState(initial)
  const [draft, setDraft] = useState<Draft>()
  const [busy, setBusy] = useState(false)
  const [failure, setFailure] = useState<unknown>()
  const [notice, setNotice] = useState('')
  const [base, setBase] = useState(() => ({
    schema: initial?.schema ?? initialForm(category.form_key, category.title),
    version: initial?.version ?? 0,
  }))
  const [schema, setSchema] = useState(base.schema)
  const [selected, setSelected] = useState(0)
  const [dialog, setDialog] = useState<'add' | 'preview' | 'phone' | 'publish' | Section | Release | undefined>(section)
  const [reason, setReason] = useState('')
  const [conflict, setConflict] = useState(false)
  const [reference, setReference] = useState<FormSchema>()
  const [warning, setWarning] = useState('')
  const labelRef = useRef<HTMLInputElement>(null)
  const fields = schema.components
  const dirty = JSON.stringify(schema) !== JSON.stringify(base.schema)
  const guard = busy ? 'busy' : dirty ? 'dirty' : 'clean'
  const errors = [...schemaIssues(schema), ...(failure instanceof ApiError ? failure.fields : [])]
  const version = active?.version ?? 0
  const stale = conflict || base.version !== version
  const canSave = !stale && !busy && !errors.length && (dirty || (!draft && !active))
  const canPublish = !busy && !dirty && !!draft && !stale
  const phoneCode = draft && !dirty && !busy && !stale ? draftCode(draft.form_key, draft.draft_id) : null
  const status = dirty ? 'Есть несохранённые изменения' : draft ? 'Черновик сохранён' : active ? 'Рабочая форма' : 'Новая форма'
  const titleProblem = problem(errors, '/schema/title')

  useEffect(() => {
    setGuard(guard)
    if (guard === 'clean') return
    const warn = (event: BeforeUnloadEvent) => {
      event.preventDefault()
      event.returnValue = true
    }
    window.addEventListener('beforeunload', warn)
    return () => window.removeEventListener('beforeunload', warn)
  }, [guard, setGuard])

  function change(next: FormSchema) {
    setFailure(undefined)
    setNotice('')
    setSchema(next)
    setWarning('')
  }

  function update(index: number, action: Edit) {
    const next = edit(fields, index, action)
    if ('duplicate' in next) {
      setWarning('Это имя уже используется в условиях показа. Задайте другой идентификатор.')
      return
    }
    if ('blockedBy' in next) {
      setWarning('Изменение нарушит условие поля «' + next.blockedBy + '». Сначала измените или снимите это условие.')
      return
    }
    setSelected(next.selected)
    change({ ...schema, components: next.fields })
  }

  function choose(index: number) {
    setSelected(index)
    setWarning('')
    requestAnimationFrame(() => labelRef.current?.focus())
  }
  function add(field: Field) {
    change({ ...schema, components: [...fields, field] })
    setDialog(undefined)
    choose(fields.length)
  }
  function load(item: Draft | Release) {
    setDraft('base_version' in item ? item : undefined)
    setSelected(0)
    setReference(undefined)
    setConflict(false)
    setBase({ schema: item.schema, version: 'base_version' in item ? item.base_version : item.version })
    change(item.schema)
    close()
  }

  function openDraft(next: Draft) {
    if (!allowExit(guard)) return
    load(next)
    // Another manager may have published the draft's base since we opened this tab.
    if (next.base_version > version) {
      setConflict(true)
      void refresh()
    }
  }

  async function refresh() {
    setBusy(true)
    setFailure(undefined)
    try {
      const current = await api.current(category.form_key)
      if (current) {
        setActive(current)
        setConflict(false)
      }
    } catch (error) {
      setFailure(error)
    } finally {
      setBusy(false)
    }
  }

  function openCurrent() {
    if (!active || !allowExit(guard)) return
    load(active)
    setReference(schema)
  }

  function close() {
    setDialog(undefined)
    setFailure(undefined)
  }

  async function save(correction?: FormSchema) {
    if (correction ? !canPublish : !canSave) return
    const next = correction ?? schema
    setBusy(true)
    setFailure(undefined)
    try {
      const normalized = {
        ...next, title: trimText(next.title),
        components: next.components.map(field => ({ ...field, label: trimText(field.label) })),
      }
      const saved = await api.save(category.form_key, { base_version: version, schema: normalized })
      setDraft(saved)
      setBase({ schema: saved.schema, version: saved.base_version })
      setSchema(saved.schema)
      setWarning('')
      setNotice(correction ? 'Условие сохранено в новом черновике.' : 'Сотрудники увидят изменения после публикации.')
      void cache.invalidateQueries({ queryKey: ['drafts', category.form_key] })
    } catch (error) {
      setFailure(error)
    } finally {
      setBusy(false)
    }
  }

  function showConflict() {
    setNotice('')
    setConflict(true)
    setDialog(undefined)
  }

  async function publish(input: ReleaseInput) {
    if (busy || ('draft_id' in input ? !canPublish : !allowExit(guard))) return
    setBusy(true)
    setFailure(undefined)
    try {
      const result = await api.release(category.form_key, input)
      setActive(result)
      load(result)
      setReason('')
      setNotice('Опубликована версия ' + result.version + '. Новые проверки будут использовать эту форму.')
      void cache.invalidateQueries({ queryKey: ['forms'] })
      void cache.invalidateQueries({ queryKey: ['releases', category.form_key] })
    } catch (error) {
      if (error instanceof ApiError && error.code === 'version_conflict') {
        showConflict()
      } else setFailure(error)
    } finally {
      setBusy(false)
    }
  }

  return <div className="editor">
    <div className="editor-nav">
      <button onClick={back} disabled={busy}><ArrowLeft />К формам</button>
      <div>
        <button onClick={() => setDialog('drafts')} disabled={busy}><FilePenLine />Черновики</button>
        <button onClick={() => setDialog('releases')} disabled={busy}><History />История версий</button>
      </div>
    </div>
    <div className="editor-head">
      <div>
        <h1>{category.title}</h1>
        <div className="version-line">
          <Version value={version} />
          <small>{status}</small>
        </div>
      </div>
      <div className="toolbar">
        <button className="secondary" disabled={busy || !!errors.length} onClick={() => setDialog('preview')}><Eye />Предпросмотр</button>
        <button className="secondary" disabled={!phoneCode} aria-haspopup="dialog"
          title={phoneCode ? undefined : 'Сначала сохраните актуальный черновик'}
          onClick={() => setDialog('phone')}><Smartphone />На телефоне</button>
        <button className={canSave ? 'primary' : 'secondary'} disabled={!canSave} onClick={() => save()}><Save />Сохранить черновик</button>
        <button className={canPublish ? 'primary' : 'secondary'} disabled={!canPublish} onClick={() => setDialog('publish')}><Send />Опубликовать</button>
      </div>
    </div>

    {notice && <Notice>{notice}</Notice>}
    {stale && <Notice error>
      Рабочая версия изменилась. Перенесите нужные правки в актуальную форму вручную.
      {conflict && <button className="link" disabled={busy} onClick={refresh}>Сравнить с актуальной</button>}
    </Notice>}
    {stale && active && !conflict && <div className="panel stack reference">
      <h2>Отличия от версии {version}</h2>
      <Comparison current={active.schema} target={schema} />
      <div><button className="primary" onClick={openCurrent}>Открыть актуальную форму</button></div>
    </div>}
    {reference && <details open className="panel reference">
      <summary>Прежние правки для ручного переноса</summary>
      <Comparison current={schema} target={reference} />
    </details>}
    {!!failure && !dialog && <Failure error={failure} />}
    {warning && <Notice error>{warning}</Notice>}
    <fieldset disabled={busy || stale} className="editor-grid" aria-label="Редактирование формы">
      <div className="stack">
        <div className="panel title-panel">
          <label>Название формы
            <input value={schema.title} aria-invalid={Boolean(titleProblem)}
              aria-describedby={titleProblem ? 'title-error' : undefined}
              onChange={event => change({ ...schema, title: event.target.value })} />
          </label>
          {titleProblem && <small id="title-error" role="alert">{titleProblem}</small>}
        </div>
        <FieldList fields={fields} selected={selected} errors={errors} update={update} choose={choose} add={() => setDialog('add')} />
      </div>
      <Settings fields={fields} selected={selected} errors={errors} update={update} labelRef={labelRef} />
    </fieldset>
    {dialog === 'add' && <AddField fields={fields} add={add} close={close} />}
    {dialog === 'phone' && phoneCode && draft && <PhonePreview code={phoneCode} draft={draft} close={close} />}
    {dialog === 'preview' && <Preview schema={schema} close={close} />}
    {(dialog === 'drafts' || dialog === 'releases') && <Revisions
      api={api} section={dialog} form={category.form_key} version={version} close={close}
      openDraft={openDraft} openRelease={(release, latest) => {
        if (latest.version > version) setActive(latest)
        setReason('')
        setDialog(release)
      }} />}
    {dialog === 'publish' && draft && <Publish key={draft.draft_id} api={api} active={active} draft={draft} failure={failure}
      busy={busy} close={close} correct={save} conflict={showConflict}
      confirm={acknowledgement => publish({ expected_version: version, draft_id: draft.draft_id, acknowledgement })} />}
    {typeof dialog === 'object' && <Snapshot active={active} release={dialog} failure={failure}
      busy={busy} close={close} setReason={setReason} reason={reason}
      confirm={() => publish({ expected_version: version, restore_version: dialog.version, reason: trimText(reason) })} />}
  </div>
}
