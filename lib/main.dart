import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:smooth_page_indicator/smooth_page_indicator.dart';
import 'package:flutter_chat_ui/flutter_chat_ui.dart';
import 'package:flutter_chat_types/flutter_chat_types.dart' as types;
import 'package:fl_chart/fl_chart.dart';
import 'dart:math';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:panorama/panorama.dart';
import 'dart:convert';

// A global list to store happy memories. This is accessible from all widgets in this file.
List<HappyMoment> happyMoments = [];
// A global map to store mood history over time.
Map<DateTime, int> globalMoodHistory = {};
// Indicates whether data was loaded from persistence
bool _globalDataLoaded = false;

const String _kHappyMomentsKey = 'happy_moments';
const String _kMoodHistoryKey = 'mood_history';
const String _kUsernameKey = 'username';
const String _kProgramStepsDoneKey = 'program_steps_done';
const String _kStreakCountKey = 'streak_count';
const String _kLastSessionDateKey = 'last_session_date';
const String _kThemeSeedKey = 'theme_seed';
const String _kThemeDarkKey = 'theme_dark';

// Global theme notifiers so the entire app can react to theme changes
final ValueNotifier<Color> appSeedColor = ValueNotifier<Color>(const Color(0xFF1976D2)); // Blue 700
final ValueNotifier<bool> appDarkMode = ValueNotifier<bool>(false);

// A data model for a happy memory.
class HappyMoment {
  final DateTime date;
  final String title;
  final String description;
  final int mood;

  HappyMoment({
    required this.date,
    required this.title,
    required this.description,
    required this.mood,
  });

  Map<String, dynamic> toJson() => {
    'date': date.toIso8601String(),
    'title': title,
    'description': description,
    'mood': mood,
  };

  static HappyMoment fromJson(Map<String, dynamic> json) => HappyMoment(
    date: DateTime.parse(json['date'] as String),
    title: json['title'] as String,
    description: json['description'] as String,
    mood: json['mood'] as int,
  );
}

// Persistence helpers
Future<void> loadHappyMomentsFromPrefs() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_kHappyMomentsKey);
  if (raw != null && raw.isNotEmpty) {
    final List<dynamic> list = jsonDecode(raw) as List<dynamic>;
    happyMoments = list.map((e) => HappyMoment.fromJson(e as Map<String, dynamic>)).toList();
  }
}

Future<void> saveHappyMomentsToPrefs() async {
  final prefs = await SharedPreferences.getInstance();
  final encoded = jsonEncode(happyMoments.map((e) => e.toJson()).toList());
  await prefs.setString(_kHappyMomentsKey, encoded);
  await _syncHappyMomentsToFirestore();
}

Future<void> loadMoodHistoryFromPrefs() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_kMoodHistoryKey);
  if (raw != null && raw.isNotEmpty) {
    final Map<String, dynamic> map = jsonDecode(raw) as Map<String, dynamic>;
    globalMoodHistory = map.map((k, v) => MapEntry(DateTime.parse(k), v as int));
  }
}

Future<void> saveMoodHistoryToPrefs() async {
  final prefs = await SharedPreferences.getInstance();
  final map = globalMoodHistory.map((k, v) => MapEntry(k.toIso8601String(), v));
  await prefs.setString(_kMoodHistoryKey, jsonEncode(map));
  await _syncMoodHistoryToFirestore();
}

// Legacy function - now handled by proper email/password auth
// Keeping for backward compatibility
Future<bool> upsertUserProfile(String username) async {
  debugPrint('upsertUserProfile: Legacy function called - using email/password auth instead');
  return false;
}

// Cloud sync helpers
Future<String?> _ensureAnonymousUser() async {
  try {
    final current = FirebaseAuth.instance.currentUser;
    if (current != null) return current.uid;
    final cred = await FirebaseAuth.instance.signInAnonymously();
    return cred.user?.uid;
  } catch (e) {
    debugPrint('Auth error: $e');
    return null;
  }
}

Future<void> _syncHappyMomentsToFirestore() async {
  try {
    final uid = await _ensureAnonymousUser();
    if (uid == null) return;
    final col = FirebaseFirestore.instance.collection('users').doc(uid).collection('happy_moments');
    // Write/overwrite each moment by date millis id
    for (final m in happyMoments) {
      final id = m.date.millisecondsSinceEpoch.toString();
      await col.doc(id).set({
        'date': m.date.toUtc(),
        'title': m.title,
        'description': m.description,
        'mood': m.mood,
      }, SetOptions(merge: true));
    }
  } catch (e) {
    debugPrint('Sync happy_moments failed: $e');
  }
}

Future<void> _syncMoodHistoryToFirestore() async {
  try {
    final uid = await _ensureAnonymousUser();
    if (uid == null) return;
    final doc = FirebaseFirestore.instance.collection('users').doc(uid).collection('mood_history').doc('by_date');
    final map = globalMoodHistory.map((k, v) => MapEntry(k.toIso8601String(), v));
    await doc.set({'entries': map}, SetOptions(merge: true));
  } catch (e) {
    debugPrint('Sync mood_history failed: $e');
  }
}

// Programs data and persistence
class ProgramStep {
  final String id;
  final String title;
  final String description;
  const ProgramStep({required this.id, required this.title, required this.description});
}

class ProgramItem {
  final String id;
  final String title;
  final String subtitle;
  final List<ProgramStep> steps;
  const ProgramItem({required this.id, required this.title, required this.subtitle, required this.steps});
}

final List<ProgramItem> programs = [
  ProgramItem(
    id: 'foundations',
    title: 'Foundations: From Lonely to Connected',
    subtitle: 'Daily micro-steps to build social ease',
    steps: [
      ProgramStep(id: 'found-1', title: '2-Minute Grounding', description: 'Practice paced breathing (inhale 4, hold 2, exhale 6) for 2 minutes.'),
      ProgramStep(id: 'found-2', title: 'Hello Outreach', description: 'Send a short hello to someone you know. Keep it simple.'),
      ProgramStep(id: 'found-3', title: 'Gratitude Note', description: 'Write one sentence of appreciation to someone (send or keep private).'),
    ],
  ),
  ProgramItem(
    id: 'confidence',
    title: 'Introvert Confidence Builder',
    subtitle: 'Small exposures at your pace',
    steps: [
      ProgramStep(id: 'conf-1', title: 'VR Scene: Explore', description: 'Spend 3 minutes in VR Sanctuary rotating and observing safely.'),
      ProgramStep(id: 'conf-2', title: 'Micro-Join', description: 'Join an online group for 5-10 minutes, observe only.'),
      ProgramStep(id: 'conf-3', title: 'One Share', description: 'Share a single emoji or "hi" in a chat or comment.'),
    ],
  ),
];

Set<String> completedProgramSteps = {};
int streakCount = 0;
DateTime? lastSessionDate;

Future<void> loadProgramProgressFromPrefs() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getStringList(_kProgramStepsDoneKey);
  if (raw != null) {
    completedProgramSteps = raw.toSet();
  }
}

Future<void> saveProgramProgressToPrefs() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setStringList(_kProgramStepsDoneKey, completedProgramSteps.toList());
}

Future<void> loadStreakFromPrefs() async {
  final prefs = await SharedPreferences.getInstance();
  streakCount = prefs.getInt(_kStreakCountKey) ?? 0;
  final last = prefs.getString(_kLastSessionDateKey);
  if (last != null && last.isNotEmpty) {
    lastSessionDate = DateTime.tryParse(last);
  }
}

Future<void> saveStreakToPrefs() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setInt(_kStreakCountKey, streakCount);
  await prefs.setString(_kLastSessionDateKey, (lastSessionDate ?? DateTime.now()).toIso8601String());
}

// A string extension to capitalize the first letter of each word.
extension StringCasingExtension on String {
  String toCapitalized() => length > 0 ? '${this[0].toUpperCase()}${substring(1).toLowerCase()}' : '';
}

// Shared mood helpers (available across the file)
IconData _getMoodIcon(int mood) {
  switch (mood) {
    case 1:
      return Icons.sentiment_very_dissatisfied;
    case 2:
      return Icons.sentiment_dissatisfied;
    case 3:
      return Icons.sentiment_neutral;
    case 4:
      return Icons.sentiment_satisfied;
    case 5:
      return Icons.sentiment_very_satisfied;
    default:
      return Icons.sentiment_neutral;
  }
}

