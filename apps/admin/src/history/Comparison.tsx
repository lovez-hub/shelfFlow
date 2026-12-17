import type { FormSchema } from '../api/types'
import { compare } from './compare'

const labels = { added: 'Добавлено', changed: 'Изменено', removed: 'Удалено' }

export function Comparison({ current, target }: { current?: FormSchema; target: FormSchema }) {
  const changes = compare(current, target)
  if (!changes.length) return <p className="muted">Форма совпадает с рабочей версией.</p>
  return <ul className="changes">
    {changes.map(change =>
      <li key={change.id ?? '$title'}>
        <div>
          <strong className={change.kind}>{labels[change.kind]}</strong>
          <span>{change.id ?? 'Название формы'}</span>
        </div>
        {change.before && <p className="muted"><span className="sr-only">Было. </span><del>{change.before}</del></p>}
        {change.after && <p><span className="sr-only">Станет. </span>{change.after}</p>}
      </li>)}
  </ul>
}
