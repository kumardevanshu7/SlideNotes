import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/home_screen.dart';
import 'services/auth_sync_service.dart';
import 'state/notes_store.dart';
import 'theme/app_theme.dart';
import 'widgets/skeleton_loaders.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SlideNotesBootstrapApp());
}

class SlideNotesBootstrapApp extends StatefulWidget {
  const SlideNotesBootstrapApp({super.key});

  @override
  State<SlideNotesBootstrapApp> createState() => _SlideNotesBootstrapAppState();
}

class _SlideNotesBootstrapAppState extends State<SlideNotesBootstrapApp> {
  NotesStore? _store;
  AuthSyncService? _authSync;
  String? _initError;

  @override
  void initState() {
    super.initState();
    _initStore();
  }

  Future<void> _initStore() async {
    setState(() => _initError = null);
    try {
      Future<({NotesStore store, AuthSyncService authSync})> initAll() async {
        final store = await NotesStore.create();
        final authSync = AuthSyncService(store: store);
        try {
          await authSync.hydrateCachedSession();
        } catch (_) {
          // Non-fatal: continue startup even if cached session hydration fails
        }
        return (store: store, authSync: authSync);
      }

      final results = await Future.wait<dynamic>([
        initAll(),
        Future<void>.delayed(const Duration(milliseconds: 520)),
      ]);
      final loaded =
          results.first as ({NotesStore store, AuthSyncService authSync});
      if (!mounted) {
        loaded.authSync.dispose();
        loaded.store.dispose();
        return;
      }
      setState(() {
        _store = loaded.store;
        _authSync = loaded.authSync;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _continueInMemoryFallback() async {
    final store = NotesStore();
    await store.load();
    store.loadRecoveryWarning =
        'Local storage hit a startup error; running in temporary mode.';
    final authSync = AuthSyncService(store: store);
    if (!mounted) {
      authSync.dispose();
      store.dispose();
      return;
    }
    setState(() {
      _initError = null;
      _store = store;
      _authSync = authSync;
    });
  }

  @override
  void dispose() {
    _authSync?.dispose();
    _store?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final authSync = _authSync;
    if (store != null) {
      return SlideNotesApp(store: store, authSync: authSync);
    }

    if (_initError != null) {
      return MaterialApp(
        title: 'Slide Notes',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.system,
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 46,
                      color: AppColors.unimpCoral,
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Could Not Load Local Storage',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _initError!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: _initStore,
                      child: const Text('Retry'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _continueInMemoryFallback,
                      child: const Text('Continue in Temporary Mode'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return MaterialApp(
      title: 'Slide Notes',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.system,
      home: const AppStartupSkeletonScreen(),
    );
  }
}

class SlideNotesApp extends StatelessWidget {
  final NotesStore store;
  final AuthSyncService? authSync;

  const SlideNotesApp({super.key, required this.store, this.authSync});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: store.darkModeNotifier,
      builder: (context, isDark, _) {
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarColor:
                isDark ? AppColors.darkCanvas : AppColors.lightCanvas,
            systemNavigationBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
          ),
          child: MaterialApp(
            title: 'Slide Notes',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
            themeAnimationDuration: const Duration(milliseconds: 420),
            themeAnimationCurve: Curves.easeInOutCubic,
            home: HomeScreen(store: store, authSync: authSync),
          ),
        );
      },
    );
  }
}