Color _getMoodColor(int mood) {
  switch (mood) {
    case 1:
      return Colors.red;
    case 2:
      return Colors.orange;
    case 3:
      return const Color(0xFF80CBC4);
    case 4:
      return Colors.lightGreen;
    case 5:
      return Colors.green;
    default:
      return const Color(0xFF80CBC4);
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  // Optionally sign-in anonymously later when needed by sync helpers
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Color>(
      valueListenable: appSeedColor,
      builder: (context, seed, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: appDarkMode,
          builder: (context, isDark, __) {
            final colorScheme = ColorScheme.fromSeed(
              brightness: isDark ? Brightness.dark : Brightness.light,
              seedColor: seed,
            );
            return MaterialApp(
              title: 'Anchor',
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                useMaterial3: true,
                colorScheme: colorScheme,
                scaffoldBackgroundColor: isDark ? Colors.black : Colors.white,
                textTheme: GoogleFonts.latoTextTheme(
                  Theme.of(context).textTheme,
                ),
                appBarTheme: AppBarTheme(
                  backgroundColor: isDark ? Colors.black : colorScheme.surface,
                  foregroundColor: isDark ? Colors.white : colorScheme.onSurface,
                  elevation: 0,
                ),
                cardTheme: CardThemeData(
                  color: colorScheme.surface,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 0),
                ),
                elevatedButtonTheme: ElevatedButtonThemeData(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  ),
                ),
                inputDecorationTheme: InputDecorationTheme(
                  filled: true,
                  fillColor: colorScheme.surfaceVariant,
                  labelStyle: TextStyle(color: colorScheme.onSurfaceVariant),
                  hintStyle: TextStyle(color: colorScheme.onSurfaceVariant.withOpacity(0.8)),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: colorScheme.primary, width: 2),
                  ),
                ),
                bottomNavigationBarTheme: BottomNavigationBarThemeData(
                  backgroundColor: colorScheme.surface,
                  selectedItemColor: colorScheme.primary,
                  unselectedItemColor: colorScheme.onSurfaceVariant,
                  selectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600),
                  type: BottomNavigationBarType.fixed,
                ),
              ),
              home: const OnboardingScreen(),
            );
          },
        );
      },
    );
  }
}

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> with TickerProviderStateMixin {
  final PageController _controller = PageController();
  bool onLastPage = false;
  late AnimationController _indicatorController;

  @override
  void initState() {
    super.initState();
    _maybeSkipOnboarding();
    _loadSavedTheme();
    
    _indicatorController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    
    _indicatorController.forward();
  }

  @override
  void dispose() {
    _indicatorController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final seed = prefs.getInt(_kThemeSeedKey);
    final dark = prefs.getBool(_kThemeDarkKey);
    if (seed != null) appSeedColor.value = Color(seed);
    if (dark != null) appDarkMode.value = dark;
  }

  Future<void> _maybeSkipOnboarding() async {
    // Check if user is already authenticated
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser != null) {
      final prefs = await SharedPreferences.getInstance();
      final savedUsername = prefs.getString(_kUsernameKey);
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (context) => MainAppScreen(
              username: savedUsername ?? currentUser.email?.split('@')[0] ?? 'User',
            ),
          ),
        );
      }
      return;
    }
    
    // Check for saved username (legacy)
    final prefs = await SharedPreferences.getInstance();
    final savedUsername = prefs.getString(_kUsernameKey);
    if (savedUsername != null && savedUsername.isNotEmpty) {
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (context) => MainAppScreen(username: savedUsername)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          PageView(
            controller: _controller,
            onPageChanged: (index) {
              setState(() {
                onLastPage = (index == 2);
              });
            },
            children: [
              IntroPage(
                icon: Icons.vrpano,
                title: 'Welcome to Anchor VR',
                description: 'Overcome loneliness and introversion with gentle VR practice and micro-steps.',
                color: Colors.blue,
              ),
              IntroPage(
                icon: Icons.flag,
                title: 'Guided Programs',
                description: 'Follow bite-sized programs to build social ease and confidence at your pace.',
                color: Colors.green,
              ),
              IntroPage(
                icon: Icons.anchor,
                title: 'Your VR Sanctuary',
                description: 'Practice grounding in immersive 360° scenes with interactive micro-challenges.',
                color: Colors.purple,
              ),
            ],
          ),
          Container(
            alignment: const Alignment(0, 0.85),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                GestureDetector(
                  onTap: () {
                    _controller.jumpToPage(2);
                  },
                  child: const Text('Skip'),
                ),
                SmoothPageIndicator(
                  controller: _controller,
                  count: 3,
                  effect: const WormEffect(),
                ),
                onLastPage
                    ? GestureDetector(
                  onTap: () {
                    Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(builder: (context) => const LoginSignupScreen()),
                    );
                  },
                  child: const Text('Done'),
                )
                    : GestureDetector(
                  onTap: () {
                    _controller.nextPage(
                      duration: const Duration(milliseconds: 500),
                      curve: Curves.easeIn,
                    );
                  },
                  child: const Text('Next'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class IntroPage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final Color color;

  const IntroPage({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32.0),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Animated icon container
          Container(
            width: 200,
            height: 200,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  color.withOpacity(0.1),
                  color.withOpacity(0.05),
                ],
              ),
              borderRadius: BorderRadius.circular(100),
            ),
            child: Icon(
              icon,
              size: 80,
              color: color,
            ),
          ),
          const SizedBox(height: 40),
          Text(
            title,
            style: GoogleFonts.poppins(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Text(
            description,
            style: GoogleFonts.poppins(
              fontSize: 16,
              color: cs.onSurfaceVariant,
              height: 1.5,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 40),
          // Progress indicator
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            decoration: BoxDecoration(
              color: color.withOpacity(0.1),
              borderRadius: BorderRadius.circular(25),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.touch_app, size: 16, color: color),
                const SizedBox(width: 8),
                Text(
                  'Swipe to continue',
                  style: GoogleFonts.poppins(
                    fontSize: 12,
                    color: color,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  final String title;
  final String? trailing;
  final VoidCallback? onTrailingTap;
  const SectionHeader({super.key, required this.title, this.trailing, this.onTrailingTap});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(title, style: GoogleFonts.poppins(fontSize: 22, fontWeight: FontWeight.bold)),
        if (trailing != null)
          InkWell(
            onTap: onTrailingTap,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(trailing!, style: const TextStyle(color: Colors.white70)),
            ),
          ),
      ],
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String message;
  const EmptyState({super.key, required this.icon, required this.message});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          Icon(icon, size: 40, color: Colors.white54),
          const SizedBox(height: 10),
          Text(message, style: const TextStyle(color: Colors.white60)),
        ],
      ),
    );
  }
}
class LoginSignupScreen extends StatefulWidget {
  const LoginSignupScreen({super.key});

  @override
  State<LoginSignupScreen> createState() => _LoginSignupScreenState();
}

