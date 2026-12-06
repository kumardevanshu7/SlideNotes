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

  @override
  void initState() {
    super.initState();
    _initStore();
  }

  Future<void> _initStore() async {
    Future<({NotesStore store, AuthSyncService authSync})> initAll() async {
      final store = await NotesStore.create();
      final authSync = AuthSyncService(store: store);
      await authSync.hydrateCachedSession();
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
      return;
    }
    setState(() {
      _store = loaded.store;
      _authSync = loaded.authSync;
    });
  }

  @override
  void dispose() {
    _authSync?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final authSync = _authSync;
    if (store != null) {
      return SlideNotesApp(store: store, authSync: authSync);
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
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final isDark = store.isDarkMode;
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
