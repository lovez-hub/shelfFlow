import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../domain/preview.dart';
import '../components.dart';
import '../scan/code_input.dart';
import 'preview_view.dart';
import 'session_view_model.dart';

class LoginView extends StatefulWidget {
  const LoginView({super.key});

  @override
  State<LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<LoginView> {
  final _login = TextEditingController();
  final _password = TextEditingController();
  bool _obscure = true;
  bool _attempted = false;

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _preview() async {
    FocusScope.of(context).unfocus();
    _password.clear();
    final navigator = Navigator.of(context);
    final address = await navigator.push<PreviewAddress>(
      MaterialPageRoute(
        builder: (_) => CodeInput<PreviewAddress>(preview: true, parse: PreviewAddress.parse),
      ),
    );
    if (!mounted || address == null) return;
    await navigator.push<void>(
      MaterialPageRoute(builder: (_) => PreviewView(address: address)),
    );
  }

  void _signIn() {
    final auth = context.read<SessionViewModel>();
    if (auth.busy || auth.cleanupNeeded) return;
    if (_login.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _attempted = true);
      return;
    }
    FocusScope.of(context).unfocus();
    auth.login(_login.text.trim(), _password.text);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<SessionViewModel>();
    final strings = context.strings;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        body: Stack(
          children: [
            const FractionallySizedBox(
              heightFactor: .4,
              widthFactor: 1,
              child: ColoredBox(color: ink),
            ),
            SafeArea(
              child: Pane(
                maxWidth: 520,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final margin = (constraints.maxHeight * .08).clamp(12.0, 70.0);
                    return SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(20, margin, 20, 32),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const Expanded(
                                child: Padding(
                                  padding: EdgeInsets.only(left: 6),
                                  child: Brand(inverse: true),
                                ),
                              ),
                              if (constraints.maxWidth >= 350 && constraints.maxHeight > 500)
                                const CustomPaint(size: Size(100, 72), painter: _Products()),
                            ],
                          ),
                          SizedBox(height: margin * .65),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: sheetRadius,
                              color: Colors.white,
                              border: Border.all(color: line),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(22, 26, 22, 24),
                              child: AutofillGroup(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      'Приёмка товара',
                                      style: context.typography.headlineLarge,
                                    ),
                                    const SizedBox(height: 10),
                                    const Text(
                                      'Войдите под своей учётной записью сотрудника.',
                                    ),
                                    const SizedBox(height: 28),
                                    LabeledInput(
                                      label: strings.login,
                                      child: TextField(
                                        key: const ValueKey('login'),
                                        controller: _login,
                                        enabled: !auth.busy && !auth.cleanupNeeded,
                                        autocorrect: false,
                                        enableSuggestions: false,
                                        autofillHints: const [AutofillHints.username],
                                        textInputAction: TextInputAction.next,
                                        decoration: InputDecoration(
                                          prefixIcon: const Icon(
                                            Icons.person_outline_rounded,
                                          ),
                                          errorText: _attempted && _login.text.trim().isEmpty
                                              ? strings.required
                                              : null,
                                        ),
                                        onChanged: (_) {
                                          if (_attempted) setState(() => _attempted = false);
                                        },
                                      ),
                                    ),
                                    const SizedBox(height: 18),
                                    LabeledInput(
                                      label: strings.password,
                                      child: TextField(
                                        key: const ValueKey('password'),
                                        controller: _password,
                                        enabled: !auth.busy && !auth.cleanupNeeded,
                                        autofillHints: const [AutofillHints.password],
                                        obscureText: _obscure,
                                        autocorrect: false,
                                        enableSuggestions: false,
                                        textInputAction: TextInputAction.done,
                                        onSubmitted: (_) => _signIn(),
                                        decoration: InputDecoration(
                                          prefixIcon: const Icon(Icons.lock_outline_rounded),
                                          errorText: _attempted && _password.text.isEmpty
                                              ? strings.required
                                              : null,
                                          suffixIcon: IconButton(
                                            tooltip: _obscure
                                                ? 'Показать пароль'
                                                : 'Скрыть пароль',
                                            onPressed: () =>
                                                setState(() => _obscure = !_obscure),
                                            icon: Icon(
                                              _obscure
                                                  ? Icons.visibility_outlined
                                                  : Icons.visibility_off_outlined,
                                            ),
                                          ),
                                        ),
                                        onChanged: (_) {
                                          if (_attempted) setState(() => _attempted = false);
                                        },
                                      ),
                                    ),
                                    if (auth.failure case final failure?) ...[
                                      const SizedBox(height: 16),
                                      Notice(failureMessage(failure)),
                                    ],
                                    const SizedBox(height: 24),
                                    ActionButton(
                                      auth.cleanupNeeded ? 'Повторить выход' : strings.signIn,
                                      onPressed: auth.cleanupNeeded ? auth.logout : _signIn,
                                      busy: auth.busy,
                                      icon: auth.cleanupNeeded
                                          ? Icons.logout_rounded
                                          : Icons.login_rounded,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          TextButton.icon(
                            onPressed: auth.busy || auth.cleanupNeeded ? null : _preview,
                            icon: const Icon(Icons.qr_code_rounded),
                            label: const Text('Проверить черновик'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Products extends CustomPainter {
  const _Products();

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = const Color(0xff82b6a6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final carton = Path()
      ..moveTo(13, 61)
      ..lineTo(13, 23)
      ..lineTo(24, 11)
      ..lineTo(24, 6)
      ..lineTo(43, 6)
      ..lineTo(43, 11)
      ..lineTo(54, 23)
      ..lineTo(54, 61)
      ..close()
      ..moveTo(24, 11)
      ..lineTo(43, 11)
      ..lineTo(32, 23)
      ..lineTo(32, 61)
      ..moveTo(13, 23)
      ..lineTo(54, 23);
    canvas.drawPath(carton, stroke);
    final label = RRect.fromRectAndRadius(
      const Rect.fromLTWH(18, 30, 9, 17),
      const Radius.circular(2),
    );
    canvas.drawRRect(label, Paint()..color = lime);
    final fruit = Path()
      ..moveTo(68, 34)
      ..cubicTo(45, 22, 50, 62, 64, 61)
      ..quadraticBezierTo(68, 59, 72, 61)
      ..cubicTo(86, 62, 91, 22, 68, 34)
      ..close();
    canvas.drawPath(fruit, Paint()..color = ink);
    canvas.drawPath(fruit, stroke);
    canvas.drawLine(const Offset(68, 33), const Offset(66, 22), stroke);
    final leaf = Path()
      ..moveTo(70, 27)
      ..quadraticBezierTo(70, 16, 84, 16)
      ..quadraticBezierTo(83, 27, 70, 27);
    canvas.drawPath(leaf, Paint()..color = lime);
    canvas.drawLine(const Offset(6, 66), const Offset(92, 66), stroke);
  }

  @override
  bool shouldRepaint(_Products oldDelegate) => false;
}