class _LoginSignupScreenState extends State<LoginSignupScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isLogin = true;
  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _handleAuth() async {
    if (_isLoading) return;
    
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final confirmPassword = _confirmPasswordController.text;

    // Validation
    if (email.isEmpty || !email.contains('@')) {
      _showError('Please enter a valid email address');
      return;
    }
    
    if (password.isEmpty || password.length < 6) {
      _showError('Password must be at least 6 characters');
      return;
    }
    
    if (!_isLogin && password != confirmPassword) {
      _showError('Passwords do not match');
      return;
    }

    setState(() => _isLoading = true);

    try {
      User? user;
      if (_isLogin) {
        user = await _signIn(email, password);
      } else {
        user = await _signUp(email, password);
      }
      
      if (user != null && mounted) {
        // Store email in local preferences first
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kUsernameKey, email);
        
        // Try to store user profile in Firestore (non-blocking)
        try {
          await _saveUserProfile(user, email);
          debugPrint('Profile saved to Firestore successfully');
        } catch (e) {
          debugPrint('Firestore save failed but continuing: $e');
          // Don't block navigation if Firestore fails
        }
        
        // Show success message
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isLogin ? 'Welcome back!' : 'Account created successfully!'),
            backgroundColor: Colors.green,
          ),
        );
        
        // Navigate to main app (always navigate regardless of Firestore result)
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (context) => MainAppScreen(username: email.split('@')[0]),
          ),
        );
      }
    } catch (e) {
      _showError(e.toString());
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<User?> _signIn(String email, String password) async {
    try {
      final credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      return credential.user;
    } on FirebaseAuthException catch (e) {
      throw _getAuthErrorMessage(e);
    }
  }

  Future<User?> _signUp(String email, String password) async {
    try {
      final credential = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      return credential.user;
    } on FirebaseAuthException catch (e) {
      throw _getAuthErrorMessage(e);
    }
  }

  Future<void> _saveUserProfile(User user, String email) async {
    try {
      debugPrint('_saveUserProfile: Starting for user ${user.uid} with email $email');
      
      // Test Firestore connection first
      debugPrint('_saveUserProfile: Testing Firestore connection...');
      final testDoc = FirebaseFirestore.instance.collection('test_connection').doc('test');
      await testDoc.set({'test': DateTime.now().millisecondsSinceEpoch});
      debugPrint('_saveUserProfile: Firestore connection test successful');
      
      final userDoc = FirebaseFirestore.instance.collection('users').doc(user.uid);
      debugPrint('_saveUserProfile: Created document reference users/${user.uid}');
      
      final profileData = {
        'email': email,
        'displayName': email.split('@')[0],
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };
      
      debugPrint('_saveUserProfile: Writing data: $profileData');
      await userDoc.set(profileData);
      debugPrint('_saveUserProfile: Document written successfully');
      
      // Verify the write
      final docSnapshot = await userDoc.get();
      if (docSnapshot.exists) {
        final data = docSnapshot.data();
        debugPrint('_saveUserProfile: VERIFIED - Document exists with data: $data');
      } else {
        debugPrint('_saveUserProfile: ERROR - Document does not exist after write');
      }
      
    } catch (e, stackTrace) {
      debugPrint('_saveUserProfile: FAILED with error: $e');
      debugPrint('_saveUserProfile: Stack trace: $stackTrace');
      // Re-throw the error so we can handle it in the calling function
      throw Exception('Failed to save user profile: $e');
    }
  }

  String _getAuthErrorMessage(FirebaseAuthException e) {
    switch (e.code) {
      case 'user-not-found':
        return 'No user found with this email address';
      case 'wrong-password':
        return 'Incorrect password';
      case 'email-already-in-use':
        return 'An account already exists with this email';
      case 'weak-password':
        return 'Password is too weak';
      case 'invalid-email':
        return 'Invalid email address';
      default:
        return 'Authentication failed: ${e.message}';
    }
  }

  void _showError(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void _toggleMode() {
    setState(() {
      _isLogin = !_isLogin;
      _emailController.clear();
      _passwordController.clear();
      _confirmPasswordController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Theme.of(context).colorScheme.primary.withOpacity(0.1),
              Theme.of(context).colorScheme.secondary.withOpacity(0.1),
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Logo/Icon
                  Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Icon(
                      Icons.anchor,
                      size: 40,
                      color: Theme.of(context).colorScheme.onPrimary,
                    ),
                  ),
                  const SizedBox(height: 24),
                  
                  // Title
                  Text(
                    'Welcome to Anchor',
                    style: GoogleFonts.poppins(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _isLogin ? 'Sign in to continue' : 'Create your account',
                    style: GoogleFonts.poppins(
                      fontSize: 16,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 40),
                  
                  // Email Field
                  TextField(
                    controller: _emailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: 'Email',
                      prefixIcon: const Icon(Icons.email_outlined),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  
                  // Password Field
                  TextField(
                    controller: _passwordController,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock_outlined),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword ? Icons.visibility : Icons.visibility_off,
                        ),
                        onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                  
                  // Confirm Password Field (only for signup)
                  if (!_isLogin) ...[
                    const SizedBox(height: 16),
                    TextField(
                      controller: _confirmPasswordController,
                      obscureText: _obscureConfirmPassword,
                      decoration: InputDecoration(
                        labelText: 'Confirm Password',
                        prefixIcon: const Icon(Icons.lock_outlined),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscureConfirmPassword ? Icons.visibility : Icons.visibility_off,
                          ),
                          onPressed: () => setState(() => _obscureConfirmPassword = !_obscureConfirmPassword),
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ],
                  
                  const SizedBox(height: 32),
                  
                  // Auth Button
                  SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: ElevatedButton(
                      onPressed: _isLoading ? null : _handleAuth,
                      style: ElevatedButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: _isLoading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              _isLogin ? 'Sign In' : 'Sign Up',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                            ),
                    ),
                  ),
                  
                  const SizedBox(height: 16),
                  
                  // Toggle Mode
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        _isLogin ? "Don't have an account? " : "Already have an account? ",
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      TextButton(
                        onPressed: _toggleMode,
                        child: Text(
                          _isLogin ? 'Sign Up' : 'Sign In',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  
                  // Forgot Password (only for login)
                  if (_isLogin)
                    TextButton(
                      onPressed: () {
                        // TODO: Implement forgot password
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Forgot password feature coming soon')),
                        );
                      },
                      child: const Text('Forgot Password?'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MainAppScreen extends StatefulWidget {
  final String username;
  const MainAppScreen({super.key, required this.username});

  @override
  State<MainAppScreen> createState() => _MainAppScreenState();
}

class _MainAppScreenState extends State<MainAppScreen> {
  int _selectedIndex = 0;
  late final List<Widget> _widgetOptions;
  bool _initializing = true;

  @override
  void initState() {
    super.initState();
    _widgetOptions = <Widget>[
      HomeScreen(username: widget.username),
      const ProgramsScreen(),
      const MoodAndJournalScreen(),
      const MindfulSanctuaryScreen(),
      ProfileScreen(username: widget.username),
    ];
    _loadAppDataOnce();
  }

  Future<void> _loadAppDataOnce() async {
    if (_globalDataLoaded) {
      setState(() {
        _initializing = false;
      });
      return;
    }
    await Future.wait([
      loadHappyMomentsFromPrefs(),
      loadMoodHistoryFromPrefs(),
      loadStreakFromPrefs(),
    ]);
    _globalDataLoaded = true;
    if (mounted) {
      setState(() {
        _initializing = false;
      });
    }
  }

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  Widget _buildNavItem(IconData icon, String label, int index) {
    final isSelected = _selectedIndex == index;
    final cs = Theme.of(context).colorScheme;
    
    return GestureDetector(
      onTap: () => _onItemTapped(index),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? cs.primary.withOpacity(0.1) : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: isSelected ? cs.primary : cs.onSurfaceVariant,
              size: 24,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: GoogleFonts.poppins(
                fontSize: 12,
                color: isSelected ? cs.primary : cs.onSurfaceVariant,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_initializing) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      body: Center(
        child: _widgetOptions.elementAt(_selectedIndex),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.1),
              blurRadius: 20,
              offset: const Offset(0, -5),
            ),
          ],
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildNavItem(Icons.home, 'Home', 0),
                _buildNavItem(Icons.flag, 'Programs', 1),
                _buildNavItem(Icons.mood, 'Journal', 2),
                _buildNavItem(Icons.anchor, 'Sanctuary', 3),
                _buildNavItem(Icons.person, 'Profile', 4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  final String username;
  const HomeScreen({super.key, required this.username});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  late AnimationController _fadeController;
  late AnimationController _slideController;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );
    _slideController = AnimationController(
      duration: const Duration(milliseconds: 600),
      vsync: this,
    );
    
    _fadeAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(
      parent: _fadeController,
      curve: Curves.easeInOut,
    ));
    
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.3),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _slideController,
      curve: Curves.easeOutCubic,
    ));
    
    _fadeController.forward();
    _slideController.forward();
  }

  @override
  void dispose() {
    _fadeController.dispose();
    _slideController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Anchor'),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () async {
              await _showSettings(context);
            },
          ),
            IconButton(
              icon: const Icon(Icons.emoji_events),
              tooltip: 'Achievements',
              onPressed: () {
                Navigator.push(context, MaterialPageRoute(builder: (_) => const AchievementsScreen()));
              },
            ),
        ],
      ),
      body: FadeTransition(
        opacity: _fadeAnimation,
        child: SlideTransition(
          position: _slideAnimation,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildWelcomeBanner(context, widget.username),
                const SizedBox(height: 16),
                _buildStatsRow(context),
                _buildWeeklyMiniChart(context),
                _buildQuickActions(context),
                const SizedBox(height: 20),
                _buildFeaturedVR(context),
                const SizedBox(height: 20),
                _buildTipsCarousel(context),
                const SizedBox(height: 20),
                _buildRecommendations(context),
                const SizedBox(height: 20),
                _buildRecentMemoriesSection(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showSettings(BuildContext context) async {
    showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Text('Theme', style: TextStyle(fontWeight: FontWeight.w600)),
                    const Spacer(),
                    DropdownButton<Color>(
                      value: appSeedColor.value,
                      dropdownColor: Theme.of(context).colorScheme.surface,
                      items: const [
                        DropdownMenuItem(value: Color(0xFF5B5BD6), child: Text('Indigo')),
                        DropdownMenuItem(value: Color(0xFF00BFA5), child: Text('Teal')),
                        DropdownMenuItem(value: Color(0xFF7E57C2), child: Text('Lavender')),
                        DropdownMenuItem(value: Color(0xFF43A047), child: Text('Green')),
                      ],
                      onChanged: (c) async {
                        if (c == null) return;
                        appSeedColor.value = c;
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setInt(_kThemeSeedKey, c.value);
                      },
                    ),
                  ],
                ),
                Row(
                  children: [
                    const Text('Dark mode', style: TextStyle(fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Switch(
                      value: appDarkMode.value,
                      onChanged: (v) async {
                        appDarkMode.value = v;
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setBool(_kThemeDarkKey, v);
                      },
                    ),
                  ],
                ),
                ListTile(
                  leading: const Icon(Icons.logout, color: Colors.redAccent),
                  title: const Text('Log out'),
                  onTap: () async {
                    // Sign out from Firebase
                    await FirebaseAuth.instance.signOut();
                    
                    // Clear local preferences
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.remove(_kUsernameKey);
                    
                    if (Navigator.of(ctx).canPop()) {
                      Navigator.of(ctx).pop();
                    }
                    
                    // Navigate to onboarding
                    Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(builder: (_) => const OnboardingScreen()),
                      (route) => false,
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildWelcomeBanner(BuildContext context, String username) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            cs.primary,
            cs.primary.withOpacity(0.8),
            cs.secondary,
          ],
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: cs.primary.withOpacity(0.3),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.waving_hand,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Hello, $username!",
                      style: GoogleFonts.poppins(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      "Ready for your mindful journey?",
                      style: GoogleFonts.poppins(
                        fontSize: 14,
                        color: Colors.white.withOpacity(0.9),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              "✨ Breathe, explore, connect — tiny steps, big change",
              style: GoogleFonts.poppins(
                fontSize: 13,
                color: Colors.white,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatsRow(BuildContext context) {
    final totalMemories = happyMoments.length;
    final moodsCount = globalMoodHistory.length;
    final avgMood = _calculateAverageMood(globalMoodHistory.values.toList());
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: LayoutBuilder(builder: (context, constraints) {
        final isWide = constraints.maxWidth > 480;
        final cards = [
          _StatCard(
            context: context, 
            title: 'Memories', 
            value: '$totalMemories',
            icon: Icons.favorite,
            color: Colors.red,
          ),
          _StatCard(
            context: context, 
            title: 'Mood logs', 
            value: '$moodsCount',
            icon: Icons.mood,
            color: Colors.orange,
          ),
          _StatCard(
            context: context, 
            title: 'Avg mood', 
            value: avgMood.toStringAsFixed(1),
            icon: Icons.trending_up,
            color: Colors.green,
          ),
          _StatCard(
            context: context, 
            title: 'Streak', 
            value: '${streakCount}d',
            icon: Icons.local_fire_department,
            color: Colors.deepOrange,
          ),
        ];
        if (isWide) {
          return Row(
            children: [
              for (int i = 0; i < cards.length; i++) ...[
                Expanded(child: cards[i]),
                if (i != cards.length - 1) const SizedBox(width: 12),
              ],
            ],
          );
        }
        return Column(
          children: [
            for (int i = 0; i < cards.length; i++) ...[
              cards[i],
              if (i != cards.length - 1) const SizedBox(height: 8),
            ],
          ],
        );
      }),
    );
  }

  double _calculateAverageMood(List<int> moods) {
    if (moods.isEmpty) return 0;
    final sum = moods.fold<int>(0, (a, b) => a + b);
    return sum / moods.length;
  }

  Widget _buildWeeklyMiniChart(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Build last 7 days moods from globalMoodHistory
    final now = DateTime.now();
    final days = List.generate(7, (i) => DateTime(now.year, now.month, now.day).subtract(Duration(days: 6 - i)));
    final values = days.map((d) {
      int? v;
      for (final e in globalMoodHistory.entries) {
        final day = DateTime(e.key.year, e.key.month, e.key.day);
        if (day == d) { v = e.value; break; }
      }
      return v ?? 0;
    }).toList();
    final labels = ['M','T','W','T','F','S','S'];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Row(
          children: [
            const Icon(Icons.show_chart),
            const SizedBox(width: 10),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (int i = 0; i < values.length; i++) ...[
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 300),
                            height: (values[i] / 5.0) * 40,
                            decoration: BoxDecoration(
                              color: values[i] == 0 ? cs.onSurfaceVariant.withOpacity(0.2) : cs.primary,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(labels[i], style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11)),
                        ],
                      ),
                    ),
                    if (i != values.length - 1) const SizedBox(width: 6),
                  ]
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _StatCard({required BuildContext context, required String title, required String value, required IconData icon, required Color color}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: color.withOpacity(0.1),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(icon, color: color, size: 24),
          ),
          const SizedBox(height: 12),
          Text(
            value,
            style: GoogleFonts.poppins(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            title,
            style: GoogleFonts.poppins(
              fontSize: 12,
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActions(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Quick Actions",
            style: GoogleFonts.poppins(fontSize: 24, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 16,
            runSpacing: 16,
            children: [
              _buildActionButton(
                context,
                icon: Icons.edit_note,
                title: 'Journal',
                subtitle: 'Log your thoughts',
                color: Colors.blue,
                onTap: () {
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const MoodAndJournalScreen()));
                },
              ),
              _buildActionButton(
                context,
                icon: Icons.flag,
                title: 'Programs',
                subtitle: 'Guided steps',
                color: Colors.green,
                onTap: () {
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const ProgramsScreen()));
                },
              ),
              _buildActionButton(
                context,
                icon: Icons.anchor,
                title: 'Sanctuary',
                subtitle: 'VR meditation',
                color: Colors.purple,
                onTap: () {
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const MindfulSanctuaryScreen()));
                },
              ),
              _buildActionButton(
                context,
                icon: Icons.vrpano,
                title: 'Explore VR',
                subtitle: '360° scenes',
                color: Colors.orange,
                onTap: () {
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const ExploreVRScreen()));
                },
              ),
              _buildActionButton(
                context,
                icon: Icons.self_improvement,
                title: 'Breathing',
                subtitle: 'Mindful breaths',
                color: Colors.teal,
                onTap: () {
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const BreathingCoachScreen()));
                },
              ),
              _buildActionButton(
                context,
                icon: Icons.tips_and_updates,
                title: 'Social Tips',
                subtitle: 'Build confidence',
                color: Colors.indigo,
                onTap: () {
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const SocialTipsScreen()));
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton(BuildContext context, {required IconData icon, required String title, required String subtitle, required Color color, required VoidCallback onTap}) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          onTapDown: (_) {
            // Add haptic feedback
            // HapticFeedback.lightImpact();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: (MediaQuery.of(context).size.width - 64) / 2,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.outlineVariant.withOpacity(0.3)),
              boxShadow: [
                BoxShadow(
                  color: color.withOpacity(0.1),
                  blurRadius: 15,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: Column(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(icon, size: 30, color: color),
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  style: GoogleFonts.poppins(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: GoogleFonts.poppins(
                    fontSize: 12,
                    color: cs.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRecentMemoriesSection(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Recent Memories',
            trailing: 'See all',
            onTrailingTap: () {
              Navigator.push(context, MaterialPageRoute(builder: (context) => const AllMemoriesScreen()));
            },
          ),
          const SizedBox(height: 15),
          if (happyMoments.isEmpty)
            const EmptyState(
              icon: Icons.sentiment_satisfied,
              message: "You haven't logged any happy memories yet.",
            )
          else
            ...happyMoments.take(3).map((memory) => _buildMemoryCard(context, memory)),
        ],
      ),
    );
  }

  Widget _buildFeaturedVR(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.only(topLeft: Radius.circular(16), topRight: Radius.circular(16)),
              child: AspectRatio(
                aspectRatio: 16/9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.network('https://images.unsplash.com/photo-1496307042754-b4aa456c4a2d?auto=format&fit=crop&w=1600&q=60', fit: BoxFit.cover),
                    Container(color: Colors.black45),
                    Center(
                      child: Icon(Icons.vrpano, size: 64, color: Theme.of(context).colorScheme.primary.withOpacity(0.8)),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Enter your VR Sanctuary', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                  ElevatedButton(
                    onPressed: () {
                      Navigator.push(context, MaterialPageRoute(builder: (context) => const MindfulSanctuaryScreen()));
                    },
                    child: const Text('Open'),
                  )
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTipsCarousel(BuildContext context) {
    final tips = const [
      'Tip: Practice 5 slow breaths before a social step.',
      'Tip: One "hello" counts. Keep steps tiny and consistent.',
      'Tip: Revisit happy memories to lift your baseline mood.',
    ];
    return SizedBox(
      height: 90,
      child: PageView.builder(
        controller: PageController(viewportFraction: 0.9),
        itemCount: tips.length,
        itemBuilder: (context, index) {
          return Padding(
            padding: const EdgeInsets.only(left: 12),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Theme.of(context).colorScheme.primary.withOpacity(0.15),
                    Theme.of(context).colorScheme.primary.withOpacity(0.05),
                  ],
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white10),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(Icons.tips_and_updates, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 10),
                  Expanded(child: Text(tips[index], style: const TextStyle(fontSize: 14))),
                ],
              ),
            )),
          );
        },
      ),
    );
  }

  Widget _buildRecommendations(BuildContext context) {
    // pick first program with an incomplete step
    for (final program in programs) {
      final step = program.steps.firstWhere(
        (s) => !completedProgramSteps.contains(s.id),
        orElse: () => const ProgramStep(id: '', title: '', description: ''),
      );
      if (step.id.isNotEmpty) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(title: 'Next Recommendation'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network('https://images.unsplash.com/photo-1482192596544-9eb780fc7f66?auto=format&fit=crop&w=600&q=60', width: 56, height: 56, fit: BoxFit.cover),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Text(program.title, style: const TextStyle(fontWeight: FontWeight.w600))),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(step.title),
                  const SizedBox(height: 6),
                  Text(step.description, style: const TextStyle(color: Colors.white70)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      ElevatedButton(
                        onPressed: () {
                          Navigator.push(context, MaterialPageRoute(builder: (context) => const ProgramsScreen()));
                        },
                        child: const Text('Go to Program'),
                      ),
                      const SizedBox(width: 10),
                      TextButton(
                        onPressed: () {
                          // quick-complete and log memory
                          completedProgramSteps.add(step.id);
                          saveProgramProgressToPrefs();
                          happyMoments.add(HappyMoment(
                            date: DateTime.now(),
                            title: step.title,
                            description: 'Completed: ${program.title} — ${step.title}',
                            mood: 4,
                          ));
                          saveHappyMomentsToPrefs();
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Step marked complete')));
                        },
                        child: const Text('Mark Done'),
                      ),
                    ],
                  )
                ],
              ),
            ),
          ),
        );
      }
    }
    return const SizedBox.shrink();
  }

  Widget _buildMemoryCard(BuildContext context, HappyMoment memory) {
    return Card(
      color: Theme.of(context).colorScheme.surface,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: Icon(_getMoodIcon(memory.mood), color: _getMoodColor(memory.mood), size: 30),
        title: Text(memory.title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(memory.description, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: Text(
          "${memory.date.day}/${memory.date.month}",
          style: const TextStyle(fontSize: 12, color: Colors.white70),
        ),
      ),
    );
  }

  IconData _getMoodIcon(int mood) {
    switch (mood) {
      case 1:
        return Icons.sentiment_very_dissatisfied;
      case 2:
        return Icons.sentiment_dissatisfied;
      case 3:
        return Icons.sentiment_neutral;
      case 4:
        return Icons.sentiment_satisfied;
      case 5:
        return Icons.sentiment_very_satisfied;
      default:
        return Icons.sentiment_neutral;
    }
  }

  Color _getMoodColor(int mood) {
    switch (mood) {
      case 1:
        return Colors.red;
      case 2:
        return Colors.orange;
      case 3:
        return const Color(0xFF80CBC4);
      case 4:
        return Colors.lightGreen;
      case 5:
        return Colors.green;
      default:
        return const Color(0xFF80CBC4);
    }
  }
}

