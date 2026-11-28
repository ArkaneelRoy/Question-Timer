import 'dart:async';
import 'dart:convert';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarBrightness: Brightness.dark,
      statusBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const QuestionTimerApp());
}

class QuestionTimerApp extends StatelessWidget {
  const QuestionTimerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const CupertinoApp(
      title: 'Question Timer',
      debugShowCheckedModeBanner: false,
      theme: CupertinoThemeData(
        brightness: Brightness.dark,
        primaryColor: CupertinoColors.systemOrange,
        scaffoldBackgroundColor: CupertinoColors.black,
        barBackgroundColor: CupertinoColors.black,
        textTheme: CupertinoTextThemeData(
          textStyle: TextStyle(
            fontFamily: '.SF Pro Text',
            color: CupertinoColors.white,
            letterSpacing: -0.2,
          ),
        ),
      ),
      home: QuestionTimerScreen(),
    );
  }
}

// --- Data Models with JSON Serialization ---

class QuestionRecord {
  final int questionNumber;
  final Duration duration;

  QuestionRecord({required this.questionNumber, required this.duration});

  Map<String, dynamic> toJson() => {
        'questionNumber': questionNumber,
        'durationMs': duration.inMilliseconds,
      };

  factory QuestionRecord.fromJson(Map<String, dynamic> json) => QuestionRecord(
        questionNumber: json['questionNumber'] as int,
        duration: Duration(milliseconds: json['durationMs'] as int),
      );
}

class TimerSession {
  final String id;
  final DateTime timestamp;
  final Duration totalDuration;
  final List<QuestionRecord> records;

  TimerSession({
    required this.id,
    required this.timestamp,
    required this.totalDuration,
    required this.records,
  });

  Duration get averageDuration {
    if (records.isEmpty) return Duration.zero;
    final totalMs = records.fold<int>(
      0,
      (sum, r) => sum + r.duration.inMilliseconds,
    );
    return Duration(milliseconds: totalMs ~/ records.length);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'timestamp': timestamp.toIso8601String(),
        'totalDurationMs': totalDuration.inMilliseconds,
        'records': records.map((r) => r.toJson()).toList(),
      };

  factory TimerSession.fromJson(Map<String, dynamic> json) => TimerSession(
        id: json['id'] as String,
        timestamp: DateTime.parse(json['timestamp'] as String),
        totalDuration: Duration(milliseconds: json['totalDurationMs'] as int),
        records: (json['records'] as List<dynamic>)
            .map((e) => QuestionRecord.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

// --- Local Storage Service ---

class SessionStorage {
  static const String _storageKey = 'saved_question_sessions_v1';

  static Future<List<TimerSession>> loadSessions() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_storageKey) ?? [];
    return rawList
        .map((item) =>
            TimerSession.fromJson(jsonDecode(item) as Map<String, dynamic>))
        .toList();
  }

  static Future<void> saveSession(TimerSession session) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getStringList(_storageKey) ?? [];
    existing.insert(0, jsonEncode(session.toJson()));
    await prefs.setStringList(_storageKey, existing);
  }

  static Future<void> deleteSession(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final sessions = await loadSessions();
    sessions.removeWhere((s) => s.id == id);
    await prefs.setStringList(
      _storageKey,
      sessions.map((s) => jsonEncode(s.toJson())).toList(),
    );
  }
}

// --- Shared Duration Formatter ---

String formatDuration(Duration d, {bool showHundredths = true}) {
  final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (!showHundredths) {
    final hours = d.inHours;
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }
  final hundredths =
      (d.inMilliseconds.remainder(1000) ~/ 10).toString().padLeft(2, '0');
  return '$minutes:$seconds.$hundredths';
}

// --- Main Timer Screen ---

class QuestionTimerScreen extends StatefulWidget {
  const QuestionTimerScreen({super.key});

  @override
  State<QuestionTimerScreen> createState() => _QuestionTimerScreenState();
}

