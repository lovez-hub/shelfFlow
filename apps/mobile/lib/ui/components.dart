import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../data/api_client.dart';
import '../l10n/app_localizations.dart';

const ink = Color(0xff123c35);
const teal = Color(0xff006d5b);
const lime = Color(0xffd7f583);
const mist = Color(0xfff1f6f5);
const muted = Color(0xff4b6761);
const line = Color(0xffd3e1dd);
const warning = Color(0xffa52f1d);
const sheetRadius = BorderRadius.all(Radius.circular(20));

extension ShelfContext on BuildContext {
  AppLocalizations get strings => AppLocalizations.of(this);
  TextTheme get typography => Theme.of(this).textTheme;
}

ThemeData shelfTheme() {
  const shape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(14)));
  final scheme = ColorScheme.fromSeed(seedColor: teal).copyWith(
    primary: teal,
    onPrimary: Colors.white,
    secondary: ink,
    error: warning,
    onSurface: ink,
    onSurfaceVariant: muted,
    surface: Colors.white,
    outline: line,
    surfaceContainerHighest: mist,
    primaryContainer: lime,
    onPrimaryContainer: ink,
  );
  final base = ThemeData(colorScheme: scheme);
  final text = base.textTheme.apply(bodyColor: ink, displayColor: ink);
  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(13),
    borderSide: BorderSide(color: color, width: width),
  );
  final button = FilledButton.styleFrom(
    backgroundColor: teal,
    foregroundColor: Colors.white,
    minimumSize: const Size(0, 56),
    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 18),
    shape: shape,
    textStyle: text.labelLarge!.copyWith(fontSize: 17, fontWeight: FontWeight.w700),
  );
  return base.copyWith(
    scaffoldBackgroundColor: mist,
    dividerColor: line,
    textTheme: text.copyWith(
      headlineLarge: text.headlineLarge!.copyWith(
        fontSize: 33,
        height: 1.12,
        letterSpacing: -1.2,
        fontWeight: FontWeight.w800,
      ),
      headlineSmall: text.headlineSmall!.copyWith(
        fontSize: 24,
        height: 1.15,
        letterSpacing: -0.5,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: text.titleMedium!.copyWith(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
      ),
      bodyLarge: text.bodyLarge!.copyWith(fontSize: 17, height: 1.36),
      bodyMedium: text.bodyMedium!.copyWith(color: muted, fontSize: 15, height: 1.4),
      labelMedium: text.labelMedium!.copyWith(
        fontWeight: FontWeight.w600,
        color: muted,
        fontSize: 13,
      ),
    ),
    appBarTheme: const AppBarThemeData(
      backgroundColor: mist,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 20,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: Colors.white,
      errorMaxLines: 5,
      helperMaxLines: 4,
      contentPadding: const EdgeInsets.symmetric(vertical: 17, horizontal: 16),
      border: border(line),
      enabledBorder: border(const Color(0xffb5c9c4)),
      focusedBorder: border(teal, 2),
      errorBorder: border(warning),
      focusedErrorBorder: border(warning, 2),
      hintStyle: text.bodyLarge!.copyWith(fontSize: 16, color: const Color(0xff58736e)),
    ),
    filledButtonTheme: FilledButtonThemeData(style: button),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        minimumSize: const Size(0, 52),
        side: const BorderSide(color: Color(0xffafc6c1)),
        foregroundColor: ink,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 48),
        textStyle: text.labelLarge!.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
  );
}

String localTime(DateTime instant) =>
    DateFormat('dd.MM.yyyy  ·  HH:mm', 'ru').format(instant.toLocal());
String localDate(String iso) => iso.split('-').reversed.join('.');

class Pane extends StatelessWidget {
  const Pane({super.key, required this.child, this.maxWidth = 640});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: child,
    ),
  );
}

class Brand extends StatelessWidget {
  const Brand({super.key, this.inverse = false});
  final bool inverse;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      CustomPaint(
        size: const Size.square(36),
        painter: ShelfMark(inverse: inverse),
      ),
      const SizedBox(width: 10),
      Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            'ShelfFlow',
            style: TextStyle(
              fontSize: 23,
              letterSpacing: -0.9,
              fontWeight: FontWeight.w800,
              color: inverse ? Colors.white : ink,
            ),
          ),
        ),
      ),
    ],
  );
}

