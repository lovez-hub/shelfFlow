import { readFileSync } from 'node:fs'
import { expect, test } from 'vitest'
import type { FormSchema } from '../src/api/types'
import { checkAnswers, setAnswer } from '../src/preview/answers'

const schema: FormSchema = {
  schema_version: 1,
  title: 'Овощи',
  components: [
    { type: 'checkbox', id: 'intact', label: 'Без повреждений', required: true },
    {
      type: 'text_input', id: 'note', label: 'Комментарий', required: true, max_length: 2,
      visible_if: { field: 'intact', equals: false },
    },
  ],
}

test('an unanswered checkbox is distinct from an explicit no, even after toggling twice', () => {
  expect(checkAnswers(schema, {})).toEqual({
    visible: ['intact'], errors: [{ path: '/answers/intact', code: 'required' }],
  })
  const filled = { intact: false, note: '  🥬🍅  ' }
  expect(checkAnswers(schema, filled)).toEqual({ visible: ['intact', 'note'], errors: [] })
  const hidden = setAnswer(schema, filled, 'intact', true)
  expect(hidden).toEqual({ intact: true })
  expect(checkAnswers(schema, setAnswer(schema, hidden, 'intact', false))).toEqual({
    visible: ['intact', 'note'], errors: [{ path: '/answers/note', code: 'required' }],
  })
})

type AnswerCase = {
  name: string
  schema: FormSchema
  answers: Record<string, unknown>
  visible: string[]
  errors: { path: string; code: string }[]
}

const cases: AnswerCase[] = JSON.parse(readFileSync('../../contracts/cases/answers.json', 'utf8'))
test.each(cases)('shared answers — $name', ({ schema, answers, visible, errors }) => {
  expect(checkAnswers(schema, answers)).toEqual({ visible, errors })
})