class ConfidanteScreen extends StatefulWidget {
  const ConfidanteScreen({super.key});

  @override
  State<ConfidanteScreen> createState() => _ConfidanteScreenState();
}

class ProgramsScreen extends StatefulWidget {
  const ProgramsScreen({super.key});

  @override
  State<ProgramsScreen> createState() => _ProgramsScreenState();
}

class ExploreVRScreen extends StatelessWidget {
  const ExploreVRScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final items = [
      {'id': 'forest', 'title': 'Forest Sanctuary', 'img': 'https://images.unsplash.com/photo-1501785888041-af3ef285b470?auto=format&fit=crop&w=800&q=60'},
      {'id': 'beach', 'title': 'Beach Calm', 'img': 'https://images.unsplash.com/photo-1507525428034-b723cf961d3e?auto=format&fit=crop&w=800&q=60'},
      {'id': 'city', 'title': 'City Night', 'img': 'https://images.unsplash.com/photo-1467269204594-9661b134dd2b?auto=format&fit=crop&w=800&q=60'},
      {'id': 'space', 'title': 'Space Drift', 'img': 'https://images.unsplash.com/photo-1446776811953-b23d57bd21aa?auto=format&fit=crop&w=800&q=60'},
      {'id': 'cozy_cabin', 'title': 'Cozy Cabin', 'img': 'https://images.unsplash.com/photo-1482192596544-9eb780fc7f66?auto=format&fit=crop&w=800&q=60'},
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Explore VR'), centerTitle: true),
      body: GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1,
        ),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          return InkWell(
            onTap: () {
              Navigator.push(context, MaterialPageRoute(builder: (_) => const MindfulSanctuaryScreen()))
                  .then((_) {
                // optional: pre-select theme could be wired via a provider/state in future
              });
            },
            borderRadius: BorderRadius.circular(14),
            child: Ink(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white12),
                color: const Color(0xFF121212),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: const BorderRadius.only(topLeft: Radius.circular(14), topRight: Radius.circular(14)),
                      child: Image.network(item['img']!, fit: BoxFit.cover),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(item['title']!, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class BreathingCoachScreen extends StatefulWidget {
  const BreathingCoachScreen({super.key});

  @override
  State<BreathingCoachScreen> createState() => _BreathingCoachScreenState();
}

class _BreathingCoachScreenState extends State<BreathingCoachScreen> with TickerProviderStateMixin {
  late AnimationController _breathController;
  late AnimationController _pulseController;
  late Animation<double> _scale;
  late Animation<double> _pulse;
  int _phase = 0; // 0: inhale, 1: hold, 2: exhale

  @override
  void initState() {
    super.initState();
    _breathController = AnimationController(vsync: this, duration: const Duration(seconds: 12))..repeat();
    _pulseController = AnimationController(vsync: this, duration: const Duration(seconds: 2))..repeat();
    
    _scale = Tween(begin: 0.8, end: 1.3).animate(CurvedAnimation(
      parent: _breathController, 
      curve: Curves.easeInOut,
    ));
    
    _pulse = Tween(begin: 1.0, end: 1.1).animate(CurvedAnimation(
      parent: _pulseController,
      curve: Curves.easeInOut,
    ));
    
    _breathController.addListener(() {
      final t = _breathController.value;
      setState(() {
        if (t < 4/12) _phase = 0; else if (t < 6/12) _phase = 1; else _phase = 2;
      });
    });
  }

  @override
  void dispose() {
    _breathController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _phase == 0 ? 'Inhale 4s' : _phase == 1 ? 'Hold 2s' : 'Exhale 6s';
    return Scaffold(
      appBar: AppBar(title: const Text('Breathing Coach'), centerTitle: true),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedBuilder(
              animation: Listenable.merge([_scale, _pulse]),
              builder: (context, child) => Transform.scale(
                scale: _scale.value * _pulse.value,
                child: Container(
                  width: 200,
                  height: 200,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Theme.of(context).colorScheme.primary.withOpacity(0.8),
                        Theme.of(context).colorScheme.secondary.withOpacity(0.8),
                      ],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Theme.of(context).colorScheme.primary.withOpacity(0.3),
                        blurRadius: 20,
                        spreadRadius: 5,
                      ),
                    ],
                  ),
                  child: Center(
                    child: Icon(
                      Icons.air,
                      size: 60,
                      color: Colors.white.withOpacity(0.9),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 32),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 300),
              style: GoogleFonts.poppins(
                fontSize: 24,
                fontWeight: FontWeight.w600,
                color: _phase == 0 ? Colors.green : _phase == 1 ? Colors.orange : Colors.red,
              ),
              child: Text(text),
            ),
            const SizedBox(height: 8),
            Text(
              'Paced breathing to reduce anxiety and prepare for social steps',
              style: GoogleFonts.poppins(
                fontSize: 14,
                color: Colors.grey[600],
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class SocialTipsScreen extends StatelessWidget {
  const SocialTipsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tips = const [
      'Say hello to one person today (text or in-person).',
      'Write 1 gratitude line and share it or keep it private.',
      'Join a small online group and observe for 10 minutes.',
      'Practice 5 slow breaths before a social step.',
      'Revisit a happy memory to lift your baseline mood.',
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Social Tips'), centerTitle: true),
      body: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: tips.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, i) => Card(
          child: ListTile(
            leading: const Icon(Icons.tips_and_updates),
            title: Text(tips[i]),
          ),
        ),
      ),
    );
  }
}

class AchievementsScreen extends StatelessWidget {
  const AchievementsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final badges = [
      {'icon': Icons.local_fire_department, 'title': '7-day Streak', 'achieved': streakCount >= 7},
      {'icon': Icons.emoji_events, 'title': '25 Memories', 'achieved': happyMoments.length >= 25},
      {'icon': Icons.favorite, 'title': 'First VR Session', 'achieved': streakCount >= 1},
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Achievements'), centerTitle: true),
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: badges.length,
        itemBuilder: (context, index) {
          final b = badges[index];
          final achieved = b['achieved'] as bool;
          return Card(
            child: ListTile(
              leading: Icon(b['icon'] as IconData, color: achieved ? cs.primary : cs.onSurfaceVariant),
              title: Text(b['title'] as String),
              trailing: achieved ? const Icon(Icons.check_circle, color: Colors.green) : const Icon(Icons.lock),
            ),
          );
        },
      ),
    );
  }
}
class _ProgramsScreenState extends State<ProgramsScreen> {
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    if (!_globalDataLoaded) {
      await loadProgramProgressFromPrefs();
    } else {
      await loadProgramProgressFromPrefs();
    }
    if (mounted) {
      setState(() {
        _loading = false;
      });
    }
  }

