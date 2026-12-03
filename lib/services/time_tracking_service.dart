import 'package:amplify_api/amplify_api.dart';
import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:amplify_flutter/amplify_flutter.dart';
import '../models/ModelProvider.dart';
import 'package:window_manager/window_manager.dart';
import 'package:cuc_app/services/backup_aware_api.dart';

class TimeTrackingService with WindowListener {
  static final TimeTrackingService _instance = TimeTrackingService._internal();
  static TimeTrackingService get instance => _instance;

  TimeTrackingService._internal();

  Timer? _tickTimer;
  Timer? _syncTimer;
  DateTime? _lastActivityTime;
  
  int _activeSeconds = 0;
  int _idleSeconds = 0;
  String _status = 'Active'; // Active, Idle, Minimized, Offline
  
  bool _isTracking = false;
  dynamic _currentSessionId;

  void startTracking(dynamic sessionId) {
    if (_isTracking) stopTracking();
    debugPrint('Started TimeTracking for session $sessionId');
    _isTracking = true;
    _currentSessionId = sessionId;
    _activeSeconds = 0;
    _idleSeconds = 0;
    _status = 'Active';
    _lastActivityTime = DateTime.now();

    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      windowManager.addListener(this);
    }

    // Tick every second to accumulate time
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _tick();
    });

    // Sync to DB every minute
    _syncTimer = Timer.periodic(const Duration(minutes: 1), (timer) {
      syncToDatabase();
    });
  }

  Future<void> stopTracking() async {
    if (!_isTracking) return;
    debugPrint('Stopping TimeTracking for session $_currentSessionId');
    _isTracking = false;
    _tickTimer?.cancel();
    _syncTimer?.cancel();
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      windowManager.removeListener(this);
    }
    
    if (_currentSessionId != null) {
      _status = 'Offline';
      await syncToDatabase(isLogout: true);
    }
    _currentSessionId = null;
  }

  void registerActivity() {
    if (!_isTracking || _status == 'Minimized') return;
    final wasInactive = _status == 'Idle' || _status == 'Offline';
    _lastActivityTime = DateTime.now();
    if (wasInactive) {
      _status = 'Active';
      syncToDatabase(); // Immediate sync on state change
    }
  }

  void _tick() {
    if (!_isTracking) return;

    if (_status == 'Minimized') {
      _idleSeconds++;
    } else {
      // Check for Idle / Offline inactivity timeouts
      if (_lastActivityTime != null) {
        final idleMins = DateTime.now().difference(_lastActivityTime!).inMinutes;
        if (idleMins >= 30) {
          // Exceeded 30 minutes of total inactivity -> Auto-offline at last activity time
          if (_status != 'Offline') {
            _status = 'Offline';
            syncToDatabase(isLogout: true, customLogoutTime: _lastActivityTime);
          }
          _idleSeconds++;
        } else if (idleMins >= 3) {
          if (_status == 'Active') {
            _status = 'Idle';
            syncToDatabase(); // Immediate sync on state change
          }
          _idleSeconds++;
        } else {
          _activeSeconds++;
        }
      } else {
        _activeSeconds++;
      }
    }
  }

  Future<void> syncToDatabase({bool isLogout = false, DateTime? customLogoutTime}) async {
    if (_currentSessionId == null) return;

    try {
      final req = ModelQueries.list(UserSessions.classType, where: UserSessions.ID.eq(_currentSessionId.toString()), limit: 1);
      final res = await Amplify.API.query(request: req).response;
      if (res.hasErrors) {
        debugPrint('Error querying session for sync: ${res.errors}');
        return;
      }
      if (res.data?.items.isNotEmpty == true) {
        final session = res.data!.items.first!;
        var updated = session.copyWith(
          status: _status,
          active_seconds: _activeSeconds,
          idle_seconds: _idleSeconds,
          logout_time: isLogout
              ? (customLogoutTime ?? DateTime.now()).toIso8601String()
              : null,
          is_active: !isLogout,
        );

        await BackupAwareApi().update(updated);
      }
    } catch (e) {
      debugPrint('Error syncing time tracker: $e');
    }
  }

  @override
  void onWindowMinimize() {
    if (!_isTracking) return;
    _status = 'Minimized';
    syncToDatabase();
  }

  @override
  void onWindowRestore() {
    if (!_isTracking) return;
    _status = 'Active';
    _lastActivityTime = DateTime.now();
    syncToDatabase();
  }

  @override
  void onWindowClose() async {
    // Window close logout and session closing are handled by MyAppState.onWindowClose.
  }
}
