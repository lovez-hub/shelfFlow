import { TriangleAlert } from 'lucide-react'
import type { DraftReview, FieldError, FormSchema, ReviewCase } from '../api/types'

export const titles = {
  unanswered: 'Нет ответа',
  intact: 'Упаковка цела',
  missing_comment: 'Есть повреждение, текст пуст',
  described: 'Есть повреждение и текст',
}

export const expected = {
  unanswered: 'Нужен ответ о повреждении',
  intact: 'Проверка пройдёт без комментария',
  missing_comment: 'Потребуется комментарий',
  described: 'Ответы можно отправить',
}

function includes(issues: FieldError[], issue: FieldError) {
  return issues.some(other => other.path === issue.path && other.code === issue.code)
}

function unexpected(issue: FieldError, item: ReviewCase, schema: FormSchema) {
  const id = issue.path.slice('/answers/'.length)
  const field = schema.components.find(component => component.id === id)
  const label = field?.label ?? id
  if (issue.code === 'unknown') return 'В форме больше нет поля «' + id + '»'
  if (issue.code === 'hidden') return 'Ответ в скрытом поле «' + label + '» будет отклонён'
  if (issue.code === 'required') return item.name === 'intact' && id === 'comment'
    ? 'Для целой упаковки требуется текст' : 'Нужно заполнить поле «' + label + '»'
  if (issue.code === 'out_of_range' && field?.type === 'number_input') {
    return 'Поле «' + label + '» принимает значения от ' + field.min + ' до ' + field.max
  }
  if (issue.code === 'too_long' && field?.type === 'text_input') {
    return 'Поле «' + label + '» допускает не больше ' + field.max_length + ' символов'
  }
  return 'Проверьте значение поля «' + label + '»'
}

export function consequence(item: ReviewCase, schema: FormSchema) {
  if (item.matches) return expected[item.name]
  const extra = item.errors.filter(issue => !includes(item.expected_errors, issue))
  const messages = extra.map(issue => unexpected(issue, item, schema))
  const alreadyHidden = (name: string) => extra.some(issue =>
    issue.path === '/answers/' + name && (issue.code === 'hidden' || issue.code === 'unknown'))
  if (!item.visible.includes('damaged') && !alreadyHidden('damaged')) {
    messages.push(schema.components.some(field => field.id === 'damaged')
      ? 'Вопрос о повреждении скрыт' : 'Вопрос о повреждении удалён')
  }
  if (item.visible.includes('comment') !== item.expect_comment && !alreadyHidden('comment')) {
    if (item.expect_comment) {
      messages.push(schema.components.some(field => field.id === 'comment')
        ? 'Комментарий скрыт' : 'Поле комментария удалено')
    } else if (!extra.some(issue => issue.path === '/answers/comment' && issue.code === 'required')) {
      messages.push('Комментарий будет виден')
    }
  }
  for (const required of item.expected_errors) {
    if (includes(item.errors, required)) continue
    messages.push(required.path === '/answers/comment'
      ? 'Описание дефекта не требуется' : 'Ответ о повреждении не требуется')
  }
  return messages.join('. ')
}

export function discrepancyCount(count: number) {
  return count + (count === 1 ? ' расхождение' : ' расхождения')
}

export function Consequences({ review, schema }: { review: DraftReview; schema: FormSchema }) {
  return <ul className="review-consequences">
    {review.cases.filter(item => !item.matches).map(item =>
      <li key={item.name}><strong>{titles[item.name]}.</strong> {consequence(item, schema)}.</li>)}
  </ul>
}

export function ReviewRecord({ review, schema, details }: { review: DraftReview; schema: FormSchema; details: boolean }) {
  const count = review.cases.filter(item => !item.matches).length
  if (!count) return <small>Все примеры совпали · {review.cases.length} из {review.cases.length}</small>
  return <div className="review-record">
    <strong><TriangleAlert /> {discrepancyCount(count)} из {review.cases.length}</strong>
    <p><b>Причина выпуска</b> · {review.override_reason}</p>
    {details && <>
      <Consequences review={review} schema={schema} />
      <small>Набор примеров {review.suite_version} · Базовая версия {review.base_version}</small>
    </>}
  </div>
}