  void _toggleStep(String stepId, ProgramItem program, ProgramStep step) {
    setState(() {
      if (completedProgramSteps.contains(stepId)) {
        completedProgramSteps.remove(stepId);
      } else {
        completedProgramSteps.add(stepId);
        // Optionally log a positive moment
        happyMoments.add(HappyMoment(
          date: DateTime.now(),
          title: step.title,
          description: 'Completed: ${program.title} — ${step.title}',
          mood: 4,
        ));
        saveHappyMomentsToPrefs();
      }
      saveProgramProgressToPrefs();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Programs'), centerTitle: true),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Programs'), centerTitle: true),
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: programs.length,
        itemBuilder: (context, index) {
          final program = programs[index];
          final doneCount = program.steps.where((s) => completedProgramSteps.contains(s.id)).length;
          final progress = program.steps.isEmpty ? 0.0 : doneCount / program.steps.length;
          return Card(
            color: Theme.of(context).colorScheme.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            margin: const EdgeInsets.only(bottom: 12),
            child: ExpansionTile(
              title: Text(program.title, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(program.subtitle),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      minHeight: 8,
                      value: progress,
                      backgroundColor: Colors.white12,
                      valueColor: AlwaysStoppedAnimation<Color>(Theme.of(context).colorScheme.primary),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('$doneCount/${program.steps.length} completed', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                ],
              ),
              children: program.steps.map((step) {
                final checked = completedProgramSteps.contains(step.id);
                return CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  value: checked,
                  onChanged: (_) => _toggleStep(step.id, program, step),
                  title: Text(step.title),
                  subtitle: Text(step.description),
                );
              }).toList(),
            ),
          );
        },
      ),
    );
  }
}

class _ConfidanteScreenState extends State<ConfidanteScreen> {
  final List<types.Message> _messages = [];
  final _user = const types.User(id: '82c3dc8f-4903-4b68-b710-858a74b0696b');
  final _bot = const types.User(id: '325a72d3-18e3-4d43-9828-5688d01d14e0', firstName: 'Anchor');
  final uuid = const Uuid();

