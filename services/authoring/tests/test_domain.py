import json
from pathlib import Path

import pytest

from app import domain

CASES = json.loads((Path(__file__).parents[3] / "contracts/cases/schemas.json").read_text())
CHECKBOX = {"id": "ok", "type": "checkbox", "required": True, "label": "Принято"}


def draft(*components, **schema):
    return {
        "base_version": 0,
        "schema": {
            "schema_version": 1,
            "title": "Проверка",
            "components": list(components),
            **schema,
        },
    }


@pytest.mark.parametrize("case", CASES, ids=lambda case: case["name"])
def test_shared_schemas(case):
    body = {"base_version": 0, "schema": case["schema"]}
    if case["valid"]:
        assert domain.parse_draft(body) == body
    else:
        with pytest.raises(domain.InvalidSchema):
            domain.parse_draft(body)


@pytest.mark.parametrize(
    ("body", "path"),
    [
        (draft(CHECKBOX) | {"base_version": True}, "/base_version"),
        (draft(CHECKBOX) | {"base_version": -1}, "/base_version"),
        (draft(CHECKBOX) | {"base_version": 2**63}, "/base_version"),
        (draft(CHECKBOX) | {"author_id": "forged"}, "/author_id"),
        (draft(CHECKBOX, schema_version=1.0), "/schema/schema_version"),
        (draft(CHECKBOX, title="🧀" * 101), "/schema/title"),
        (draft(CHECKBOX, CHECKBOX), "/schema/components/1/id"),
        (draft(CHECKBOX | {"id": "x" * 41}), "/schema/components/0/id"),
        (draft(CHECKBOX | {"required": 1}), "/schema/components/0/required"),
        (draft(CHECKBOX | {"type": "button"}), "/schema/components/0/type"),
        (draft({"id": "unknown"}), "/schema/components/0/type"),
        (draft(CHECKBOX | {"a/b~": "extra"}), "/schema/components/0/a~1b~0"),
        (draft(CHECKBOX | {"visible_if": None}), "/schema/components/0/visible_if"),
        (
            draft(CHECKBOX | {"visible_if": {"field": "ok", "equals": False}}),
            "/schema/components/0/visible_if/field",
        ),
        (
            draft(CHECKBOX | {"visible_if": {"field": "ok", "equals": "true"}}),
            "/schema/components/0/visible_if/equals",
        ),
        (
            draft(CHECKBOX | {"type": "number_input", "min": 2, "max": 1}),
            "/schema/components/0/max",
        ),
        (
            draft(CHECKBOX | {"type": "number_input", "min": 0.0, "max": 0}),
            "/schema/components/0/min",
        ),
        (
            draft(CHECKBOX | {"type": "text_input", "max_length": 0}),
            "/schema/components/0/max_length",
        ),
        (draft(*(CHECKBOX | {"id": f"f{i}"} for i in range(31))), "/schema/components"),
    ],
)
def test_invalid_input_points_to_original_json(body, path):
    with pytest.raises(domain.InvalidSchema) as caught:
        domain.parse_draft(body)
    assert caught.value.errors[0]["path"] == path
    assert caught.value.errors[0]["code"]


def test_normalized_labels_and_maximum_valid_form():
    source = CHECKBOX | {"id": "x" * 40, "label": " 🧀 "}
    condition = {"field": "x" * 40, "equals": False}
    followers = [CHECKBOX | {"id": f"f{i}", "visible_if": condition} for i in range(29)]
    result = domain.parse_draft(draft(source, *followers, title="\u00a0" + "🥛" * 100 + " "))
    assert result == draft(source | {"label": "🧀"}, *followers, title="🥛" * 100)
