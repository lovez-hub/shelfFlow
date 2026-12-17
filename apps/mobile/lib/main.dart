import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'data/api_client.dart';
import 'data/session_repository.dart';
import 'l10n/app_localizations.dart';
import 'ui/components.dart';
import 'ui/journal/journal_view.dart';
import 'ui/session/login_view.dart';
import 'ui/session/session_view_model.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  const configured = String.fromEnvironment('API_BASE_URL');
  final local = Platform.isAndroid ? '10.0.2.2' : '127.0.0.1';
  final base = apiUri(
    configured.isEmpty ? 'http://$local:8080/api/v1' : configured,
    development: kDebugMode,
  );
  if (base == null) {
    runApp(
      MaterialApp(
        theme: shelfTheme(),
        home: const Scaffold(
          body: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Notice(
                'Неверный адрес сервера. Укажите адрес HTTPS в API_BASE_URL при сборке.',
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }
  runApp(ShelfFlow(base: base, client: http.Client(), store: SecureSessionStore(base)));
}

class ShelfFlow extends StatelessWidget {
  const ShelfFlow({super.key, required this.base, required this.client, required this.store});
  final Uri base;
  final http.Client client;
  final SessionStore store;

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider(
    create: (_) => SessionViewModel(base, client, store)..restore(),
    child: const _SessionGate(),
  );
}

class _SessionGate extends StatefulWidget {
  const _SessionGate();
  @override
  State<_SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<_SessionGate> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: context.read<SessionViewModel>().checkExpiry);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<SessionViewModel>();
    final repository = auth.inspections;
    return MaterialApp(
      key: ObjectKey(auth.session),
      debugShowCheckedModeBanner: false,
      title: 'ShelfFlow',
      theme: shelfTheme(),
      locale: const Locale('ru'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: auth.restoring
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : repository == null
          ? const LoginView()
          : JournalView(repository: repository),
    );
  }
}