  @override
  void initState() {
    super.initState();
    _addInitialMessage();
  }

  void _addInitialMessage() {
    _messages.insert(0, types.TextMessage(
      author: _bot,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      id: uuid.v4(),
      text: "Hello. I am here to help you find your ground. Feel free to share what's on your mind.",
    ));
  }

  void _handleSendPressed(types.PartialText message) {
    final textMessage = types.TextMessage(
      author: _user,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      id: uuid.v4(),
      text: message.text,
    );

    setState(() {
      _messages.insert(0, textMessage);
      _simulateBotResponse(message.text);
    });
  }

  void _simulateBotResponse(String userMessage) async {
    String responseText;
    if (userMessage.toLowerCase().contains('lonely') || userMessage.toLowerCase().contains('alone')) {
      responseText = "It's understandable to feel lonely. Remember, this space is here for you to connect with yourself.";
    } else if (userMessage.toLowerCase().contains('sad') || userMessage.toLowerCase().contains('depressed')) {
      responseText = "Acknowledging your feelings is a strong first step. What's on your mind?";
    } else if (userMessage.toLowerCase().contains('thanks') || userMessage.toLowerCase().contains('thank you')) {
      responseText = "You are welcome. I am always here to listen and provide a stable space.";
    } else if (userMessage.toLowerCase().contains('happy') || userMessage.toLowerCase().contains('great')) {
      responseText = "That's wonderful to hear. Tell me about this feeling of joy. Let's remember this moment.";
    } else {
      responseText = "Thank you for sharing that with me. I am here to listen.";
    }

    await Future.delayed(const Duration(seconds: 1));

    final botMessage = types.TextMessage(
      author: _bot,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      id: uuid.v4(),
      text: responseText,
    );

    setState(() {
      _messages.insert(0, botMessage);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Your Confidante'),
        centerTitle: true,
      ),
      body: Chat(
        messages: _messages,
        onSendPressed: _handleSendPressed,
        user: _user,
      ),
    );
  }
}

class MoodAndJournalScreen extends StatefulWidget {
  const MoodAndJournalScreen({super.key});

  @override
  State<MoodAndJournalScreen> createState() => _MoodAndJournalScreenState();
}

class AllMemoriesScreen extends StatefulWidget {
  const AllMemoriesScreen({super.key});

  @override
  State<AllMemoriesScreen> createState() => _AllMemoriesScreenState();
}

class _AllMemoriesScreenState extends State<AllMemoriesScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final filtered = happyMoments.where((m) {
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      return m.title.toLowerCase().contains(q) || m.description.toLowerCase().contains(q);
    }).toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    return Scaffold(
      appBar: AppBar(
        title: const Text('All Memories'),
        centerTitle: true,
        actions: [
          IconButton(
            onPressed: filtered.isEmpty ? null : _shareSummary,
            icon: const Icon(Icons.ios_share),
            tooltip: 'Share summary',
          )
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search memories...'),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? const EmptyState(icon: Icons.sentiment_neutral, message: 'No memories found')
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final memory = filtered[index];
                      return Card(
                        color: Theme.of(context).colorScheme.surface,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        margin: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          leading: Icon(_getMoodIcon(memory.mood), color: _getMoodColor(memory.mood)),
                          title: Text(memory.title),
                          subtitle: Text(memory.description, maxLines: 2, overflow: TextOverflow.ellipsis),
                          trailing: Text('${memory.date.day}/${memory.date.month}/${memory.date.year}', style: const TextStyle(fontSize: 12, color: Colors.white70)),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  void _shareSummary() {
    final count = happyMoments.length;
    final latest = happyMoments.isEmpty ? '' : 'Latest: ${happyMoments.last.title}';
    final snack = SnackBar(content: Text('Sharing $count memories. $latest'));
    ScaffoldMessenger.of(context).showSnackBar(snack);
  }
}
class _MoodAndJournalScreenState extends State<MoodAndJournalScreen> {
  final Map<DateTime, int> moodData = {};

  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  int _selectedMood = 3;

  @override
  void initState() {
    super.initState();
    // Initialize mood data with a few default entries
    if (!_globalDataLoaded) {
      _initializeMoodData();
    }
    _refreshFromGlobal();
  }

  void _refreshFromGlobal() {
    setState(() {
      if (globalMoodHistory.isNotEmpty) {
        moodData
          ..clear()
          ..addAll(globalMoodHistory);
      }
    });
  }

  void _initializeMoodData() {
    final now = DateTime.now();
    for (int i = 6; i >= 0; i--) {
      moodData[now.subtract(Duration(days: i))] = Random().nextInt(5) + 1;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  void _logHappyMoment() async {
    final title = _titleController.text;
    final description = _descriptionController.text;
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Please add a title for your memory.'),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
      return;
    }

    // Show loading state
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(
        child: CircularProgressIndicator(),
      ),
    );

    final newHappyMoment = HappyMoment(
      date: DateTime.now(),
      title: title,
      description: description,
      mood: _selectedMood,
    );

    setState(() {
      happyMoments.add(newHappyMoment);
      final now = DateTime.now();
      moodData[now] = _selectedMood;
      globalMoodHistory[now] = _selectedMood;
      _titleController.clear();
      _descriptionController.clear();
      _selectedMood = 3; // Reset to default
    });

    // Persist with delay for better UX
    await Future.delayed(const Duration(milliseconds: 500));
    saveHappyMomentsToPrefs();
    saveMoodHistoryToPrefs();

    // Hide loading and show success
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(Icons.check_circle, color: Colors.white),
            const SizedBox(width: 8),
            const Text('Happy memory logged!'),
          ],
        ),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mood & Happy Journal'),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "How are you feeling today?",
              style: GoogleFonts.poppins(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 20),
            Center(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildMoodIcon(1, 'Terrible', Icons.sentiment_very_dissatisfied, Colors.red),
                  _buildMoodIcon(2, 'Bad', Icons.sentiment_dissatisfied, Colors.orange),
                  _buildMoodIcon(3, 'Okay', Icons.sentiment_neutral, const Color(0xFF80CBC4)),
                  _buildMoodIcon(4, 'Good', Icons.sentiment_satisfied, Colors.lightGreen),
                  _buildMoodIcon(5, 'Great', Icons.sentiment_very_satisfied, Colors.green),
                ],
              ),
            ),
            const SizedBox(height: 40),
            Text(
              "Log a Happy Memory",
              style: GoogleFonts.poppins(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _titleController,
              decoration: InputDecoration(
                labelText: 'Memory Title',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _descriptionController,
              decoration: InputDecoration(
                labelText: 'Describe your memory...',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
              maxLines: 3,
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: _logHappyMoment,
              style: ElevatedButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('Log Memory'),
            ),
            const SizedBox(height: 40),
            Text(
              "Your Mood Over Time",
              style: GoogleFonts.poppins(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 20),
            SizedBox(
              height: 250,
              child: LineChart(
                LineChartData(
                  minX: 0.0,
                  maxX: () {
                    final entries = moodData.entries.toList()
                      ..sort((a, b) => a.key.compareTo(b.key));
                    final length = entries.length;
                    return length > 0 ? (length - 1).toDouble() : 0.0;
                  }(),
                  minY: 1.0,
                  maxY: 5.0,
                  gridData: const FlGridData(show: false),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    leftTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: true, reservedSize: 28),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 22,
                        getTitlesWidget: (value, meta) {
                          final entries = moodData.entries.toList()
                            ..sort((a, b) => a.key.compareTo(b.key));
                          final index = value.toInt();
                          if (index < 0 || index >= entries.length) {
                            return const SizedBox.shrink();
                          }
                          final date = entries[index].key;
                          final labels = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
                          final weekday = labels[date.weekday - 1];
                          return SideTitleWidget(
                            axisSide: meta.axisSide,
                            space: 8.0,
                            child: Text(weekday, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                          );
                        },
                      ),
                    ),
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: () {
                        final entries = moodData.entries.toList()
                          ..sort((a, b) => a.key.compareTo(b.key));
                        return List<FlSpot>.generate(entries.length, (i) {
                          return FlSpot(i.toDouble(), entries[i].value.toDouble());
                        });
                      }(),
                      isCurved: true,
                      color: Theme.of(context).colorScheme.primary,
                      barWidth: 3,
                      isStrokeCapRound: true,
                      dotData: const FlDotData(show: true),
                      belowBarData: BarAreaData(show: false),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 40),
            Text(
              "Your Happy Memories",
              style: GoogleFonts.poppins(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 20),
            if (happyMoments.isEmpty)
              const EmptyState(icon: Icons.sentiment_neutral, message: "You haven't logged any happy memories yet.")
            else
              ...happyMoments.map((memory) => _buildEditableMemoryCard(memory)).toList(),
          ],
        ),
      ),
    );
  }

  Widget _buildEditableMemoryCard(HappyMoment memory) {
    return Dismissible(
      key: ValueKey('${memory.title}-${memory.date.toIso8601String()}'),
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        color: Colors.red.withOpacity(0.7),
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      secondaryBackground: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        color: Colors.red.withOpacity(0.7),
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      onDismissed: (_) {
        setState(() {
          happyMoments.remove(memory);
        });
        saveHappyMomentsToPrefs();
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Memory deleted')));
      },
      child: Card(
        color: Theme.of(context).colorScheme.surface,
        margin: const EdgeInsets.only(bottom: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: ListTile(
          leading: Icon(_getMoodIcon(memory.mood), color: _getMoodColor(memory.mood), size: 30),
          title: Text(memory.title, style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(memory.description, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: Text(
            "${memory.date.day}/${memory.date.month}",
            style: const TextStyle(fontSize: 12, color: Colors.white70),
          ),
          onTap: () => _showEditMemoryDialog(memory),
        ),
      ),
    );
  }

  Future<void> _showEditMemoryDialog(HappyMoment memory) async {
    final titleController = TextEditingController(text: memory.title);
    final descriptionController = TextEditingController(text: memory.description);
    await showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Edit Memory'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(labelText: 'Title'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descriptionController,
                  decoration: const InputDecoration(labelText: 'Description'),
                  maxLines: 3,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final updated = HappyMoment(
                  date: memory.date,
                  title: titleController.text.trim().isEmpty ? memory.title : titleController.text.trim(),
                  description: descriptionController.text.trim(),
                  mood: memory.mood,
                );
                final index = happyMoments.indexOf(memory);
                if (index != -1) {
                  setState(() {
                    happyMoments[index] = updated;
                  });
                  saveHappyMomentsToPrefs();
                }
                Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }

  IconData _getMoodIcon(int mood) {
    switch (mood) {
      case 1:
        return Icons.sentiment_very_dissatisfied;
      case 2:
        return Icons.sentiment_dissatisfied;
      case 3:
        return Icons.sentiment_neutral;
      case 4:
        return Icons.sentiment_satisfied;
      case 5:
        return Icons.sentiment_very_satisfied;
      default:
        return Icons.sentiment_neutral;
    }
  }

  Color _getMoodColor(int mood) {
    switch (mood) {
      case 1:
        return Colors.red;
      case 2:
        return Colors.orange;
      case 3:
        return Colors.yellow;
      case 4:
        return Colors.lightGreen;
      case 5:
        return Colors.green;
      default:
        return const Color(0xFF80CBC4);
    }
  }

  Widget _buildMoodIcon(int mood, String label, IconData icon, Color color) {
    bool isSelected = _selectedMood == mood;
    return GestureDetector(
      onTap: () {
        setState(() {
          _selectedMood = mood;
        });
        // Add haptic feedback
        // HapticFeedback.selectionClick();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeInOut,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isSelected ? color.withOpacity(0.3) : Colors.transparent,
                shape: BoxShape.circle,
                border: isSelected ? Border.all(color: color, width: 2) : null,
                boxShadow: isSelected ? [
                  BoxShadow(
                    color: color.withOpacity(0.3),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ] : null,
              ),
              child: AnimatedScale(
                scale: isSelected ? 1.1 : 1.0,
                duration: const Duration(milliseconds: 200),
                child: Icon(icon, size: 40, color: color),
              ),
            ),
            const SizedBox(height: 8),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 200),
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                color: isSelected ? color : Colors.grey[600],
              ),
              child: Text(label),
            ),
          ],
        ),
      ),
    );
  }

  
}

