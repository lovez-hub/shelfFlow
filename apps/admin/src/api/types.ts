export type FormKey = 'dairy' | 'produce'

export type Category = {
  form_key: FormKey
  title: string
  current_version: number
}

export type Field = {
  id: string
  label: string
  required: boolean
  visible_if?: { field: string; equals: boolean }
} & (
  | { type: 'number_input'; min: number; max: number }
  | { type: 'date_picker' }
  | { type: 'checkbox' }
  | { type: 'text_input'; max_length: number }
)

export type FormSchema = { schema_version: 1; title: string; components: Field[] }
export type Answers = Record<string, string | boolean | number>
export type FieldError = { path: string; code: string }

export type Session = {
  token: string
  expires_at: string
  user: { id: string; role: 'employee' | 'manager'; store_id: string }
}

export type Page<T> = { items: T[]; next_cursor: string | null }

export type DraftInput = { base_version: number; schema: FormSchema }
export type Draft = DraftInput & {
  draft_id: string
  form_key: FormKey
  author_id: string
  created_at: string
}

export type ReviewCase = {
  name: 'unanswered' | 'intact' | 'missing_comment' | 'described'
  answers: Answers
  visible: string[]
  errors: FieldError[]
  expected_errors: FieldError[]
  expect_comment: boolean
  matches: boolean
}

export type DraftReview = {
  draft_id: string
  base_version: number
  review_id: string
  suite_version: string
  cases: ReviewCase[]
  override_reason?: string
}

export type Acknowledgement = { review_id: string; confirmed: true; reason: string }
type Restore = { restore_version: number; reason: string }
type Source = { draft_id: string; review?: DraftReview } | Restore
export type ReleaseInput = { expected_version: number } & (
  { draft_id: string; acknowledgement?: Acknowledgement } | Restore
)
export type Release = Source & {
  release_id: string
  form_key: FormKey
  version: number
  schema: FormSchema
  published_by: string
  published_at: string
}

export type DamageReceipt = { acknowledged_by: string; acknowledged_at: string }
export type PackageState = 'not_asked' | 'unanswered' | 'intact' | 'damaged'

export type InspectionSummary = {
  inspection_id: string
  form_key: FormKey
  delivery_ref: string
  line_no: number
  version: number
  employee_id: string
  status: 'in_progress' | 'completed'
  started_at: string
  package_state: PackageState
  answer_count: number
  acknowledgement?: DamageReceipt
}

export type Inspection = InspectionSummary & {
  schema: FormSchema
  result?: { inspection_id: string; version: number; answers: Answers; completed_at: string }
}

export type Filters = Partial<Pick<InspectionSummary, 'delivery_ref' | 'form_key' | 'status' | 'package_state'>>
