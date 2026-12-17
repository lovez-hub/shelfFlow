// Package fault contains the errors that are safe to return to a client.
package fault

import (
	"net/http"

	"shelfflow.local/core/internal/form"
)

type Error struct {
	Status  int               `json:"-"`
	Code    string            `json:"code"`
	Message string            `json:"message"`
	Fields  []form.FieldError `json:"field_errors,omitempty"`
}

func (e *Error) Error() string { return e.Code }

var (
	BadRequest      = &Error{Status: http.StatusBadRequest, Code: "bad_request", Message: "Проверьте параметры запроса и формат JSON."}
	Unauthorized    = &Error{Status: http.StatusUnauthorized, Code: "unauthorized", Message: "Проверьте логин и пароль или войдите заново."}
	Forbidden       = &Error{Status: http.StatusForbidden, Code: "forbidden", Message: "Для этой операции нужна другая роль."}
	NotFound        = &Error{Status: http.StatusNotFound, Code: "not_found", Message: "Запись не найдена."}
	TooLarge        = &Error{Status: http.StatusRequestEntityTooLarge, Code: "payload_too_large", Message: "Запрос превышает 64 КиБ."}
	Invalid         = &Error{Status: http.StatusUnprocessableEntity, Code: "invalid_input", Message: "Проверьте обязательные поля, их типы и ограничения."}
	Unavailable     = &Error{Status: http.StatusServiceUnavailable, Code: "unavailable", Message: "Сервис временно недоступен. Повторите попытку."}
	IDConflict      = Conflict("id_conflict", "Этот идентификатор уже использован для другого запроса.")
	VersionConflict = Conflict("version_conflict", "Форма изменилась. Откройте актуальную версию и перенесите правки.")
	ReviewChanged   = Conflict("review_changed", "Условия проверки изменились. Проверьте черновик ещё раз.")
	ReviewRequired  = Validation("review_required", "Исправьте расхождения или подтвердите выпуск и укажите причину.", nil)
	LineExists      = Conflict("line_exists", "Проверка этой строки уже начата. Проверьте свой журнал или обратитесь к менеджеру.")
	InvalidGrant    = Conflict("invalid_grant", "Не удалось подтвердить сохранённую версию. Обновите формы и проверьте ответы.")
	NoDamage        = Conflict("no_damage", "В этой строке нет подтверждённого повреждения упаковки.")
	ResultLocked    = Conflict("result_locked", "Проверка уже завершена с другими ответами.")
)

func Conflict(code, message string) *Error {
	return &Error{Status: http.StatusConflict, Code: code, Message: message}
}

func Validation(code, message string, fields []form.FieldError) *Error {
	return &Error{Status: http.StatusUnprocessableEntity, Code: code, Message: message, Fields: fields}
}