class MindfulSanctuaryScreen extends StatefulWidget {
  const MindfulSanctuaryScreen({super.key});

  @override
  State<MindfulSanctuaryScreen> createState() => _MindfulSanctuaryScreenState();
}

class _MindfulSanctuaryScreenState extends State<MindfulSanctuaryScreen> {
  final List<String> _themes = ['forest', 'beach', 'city', 'space', 'cozy_cabin'];
  String _currentTheme = 'forest';
  String _currentMessage = "Step into your Sanctuary to find peace.";
  // 360° equirectangular scene images (royalty-free demo URLs)
  final Map<String, String> _themeImages = const {
    'forest': 'https://images.unsplash.com/photo-1501785888041-af3ef285b470?auto=format&fit=crop&w=2400&q=60',
    'beach': 'https://images.unsplash.com/photo-1507525428034-b723cf961d3e?auto=format&fit=crop&w=2400&q=60',
    'city': 'https://images.unsplash.com/photo-1467269204594-9661b134dd2b?auto=format&fit=crop&w=2400&q=60',
    'space': 'https://images.unsplash.com/photo-1446776811953-b23d57bd21aa?auto=format&fit=crop&w=2400&q=60',
    'cozy_cabin': 'https://images.unsplash.com/photo-1482192596544-9eb780fc7f66?auto=format&fit=crop&w=2400&q=60',
  };

  

  void _changeTheme(String theme) {
    setState(() {
      _currentTheme = theme;
      _currentMessage = "Exploring ${theme.replaceAll('_', ' ')}. Take a deep breath.";
    });
  }

