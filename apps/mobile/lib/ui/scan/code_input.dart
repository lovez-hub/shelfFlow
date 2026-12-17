import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../data/optical.dart';
import '../components.dart';

class CodeInput<T extends Object> extends StatefulWidget {
  const CodeInput({super.key, required this.preview, required this.parse});
  final bool preview;
  final T Function(String value) parse;

  @override
  State<CodeInput<T>> createState() => _CodeInputState<T>();
}

class _CodeInputState<T extends Object> extends State<CodeInput<T>> {
  final _manual = TextEditingController();
  bool _camera = false;
  bool _reading = false;
  bool _accepted = false;
  String? _message;

  @override
  void dispose() {
    _manual.dispose();
    super.dispose();
  }

  void _read(String raw) {
    if (_accepted || !mounted || ModalRoute.of(context)?.isCurrent != true) return;
    try {
      final result = widget.parse(raw);
      _accepted = true;
      Navigator.pop(context, result);
    } on FormatException catch (error) {
      setState(() {
        _camera = false;
        _message = widget.preview
            ? 'Нужен QR-код сохранённого черновика ShelfFlow.'
            : switch (error.message) {
                'checksum' => 'Неверная контрольная цифра GTIN. Проверьте код на упаковке.',
                'date' => 'В коде неверная дата. Проверьте срок годности на этикетке.',
                'duplicate' || 'separator' =>
                  'Неоднозначная этикетка. Проверьте разделители и повторяющиеся поля.',
                _ => 'Не удалось прочитать этикетку. Укажите GTIN или код GS1 с полем (01).',
              };
      });
    }
  }

  void _detect(BarcodeCapture capture) {
    if (!_camera || !mounted || _accepted || _reading) return;
    try {
      final codes = capture.barcodes
          .where(
            (item) => widget.preview
                ? item.format == BarcodeFormat.qrCode
                : const {
                    BarcodeFormat.dataMatrix,
                    BarcodeFormat.code128,
                    BarcodeFormat.qrCode,
                    BarcodeFormat.ean13,
                    BarcodeFormat.ean8,
                    BarcodeFormat.upcA,
                    BarcodeFormat.itf14,
                  }.contains(item.format),
          )
          .map((item) => item.rawValue)
          .whereType<String>();
      _read(singleCode(codes));
    } on FormatException {
      setState(() => _message = 'Наведите камеру на один подходящий код.');
    }
  }

  Future<void> _image() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _camera = false;
      _reading = true;
      _message = null;
    });
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        requestFullMetadata: false,
        maxWidth: 2048,
        maxHeight: 2048,
      );
      if (file == null || !mounted) return;
      if (await file.length() > 16 * 1024 * 1024) throw const FormatException('size');
      final code = await decodeImageCode(await file.readAsBytes(), preview: widget.preview);
      _read(code);
    } on FormatException {
      if (mounted) {
        setState(
          () => _message = 'Нужен чёткий снимок с одним кодом. Попробуйте другое фото или введите код вручную.',
        );
      }
    } on Exception {
      if (mounted) {
        setState(
          () => _message =
              'Не удалось открыть фото. Проверьте разрешения или введите код вручную.',
        );
      }
    } finally {
      if (mounted && !_accepted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(),
    body: SafeArea(
      top: false,
      child: Pane(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.preview ? 'Черновик по QR' : 'Этикетка GS1',
                style: context.typography.headlineLarge,
              ),
              const SizedBox(height: 10),
              Text(
                widget.preview
                    ? 'В редакторе откройте «На телефоне». После сканирования войдите как менеджер магазина.'
                    : 'Проверьте код товара и срок годности перед заполнением. Фото останется на телефоне.',
              ),
              const SizedBox(height: 20),
              if (_camera) ...[
                ClipRRect(
                  borderRadius: sheetRadius,
                  child: AspectRatio(
                    aspectRatio: 1.28,
                    child: MobileScanner(
                      onDetect: _detect,
                      errorBuilder: (_, error) => CameraNotice(
                        denied: error.errorCode == MobileScannerErrorCode.permissionDenied,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              ActionButton(
                _camera ? 'Остановить камеру' : 'Сканировать камерой',
                icon: _camera ? Icons.close_rounded : Icons.qr_code_scanner_rounded,
                onPressed: _reading
                    ? null
                    : () {
                        FocusScope.of(context).unfocus();
                        setState(() {
                          _camera = !_camera;
                          _message = null;
                        });
                      },
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _reading ? null : _image,
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Выбрать снимок'),
              ),
              if (_reading) ...[const SizedBox(height: 14), const LinearProgressIndicator()],
              const SizedBox(height: 24),
              LabeledInput(
                label: widget.preview ? 'Код черновика' : 'Код с упаковки',
                child: TextField(
                  key: const ValueKey('manual-code'),
                  controller: _manual,
                  enabled: !_reading,
                  autocorrect: false,
                  enableSuggestions: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  decoration: InputDecoration(
                    hintText: widget.preview
                        ? 'Вставьте код из редактора'
                        : 'GTIN или (01)…(17)…',
                  ),
                  onTap: () {
                    if (_camera) setState(() => _camera = false);
                  },
                  onChanged: (_) {
                    if (_message != null) setState(() => _message = null);
                  },
                  onSubmitted: _read,
                ),
              ),
              if (_message case final message?) ...[
                const SizedBox(height: 12),
                Notice(message),
              ],
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _reading ? null : () => _read(_manual.text),
                child: const Text('Продолжить'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class CameraNotice extends StatelessWidget {
  const CameraNotice({super.key, required this.denied});
  final bool denied;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Notice(
      denied
          ? 'Нет доступа к камере. Разрешите доступ в настройках или выберите снимок.'
          : 'Камера недоступна. Выберите снимок или введите код вручную.',
    ),
  );
}
