import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/home_screen.dart';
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

  @override
  void initState() {
    super.initState();
    _initStore();
  }

  Future<void> _initStore() async {
    final results = await Future.wait<dynamic>([
      NotesStore.create(),
      Future<void>.delayed(const Duration(milliseconds: 520)),
    ]);
    if (!mounted) return;
    setState(() {
      _store = results.first as NotesStore;
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    if (store != null) {
      return SlideNotesApp(store: store);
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

  const SlideNotesApp({super.key, required this.store});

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
            home: HomeScreen(store: store),
          ),
        );
      },
    );
  }
}