  Future<void> _runChallenge(String title, String description) async {
    await showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(title),
          content: Text(description),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () {
                // Log as a positive action/memory
                final moment = HappyMoment(
                  date: DateTime.now(),
                  title: title,
                  description: description,
                  mood: 4,
                );
                happyMoments.add(moment);
                saveHappyMomentsToPrefs();
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Nice work! Logged to memories.')));
              },
              child: const Text('I did it'),
            ),
          ],
        );
      },
    );
  }

  void _recallRandomMemory() async {
    if (happyMoments.isEmpty) {
      setState(() {
        _currentMessage = "No memories to recall. Log a happy moment first!";
      });
      return;
    }

    setState(() {
      _currentMessage = "Recalling a cherished memory...";
    });

    final randomMemory = happyMoments[Random().nextInt(happyMoments.length)];
    String newTheme = 'forest';

    if (randomMemory.description.toLowerCase().contains('beach') || randomMemory.description.toLowerCase().contains('ocean')) {
      newTheme = 'beach';
    } else if (randomMemory.description.toLowerCase().contains('mountain') || randomMemory.description.toLowerCase().contains('forest')) {
      newTheme = 'forest';
    } else if (randomMemory.description.toLowerCase().contains('city') || randomMemory.description.toLowerCase().contains('urban')) {
      newTheme = 'city';
    } else if (randomMemory.description.toLowerCase().contains('home') || randomMemory.description.toLowerCase().contains('cozy')) {
      newTheme = 'cozy_cabin';
    }

    await Future.delayed(const Duration(seconds: 2));

    setState(() {
      _currentTheme = newTheme;
      _currentMessage = "Recalling: ${randomMemory.title}";
    });
  }

  Future<void> _startSessionTimer() async {
    // start time intentionally not used currently; may be used for session duration analytics
    setState(() {
      _currentMessage = 'Session started. Breathe and explore…';
    });
    await Future.delayed(const Duration(minutes: 3));
    final end = DateTime.now();
    final today = DateTime(end.year, end.month, end.day);
    if (lastSessionDate == null) {
      streakCount = 1;
    } else {
      final last = DateTime(lastSessionDate!.year, lastSessionDate!.month, lastSessionDate!.day);
      if (today.difference(last).inDays == 1) {
        streakCount += 1;
      } else if (today.difference(last).inDays == 0) {
        // same day, keep streak
      } else {
        streakCount = 1;
      }
    }
    lastSessionDate = end;
    await saveStreakToPrefs();
    if (mounted) {
      setState(() {
        _currentMessage = 'Great job! +1 day to your streak.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mindful Sanctuary'),
        centerTitle: true,
      ),
      body: Stack(
        children: [
          // VR Panorama scene
          Positioned.fill(
            child: Panorama(
              animSpeed: 0.0,
              sensorControl: SensorControl.Orientation,
              child: Image.network(
                _themeImages[_currentTheme]!,
                fit: BoxFit.cover,
              ),
              hotspots: [
                Hotspot(
                  latitude: 10.0,
                  longitude: -30.0,
                  width: 90,
                  height: 90,
                  widget: GestureDetector(
                    onTap: () => _runChallenge(
                      'Grounding Breath',
                      'Take 5 slow breaths. Inhale 4s, hold 2s, exhale 6s. Notice a small change.',
                    ),
                    child: _buildHotspotButton(Icons.self_improvement, 'Breathe'),
                  ),
                ),
                Hotspot(
                  latitude: -5.0,
                  longitude: 45.0,
                  width: 90,
                  height: 90,
                  widget: GestureDetector(
                    onTap: () => _runChallenge(
                      'Micro-social Hello',
                      'Send a short hello text to someone you trust. Keep it simple.',
                    ),
                    child: _buildHotspotButton(Icons.handshake, 'Say hello'),
                  ),
                ),
                Hotspot(
                  latitude: -15.0,
                  longitude: -120.0,
                  width: 90,
                  height: 90,
                  widget: GestureDetector(
                    onTap: () => _runChallenge(
                      'Tiny Group Step',
                      'Join a small online group for 10 minutes. Just observe if you prefer.',
                    ),
                    child: _buildHotspotButton(Icons.groups, 'Join'),
                  ),
                ),
              ],
            ),
          ),
          // Main content on top
          Positioned(
            top: 20,
            left: 20,
            right: 20,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.6),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _currentMessage,
                    style: const TextStyle(fontSize: 18, color: Colors.white, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Tip: Tap hotspot labels (e.g., Breathe, Say hello) in the scene to try a micro-challenge.',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            bottom: 20,
            left: 20,
            right: 20,
            child: Column(
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: _themes.map((theme) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4.0),
                      child: ElevatedButton(
                        onPressed: () => _changeTheme(theme),
                        child: Text(theme.replaceAll('_', ' ').toCapitalized()),
                      ),
                    )).toList(),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: _themes.map((theme) {
                    return ChoiceChip(
                      label: Text(theme.replaceAll('_', ' ').toCapitalized()),
                      selected: _currentTheme == theme,
                      onSelected: (_) => _changeTheme(theme),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                ElevatedButton(
                  onPressed: _recallRandomMemory,
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text('Recall a Happy Memory'),
                ),
                const SizedBox(height: 10),
                ElevatedButton(
                  onPressed: _startSessionTimer,
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                  ),
                  child: const Text('Start 3‑min VR Session'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHotspotButton(IconData icon, String label) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.3),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            child: Icon(icon, color: Colors.white, size: 18),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: GoogleFonts.poppins(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }
}

class ProfileScreen extends StatefulWidget {
  final String username;
  const ProfileScreen({super.key, required this.username});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _nameController = TextEditingController();
  final _bioController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.username;
    _bioController.text = 'Mindful journey enthusiast';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final currentUser = FirebaseAuth.instance.currentUser;
    
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          // Custom App Bar
          SliverAppBar(
            expandedHeight: 200,
            floating: false,
            pinned: true,
            backgroundColor: cs.primary,
            flexibleSpace: FlexibleSpaceBar(
              background: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      cs.primary,
                      cs.primary.withOpacity(0.8),
                      cs.secondary,
                    ],
                  ),
                ),
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            // Profile Avatar
                            Container(
                              width: 80,
                              height: 80,
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.2),
                                borderRadius: BorderRadius.circular(40),
                                border: Border.all(color: Colors.white, width: 3),
                              ),
                              child: Icon(
                                Icons.person,
                                size: 40,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 20),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.username,
                                    style: GoogleFonts.poppins(
                                      fontSize: 24,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    currentUser?.email ?? 'user@example.com',
                                    style: GoogleFonts.poppins(
                                      fontSize: 14,
                                      color: Colors.white.withOpacity(0.8),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withOpacity(0.2),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      'Mindful Explorer',
                                      style: GoogleFonts.poppins(
                                        fontSize: 12,
                                        color: Colors.white,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          
          // Profile Content
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  // Quick Stats
                  _buildQuickStats(context),
                  const SizedBox(height: 24),
                  
                  // Profile Settings
                  _buildProfileSettings(context),
                  const SizedBox(height: 24),
                  
                  // Account Settings
                  _buildAccountSettings(context),
                  const SizedBox(height: 24),
                  
                  // App Settings
                  _buildAppSettings(context),
                  const SizedBox(height: 24),
                  
                  // Achievements
                  _buildAchievements(context),
                  const SizedBox(height: 24),
                  
                  // Logout Button
                  _buildLogoutButton(context),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickStats(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Your Journey',
            style: GoogleFonts.poppins(
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _buildStatItem(
                  Icons.favorite,
                  '${happyMoments.length}',
                  'Memories',
                  Colors.red,
                ),
              ),
              Expanded(
                child: _buildStatItem(
                  Icons.local_fire_department,
                  '${streakCount}',
                  'Day Streak',
                  Colors.orange,
                ),
              ),
              Expanded(
                child: _buildStatItem(
                  Icons.flag,
                  '${completedProgramSteps.length}',
                  'Completed',
                  Colors.green,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatItem(IconData icon, String value, String label, Color color) {
    return Column(
      children: [
        Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            color: color.withOpacity(0.1),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(icon, color: color, size: 24),
        ),
        const SizedBox(height: 8),
        Text(
          value,
          style: GoogleFonts.poppins(
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          label,
          style: GoogleFonts.poppins(
            fontSize: 12,
            color: Colors.grey[600],
          ),
        ),
      ],
    );
  }

  Widget _buildProfileSettings(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Profile Settings',
            style: GoogleFonts.poppins(
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          _buildSettingItem(
            icon: Icons.person,
            title: 'Display Name',
            subtitle: widget.username,
            onTap: () => _showEditDialog('Display Name', _nameController),
          ),
          _buildSettingItem(
            icon: Icons.info,
            title: 'Bio',
            subtitle: 'Tell others about yourself',
            onTap: () => _showEditDialog('Bio', _bioController),
          ),
          _buildSettingItem(
            icon: Icons.photo_camera,
            title: 'Profile Picture',
            subtitle: 'Change your avatar',
            onTap: () => _showImagePicker(),
          ),
        ],
      ),
    );
  }

  Widget _buildAccountSettings(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Account',
            style: GoogleFonts.poppins(
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          _buildSettingItem(
            icon: Icons.email,
            title: 'Email',
            subtitle: FirebaseAuth.instance.currentUser?.email ?? 'user@example.com',
            onTap: () {},
          ),
          _buildSettingItem(
            icon: Icons.lock,
            title: 'Change Password',
            subtitle: 'Update your password',
            onTap: () => _showChangePasswordDialog(),
          ),
          _buildSettingItem(
            icon: Icons.download,
            title: 'Export Data',
            subtitle: 'Download your data',
            onTap: () => _exportUserData(),
          ),
        ],
      ),
    );
  }

  Widget _buildAppSettings(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'App Settings',
            style: GoogleFonts.poppins(
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          _buildSettingItem(
            icon: Icons.notifications,
            title: 'Notifications',
            subtitle: 'Manage your notifications',
            onTap: () => _showNotificationSettings(),
          ),
          _buildSettingItem(
            icon: Icons.privacy_tip,
            title: 'Privacy',
            subtitle: 'Privacy and security settings',
            onTap: () => _showPrivacySettings(),
          ),
          _buildSettingItem(
            icon: Icons.help,
            title: 'Help & Support',
            subtitle: 'Get help and support',
            onTap: () => _showHelpSupport(),
          ),
          _buildSettingItem(
            icon: Icons.info,
            title: 'About',
            subtitle: 'App version and info',
            onTap: () => _showAboutDialog(),
          ),
        ],
      ),
    );
  }

  Widget _buildAchievements(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final achievements = [
      {'icon': Icons.local_fire_department, 'title': '7-day Streak', 'achieved': streakCount >= 7},
      {'icon': Icons.emoji_events, 'title': '25 Memories', 'achieved': happyMoments.length >= 25},
      {'icon': Icons.favorite, 'title': 'First VR Session', 'achieved': streakCount >= 1},
      {'icon': Icons.flag, 'title': 'Program Master', 'achieved': completedProgramSteps.length >= 10},
    ];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Achievements',
            style: GoogleFonts.poppins(
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          ...achievements.map((achievement) => _buildAchievementItem(
            achievement['icon'] as IconData,
            achievement['title'] as String,
            achievement['achieved'] as bool,
          )),
        ],
      ),
    );
  }

  Widget _buildLogoutButton(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.red.withOpacity(0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.red.withOpacity(0.3)),
      ),
      child: Column(
        children: [
          Icon(Icons.logout, color: Colors.red, size: 32),
          const SizedBox(height: 12),
          Text(
            'Sign Out',
            style: GoogleFonts.poppins(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Colors.red,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Sign out of your account',
            style: GoogleFonts.poppins(
              fontSize: 14,
              color: Colors.red.withOpacity(0.7),
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () async {
              // Sign out from Firebase
              await FirebaseAuth.instance.signOut();
              
              // Clear local preferences
              final prefs = await SharedPreferences.getInstance();
              await prefs.remove(_kUsernameKey);
              
              // Navigate to onboarding
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const OnboardingScreen()),
                (route) => false,
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 50),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: Text(
              'Sign Out',
              style: GoogleFonts.poppins(
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingItem({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: cs.primary.withOpacity(0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: cs.primary, size: 20),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.poppins(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: GoogleFonts.poppins(
                      fontSize: 14,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  Widget _buildAchievementItem(IconData icon, String title, bool achieved) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: achieved ? cs.primary.withOpacity(0.1) : cs.onSurfaceVariant.withOpacity(0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              icon,
              color: achieved ? cs.primary : cs.onSurfaceVariant,
              size: 20,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.poppins(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: achieved ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
          ),
          Icon(
            achieved ? Icons.check_circle : Icons.lock,
            color: achieved ? Colors.green : cs.onSurfaceVariant,
            size: 20,
          ),
        ],
      ),
    );
  }

  void _showEditDialog(String title, TextEditingController controller) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit $title'),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            labelText: title,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              setState(() {});
              Navigator.of(ctx).pop();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _showImagePicker() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Profile picture feature coming soon!')),
    );
  }

  void _showChangePasswordDialog() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Change password feature coming soon!')),
    );
  }

  void _exportUserData() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Data export feature coming soon!')),
    );
  }

  void _showNotificationSettings() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Notification settings coming soon!')),
    );
  }

  void _showPrivacySettings() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Privacy settings coming soon!')),
    );
  }

  void _showHelpSupport() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Help & support coming soon!')),
    );
  }

  void _showAboutDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('About Anchor'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.anchor, size: 48, color: Colors.blue),
            const SizedBox(height: 16),
            const Text('Anchor VR - Mindful Journey App'),
            const SizedBox(height: 8),
            const Text('Version 1.0.0'),
            const SizedBox(height: 8),
            const Text('Your companion for mindful living and social growth.'),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}