class _QuestionTimerScreenState extends State<QuestionTimerScreen> {
  final Stopwatch _currentStopwatch = Stopwatch();
  final Stopwatch _totalStopwatch = Stopwatch();
  Timer? _ticker;

  int _currentQuestionNumber = 1;
  final List<QuestionRecord> _records = [];
  int _savedSessionCount = 0;

  @override
  void initState() {
    super.initState();
    _refreshSessionCount();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _refreshSessionCount() async {
    final sessions = await SessionStorage.loadSessions();
    if (mounted) {
      setState(() => _savedSessionCount = sessions.length);
    }
  }

  void _startTicker() {
    _ticker ??= Timer.periodic(const Duration(milliseconds: 30), (_) {
      setState(() {});
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  void _togglePlayPause() {
    HapticFeedback.lightImpact();
    setState(() {
      if (_currentStopwatch.isRunning) {
        _currentStopwatch.stop();
        _totalStopwatch.stop();
        _stopTicker();
      } else {
        _currentStopwatch.start();
        _totalStopwatch.start();
        _startTicker();
      }
    });
  }

  void _nextQuestion() {
    HapticFeedback.mediumImpact();

    if (!_currentStopwatch.isRunning &&
        _currentStopwatch.elapsedMilliseconds == 0) {
      _togglePlayPause();
      return;
    }

    setState(() {
      _records.insert(
        0,
        QuestionRecord(
          questionNumber: _currentQuestionNumber,
          duration: _currentStopwatch.elapsed,
        ),
      );

      _currentQuestionNumber++;
      _currentStopwatch.reset();

      if (!_currentStopwatch.isRunning) {
        _currentStopwatch.start();
        _totalStopwatch.start();
        _startTicker();
      }
    });
  }

  Future<void> _finishAndSaveSession() async {
    HapticFeedback.mediumImpact();

    if (_currentStopwatch.elapsedMilliseconds > 0) {
      _records.insert(
        0,
        QuestionRecord(
          questionNumber: _currentQuestionNumber,
          duration: _currentStopwatch.elapsed,
        ),
      );
    }

    final totalElapsed = _totalStopwatch.elapsed;

    setState(() {
      _currentStopwatch.stop();
      _currentStopwatch.reset();
      _totalStopwatch.stop();
      _stopTicker();
    });

    if (_records.isNotEmpty) {
      // Store records in chronological order (Q1, Q2, Q3...) for history
      final chronologicalRecords = _records.reversed.toList();
      final session = TimerSession(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        timestamp: DateTime.now(),
        totalDuration: totalElapsed,
        records: chronologicalRecords,
      );

      await SessionStorage.saveSession(session);
      await _refreshSessionCount();
    }
  }

  void _resetAll() {
    HapticFeedback.heavyImpact();
    setState(() {
      _currentStopwatch.stop();
      _currentStopwatch.reset();
      _totalStopwatch.stop();
      _totalStopwatch.reset();
      _stopTicker();
      _currentQuestionNumber = 1;
      _records.clear();
    });
  }

  void _openHistory() async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => const SessionHistoryScreen(),
      ),
    );
    _refreshSessionCount();
  }

  Duration get _averageTime {
    if (_records.isEmpty) return Duration.zero;
    final totalMs = _records.fold<int>(
      0,
      (sum, item) => sum + item.duration.inMilliseconds,
    );
    return Duration(milliseconds: totalMs ~/ _records.length);
  }

  Duration? get _fastestDuration {
    if (_records.length < 2) return null;
    return _records.map((r) => r.duration).reduce((a, b) => a < b ? a : b);
  }

  Duration? get _slowestDuration {
    if (_records.length < 2) return null;
    return _records.map((r) => r.duration).reduce((a, b) => a > b ? a : b);
  }

  @override
  Widget build(BuildContext context) {
    final isRunning = _currentStopwatch.isRunning;
    final hasStarted = _currentStopwatch.elapsedMilliseconds > 0 || isRunning;
    final fastest = _fastestDuration;
    final slowest = _slowestDuration;

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: _openHistory,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(CupertinoIcons.clock, size: 20),
              const SizedBox(width: 4),
              Text(
                _savedSessionCount > 0
                    ? 'History ($_savedSessionCount)'
                    : 'History',
                style: const TextStyle(fontSize: 16),
              ),
            ],
          ),
        ),
        middle: const Text(
          'Question Timer',
          style: TextStyle(
            fontFamily: '.SF Pro Display',
            fontWeight: FontWeight.w600,
            letterSpacing: -0.3,
          ),
        ),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: (_records.isNotEmpty || hasStarted) ? _resetAll : null,
          child: const Text(
            'New',
            style: TextStyle(fontSize: 16),
          ),
        ),
        border: const Border(
          bottom: BorderSide(
            color: Color(0xFF2C2C2E),
            width: 0.5,
          ),
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            // iOS Grouped Summary Strip
            Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1E),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _IOSStatItem(
                    label: 'TOTAL',
                    value: formatDuration(
                      _totalStopwatch.elapsed,
                      showHundredths: false,
                    ),
                  ),
                  Container(
                    height: 24,
                    width: 0.5,
                    color: const Color(0xFF38383A),
                  ),
                  _IOSStatItem(
                    label: 'SOLVED',
                    value: '${_records.length}',
                  ),
                  Container(
                    height: 24,
                    width: 0.5,
                    color: const Color(0xFF38383A),
                  ),
                  _IOSStatItem(
                    label: 'AVERAGE',
                    value: formatDuration(
                      _averageTime,
                      showHundredths: false,
                    ),
                  ),
                ],
              ),
            ),

            // Giant iOS Chess-Clock Tap Area
            Expanded(
              flex: 5,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: GestureDetector(
                  onTap: _nextQuestion,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: isRunning
                          ? const Color(0xFF1C1C1E)
                          : const Color(0xFF141416),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: isRunning
                            ? CupertinoColors.systemOrange
                                .withValues(alpha: 0.65)
                            : const Color(0xFF2C2C2E),
                        width: isRunning ? 1.5 : 1,
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: isRunning
                                ? CupertinoColors.systemOrange
                                    .withValues(alpha: 0.16)
                                : const Color(0xFF2C2C2E),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            'QUESTION $_currentQuestionNumber',
                            style: TextStyle(
                              fontFamily: '.SF Pro Text',
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1.1,
                              color: isRunning
                                  ? CupertinoColors.systemOrange
                                  : CupertinoColors.systemGrey,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            formatDuration(_currentStopwatch.elapsed),
                            style: const TextStyle(
                              fontFamily: '.SF Pro Display',
                              fontSize: 76,
                              fontWeight: FontWeight.w200,
                              letterSpacing: -2.0,
                              color: CupertinoColors.white,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              isRunning
                                  ? CupertinoIcons.hand_draw_fill
                                  : CupertinoIcons.play_fill,
                              size: 15,
                              color: isRunning
                                  ? CupertinoColors.systemOrange
                                  : CupertinoColors.systemGrey,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              isRunning
                                  ? 'Tap anywhere for next question'
                                  : 'Tap to start timer',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: isRunning
                                    ? CupertinoColors.systemOrange
                                    : CupertinoColors.systemGrey,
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

            // Classic iOS Circular Stopwatch Controls
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _IOSCircleButton(
                    label: 'Save',
                    backgroundColor: const Color(0xFF2C2C2E),
                    foregroundColor: (hasStarted || _records.isNotEmpty)
                        ? CupertinoColors.systemOrange
                        : CupertinoColors.systemGrey,
                    onPressed: (hasStarted || _records.isNotEmpty)
                        ? _finishAndSaveSession
                        : null,
                  ),
                  _IOSCircleButton(
                    label: isRunning ? 'Pause' : 'Start',
                    backgroundColor: isRunning
                        ? const Color(0xFF330E0B)
                        : const Color(0xFF0A2E16),
                    foregroundColor: isRunning
                        ? CupertinoColors.systemRed
                        : CupertinoColors.systemGreen,
                    onPressed: _togglePlayPause,
                  ),
                ],
              ),
            ),

            const SizedBox(height: 12),

            // iOS Lap-Style Recorded Questions List
            Expanded(
              flex: 4,
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1C1C1E),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: _records.isEmpty
                    ? const Center(
                        child: Text(
                          'No questions recorded yet',
                          style: TextStyle(
                            color: CupertinoColors.systemGrey,
                            fontSize: 15,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: EdgeInsets.zero,
                        itemCount: _records.length,
                        separatorBuilder: (_, __) => Container(
                          height: 0.5,
                          margin: const EdgeInsets.only(left: 16),
                          color: const Color(0xFF38383A),
                        ),
                        itemBuilder: (context, index) {
                          final record = _records[index];
                          final isFastest =
                              fastest != null && record.duration == fastest;
                          final isSlowest =
                              slowest != null && record.duration == slowest;

                          Color rowColor = CupertinoColors.white;
                          if (isFastest) {
                            rowColor = CupertinoColors.systemGreen;
                          } else if (isSlowest) {
                            rowColor = CupertinoColors.systemRed;
                          }

                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 13,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Question ${record.questionNumber}',
                                  style: TextStyle(
                                    fontSize: 16,
                                    color: rowColor,
                                  ),
                                ),
                                Text(
                                  formatDuration(record.duration),
                                  style: TextStyle(
                                    fontFamily: '.SF Pro Text',
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                    color: rowColor,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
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

// --- Saved Sessions History Screen ---

class SessionHistoryScreen extends StatefulWidget {
  const SessionHistoryScreen({super.key});

  @override
  State<SessionHistoryScreen> createState() => _SessionHistoryScreenState();
}

class _SessionHistoryScreenState extends State<SessionHistoryScreen> {
  List<TimerSession> _sessions = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final data = await SessionStorage.loadSessions();
    if (mounted) {
      setState(() {
        _sessions = data;
        _loading = false;
      });
    }
  }

  Future<void> _deleteSession(String id) async {
    HapticFeedback.mediumImpact();
    await SessionStorage.deleteSession(id);
    await _load();
  }

  String _formatDate(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final hour = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final minute = dt.minute.toString().padLeft(2, '0');
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year} • $hour:$minute $period';
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        previousPageTitle: 'Timer',
        middle: Text(
          'Saved Sessions',
          style: TextStyle(
            fontFamily: '.SF Pro Display',
            fontWeight: FontWeight.w600,
          ),
        ),
        border: Border(
          bottom: BorderSide(color: Color(0xFF2C2C2E), width: 0.5),
        ),
      ),
      child: SafeArea(
        child: _loading
            ? const Center(child: CupertinoActivityIndicator())
            : _sessions.isEmpty
                ? const Center(
                    child: Text(
                      'No saved sessions yet.\nTap "Save" after a session to store it.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: CupertinoColors.systemGrey,
                        fontSize: 15,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _sessions.length,
                    itemBuilder: (context, index) {
                      final session = _sessions[index];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1C1C1E),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: CupertinoButton(
                          padding: const EdgeInsets.all(16),
                          onPressed: () {
                            Navigator.of(context).push(
                              CupertinoPageRoute(
                                builder: (_) => SessionDetailScreen(
                                  session: session,
                                  formattedDate: _formatDate(session.timestamp),
                                ),
                              ),
                            );
                          },
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _formatDate(session.timestamp),
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: CupertinoColors.systemGrey,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      '${session.records.length} Questions  •  Total ${formatDuration(session.totalDuration, showHundredths: false)}',
                                      style: const TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w600,
                                        color: CupertinoColors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Avg ${formatDuration(session.averageDuration, showHundredths: false)} per question',
                                      style: const TextStyle(
                                        fontSize: 14,
                                        color: CupertinoColors.systemOrange,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              CupertinoButton(
                                padding: const EdgeInsets.all(8),
                                onPressed: () => _deleteSession(session.id),
                                child: const Icon(
                                  CupertinoIcons.trash,
                                  size: 19,
                                  color: CupertinoColors.systemRed,
                                ),
                              ),
                              const Icon(
                                CupertinoIcons.chevron_right,
                                size: 18,
                                color: CupertinoColors.systemGrey2,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}

// --- Individual Saved Session Breakdown Screen ---

class SessionDetailScreen extends StatelessWidget {
  final TimerSession session;
  final String formattedDate;

  const SessionDetailScreen({
    super.key,
    required this.session,
    required this.formattedDate,
  });

  @override
  Widget build(BuildContext context) {
    final hasMultiple = session.records.length >= 2;
    final fastest = hasMultiple
        ? session.records.map((r) => r.duration).reduce((a, b) => a < b ? a : b)
        : null;
    final slowest = hasMultiple
        ? session.records.map((r) => r.duration).reduce((a, b) => a > b ? a : b)
        : null;

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        previousPageTitle: 'Sessions',
        middle: Text(
          formattedDate,
          style: const TextStyle(
            fontFamily: '.SF Pro Display',
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        border: const Border(
          bottom: BorderSide(color: Color(0xFF2C2C2E), width: 0.5),
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1E),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _IOSStatItem(
                    label: 'TOTAL',
                    value: formatDuration(
                      session.totalDuration,
                      showHundredths: false,
                    ),
                  ),
                  Container(
                    height: 24,
                    width: 0.5,
                    color: const Color(0xFF38383A),
                  ),
                  _IOSStatItem(
                    label: 'QUESTIONS',
                    value: '${session.records.length}',
                  ),
                  Container(
                    height: 24,
                    width: 0.5,
                    color: const Color(0xFF38383A),
                  ),
                  _IOSStatItem(
                    label: 'AVERAGE',
                    value: formatDuration(
                      session.averageDuration,
                      showHundredths: false,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                decoration: BoxDecoration(
                  color: const Color(0xFF1C1C1E),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: ListView.separated(
                  itemCount: session.records.length,
                  separatorBuilder: (_, __) => Container(
                    height: 0.5,
                    margin: const EdgeInsets.only(left: 16),
                    color: const Color(0xFF38383A),
                  ),
                  itemBuilder: (context, index) {
                    final record = session.records[index];
                    final isFastest =
                        fastest != null && record.duration == fastest;
                    final isSlowest =
                        slowest != null && record.duration == slowest;

                    Color rowColor = CupertinoColors.white;
                    if (isFastest) {
                      rowColor = CupertinoColors.systemGreen;
                    } else if (isSlowest) {
                      rowColor = CupertinoColors.systemRed;
                    }

                    return Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Question ${record.questionNumber}',
                            style: TextStyle(fontSize: 16, color: rowColor),
                          ),
                          Text(
                            formatDuration(record.duration),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                              color: rowColor,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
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

// --- Reusable iOS UI Components ---

class _IOSStatItem extends StatelessWidget {
  final String label;
  final String value;

  const _IOSStatItem({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.6,
            color: CupertinoColors.systemGrey,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: const TextStyle(
            fontFamily: '.SF Pro Display',
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: CupertinoColors.white,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _IOSCircleButton extends StatelessWidget {
  final String label;
  final Color backgroundColor;
  final Color foregroundColor;
  final VoidCallback? onPressed;

  const _IOSCircleButton({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onPressed,
      child: Opacity(
        opacity: onPressed == null ? 0.45 : 1.0,
        child: Container(
          width: 78,
          height: 78,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: backgroundColor,
          ),
          padding: const EdgeInsets.all(3),
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: CupertinoColors.black,
                width: 2,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: foregroundColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}