"""Validate the schema language without depending on HTTP or MongoDB."""

from dataclasses import dataclass
from typing import Annotated, Literal
from uuid import UUID

from pydantic import (
    BaseModel,
    BeforeValidator,
    ConfigDict,
    Field,
    StringConstraints,
    ValidationError,
    field_validator,
)

# Unicode White_Space plus the byte order mark, shared with the form clients.
TEXT_EDGES = (
    "\t\n\v\f\r \u0085\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006"
    "\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000\ufeff"
)


def trim_label(value: object) -> object:
    return value.strip(TEXT_EDGES) if isinstance(value, str) else value


FieldID = Annotated[str, StringConstraints(pattern=r"^[a-z][a-z0-9_]{0,39}$")]
Label = Annotated[str, StringConstraints(min_length=1, max_length=100), BeforeValidator(trim_label)]
Bound = Annotated[int, Field(ge=-1_000_000, le=1_000_000)]


class StrictModel(BaseModel):
    model_config = ConfigDict(strict=True, extra="forbid")


class Condition(StrictModel):
    field: FieldID
    equals: bool


class Component(StrictModel):
    id: FieldID
    label: Label
    required: bool
    visible_if: Condition | None = None

    @field_validator("visible_if")
    @classmethod
    def validate_condition(cls, value: Condition | None) -> Condition:
        if value is None:
            raise ValueError("Omit visible_if for unconditional fields")
        return value


class NumberInput(Component):
    type: Literal["number_input"]
    min: Bound
    max: Bound


class DatePicker(Component):
    type: Literal["date_picker"]


class Checkbox(Component):
    type: Literal["checkbox"]


class TextInput(Component):
    type: Literal["text_input"]
    max_length: int = Field(ge=1, le=500)


FormField = Annotated[NumberInput | DatePicker | Checkbox | TextInput, Field(discriminator="type")]


class FormSchema(StrictModel):
    schema_version: int = Field(ge=1, le=1)
    title: Label
    components: list[FormField] = Field(min_length=1, max_length=30)


class DraftInput(StrictModel):
    base_version: int = Field(ge=0, le=2**63 - 1)
    form: FormSchema = Field(alias="schema")


class InvalidSchema(ValueError):
    def __init__(self, errors: list[dict[str, str]]):
        self.errors = errors
        super().__init__("Invalid draft schema")


def _field_error(error: dict) -> dict[str, str]:
    location = list(error["loc"])
    reason = error["type"]
    # Pydantic adds the selected variant after the index of a discriminated union.
    if location[:2] == ["schema", "components"] and len(location) >= 4:
        del location[3]
    if reason in {"union_tag_invalid", "union_tag_not_found"}:
        location.append("type")
    path = "".join("/" + str(key).replace("~", "~0").replace("/", "~1") for key in location)
    code = {
        "missing": "required",
        "union_tag_not_found": "required",
        "union_tag_invalid": "unknown_type",
        "extra_forbidden": "unknown_field",
    }.get(reason, "invalid_value")
    return {"path": path, "code": code}


def parse_draft(body: object) -> dict:
    try:
        draft = DraftInput.model_validate(body)
    except ValidationError as exc:
        raise InvalidSchema([_field_error(item) for item in exc.errors()]) from None

    seen: set[str] = set()
    sources: set[str] = set()
    errors = []
    for index, field in enumerate(draft.form.components):
        path = f"/schema/components/{index}"
        if field.id in seen:
            errors.append({"path": f"{path}/id", "code": "duplicate_id"})
        seen.add(field.id)
        if isinstance(field, NumberInput) and field.min > field.max:
            errors.append({"path": f"{path}/max", "code": "invalid_range"})
        if field.visible_if is not None:
            if field.visible_if.field not in sources:
                errors.append({"path": f"{path}/visible_if/field", "code": "invalid_reference"})
        elif isinstance(field, Checkbox) and field.required:
            sources.add(field.id)
    if errors:
        raise InvalidSchema(errors)
    return draft.model_dump(by_alias=True, exclude_none=True)


@dataclass(frozen=True)
class Scope:
    store_id: UUID
    form_key: str