class ShelfMark extends CustomPainter {
  const ShelfMark({this.inverse = false});
  final bool inverse;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 40, size.height / 40);
    void box(double left, double top, double w, double h, double radius, Color color) {
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top, w, h),
        Radius.circular(radius),
      );
      canvas.drawRRect(rect, Paint()..color = color);
    }

    box(0, 0, 40, 40, 10, inverse ? lime : ink);
    final color = inverse ? ink : lime;
    box(7, 27, 26, 3.5, 1.75, color);
    box(9, 13, 6, 11.5, 1.5, color);
    box(17, 8, 6, 16.5, 1.5, color);
    canvas.translate(27, 12);
    canvas.rotate(-0.2);
    box(-2.6, 0, 5.5, 12.5, 1.5, inverse ? teal : Colors.white);
    canvas.restore();
  }

  @override
  bool shouldRepaint(ShelfMark oldDelegate) => oldDelegate.inverse != inverse;
}

class ActionButton extends StatelessWidget {
  const ActionButton(
    this.label, {
    super.key,
    this.buttonKey,
    required this.onPressed,
    this.busy = false,
    this.icon,
  });
  final String label;
  final Key? buttonKey;
  final VoidCallback? onPressed;
  final bool busy;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => FilledButton(
    key: buttonKey,
    onPressed: busy ? null : onPressed,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy)
          const SizedBox.square(
            dimension: 21,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        else if (icon != null)
          Icon(icon, size: 23),
        if (busy || icon != null) const SizedBox(width: 10),
        Flexible(child: Text(label, textAlign: TextAlign.center)),
      ],
    ),
  );
}

class DraftLabel extends StatelessWidget {
  const DraftLabel(this.label, {super.key, this.icon = Icons.phone_iphone_rounded});
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 18, color: teal),
      const SizedBox(width: 8),
      Flexible(
        child: Text(label, style: context.typography.labelLarge!.copyWith(color: teal)),
      ),
    ],
  );
}

class Notice extends StatelessWidget {
  const Notice(this.message, {super.key, this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xffffede7),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.info_outline_rounded, color: warning, size: 21),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: context.typography.bodyMedium!.copyWith(color: warning),
                ),
              ),
            ],
          ),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: Text(context.strings.retry)),
        ],
      ),
    ),
  );
}

String failureMessage(ApiFailure failure) => switch (failure.code) {
  'invalid_draft' => 'Не удалось прочитать данные на телефоне. Проверьте повреждённую копию в списке проверок.',
  'local_line' => 'Эта строка уже есть на телефоне. Откройте её в списке проверок.',
  'no_cached_form' =>
    'Состав форм изменился. Обновите список проверок и выберите форму снова.',
  'line_exists' =>
    'Эта строка уже занята. Найдите её в своих проверках или обратитесь к менеджеру.',
  'id_conflict' => 'Идентификатор уже занят. Вернитесь в список и обновите его.',
  'employee_only' => 'Для приёмки нужна учётная запись сотрудника. Менеджер может проверить черновик по QR-коду.',
  'manager_only' => 'Просматривать черновики может только менеджер этого магазина.',
  'expired' => 'Срок сессии истёк. Войдите снова.',
  'draft_storage' => 'Нет доступа к черновикам. Разблокируйте телефон и повторите попытку.',
  'storage' =>
    'Не удалось получить доступ к защищённому хранилищу. Разблокируйте устройство.',
  'cleanup_incomplete' => 'Не удалось завершить выход. На телефоне могли остаться данные. Разблокируйте устройство и повторите выход.',
  'revoke_failed' => 'Вы вышли на этом устройстве. Сервер не подтвердил завершение сессии.',
  'unsupported_schema' ||
  'schema_incompatible' ||
  'unsupported_schema_version' => 'Обновите приложение, чтобы открыть эту версию формы.',
  'network' => 'Не удалось связаться с сервером. Проверьте подключение и повторите попытку.',
  'invalid_response' => 'Не удалось прочитать ответ сервера. Повторите попытку.',
  _ => switch (failure.status) {
    401 => 'Проверьте логин и пароль.',
    403 => 'У вас нет доступа к этой операции.',
    404 => 'Запись недоступна. Обновите список и попробуйте снова.',
    413 => 'Слишком большой объём данных. Сократите текст.',
    422 => 'Проверьте введённые данные.',
    _ => 'Сервис временно недоступен. Повторите попытку.',
  },
};

class StatusLabel extends StatelessWidget {
  const StatusLabel({super.key, required this.completed});
  final bool completed;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: completed ? const Color(0xffe6f4f0) : lime,
      borderRadius: BorderRadius.circular(9),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            completed ? Icons.check_circle_outline_rounded : Icons.schedule_rounded,
            size: 17,
            color: ink,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              completed ? context.strings.completed : context.strings.inProgress,
              style: context.typography.labelMedium!.copyWith(
                color: ink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class LabeledInput extends StatelessWidget {
  const LabeledInput({super.key, required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(child: Text(label, style: context.typography.titleMedium)),
      const SizedBox(height: 8),
      Semantics(label: label, child: child),
    ],
  );
}
