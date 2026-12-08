import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// none: no USB host attached; waiting: attached, the host daemon hasn't answered yet.
enum UsbState { none, waiting, connected }

enum IssueLevel { warn, error }

class Issue {
  Issue(this.level, this.title, this.detail, this.time);

  final IssueLevel level;
  final String title;
  final String detail;
  final DateTime time;
}

/// Report IDs, matching HidReportDescriptor.kt.
abstract final class ReportId {
  static const keyboard = 1;
  static const mouse = 2;
}

/// Flutter side of the native HID bridge. Holds the latest status and the issue log.
class HidService extends ChangeNotifier {
  HidService._() {
    _events.receiveBroadcastStream().listen(_onEvent, onError: (Object e) {
      _addIssue(IssueLevel.error, '內部錯誤', e.toString());
    });
  }

  static final instance = HidService._();

  static const _methods = MethodChannel('com.justaboard/hid');
  static const _events = EventChannel('com.justaboard/events');
  static const _reports = BasicMessageChannel<ByteData?>('com.justaboard/report', BinaryCodec());

  bool stylus = false;
  UsbState usb = UsbState.none;

  /// Screen density in physical pixels per inch, for sizes given in centimeters.
  double dpi = 160;

  final _configStream = StreamController<String>.broadcast();

  /// Panel configurations sent by the host (JSON, see layout.dart).
  Stream<String> get configs => _configStream.stream;

  final List<Issue> issues = [];

  /// Issues that arrived since the user last opened the issue list.
  int unseenIssues = 0;

  bool get connected => usb == UsbState.connected;

  void _onEvent(dynamic event) {
    final map = Map<String, dynamic>.from(event as Map);
    switch (map['type']) {
      case 'status':
        stylus = map['stylus'] as bool;
        usb = UsbState.values.byName(map['usb'] as String);
        dpi = (map['dpi'] as num?)?.toDouble() ?? dpi;
        notifyListeners();
      case 'config':
        _configStream.add(map['json'] as String);
      case 'issue':
        _addIssue(
          map['level'] == 'error' ? IssueLevel.error : IssueLevel.warn,
          map['title'] as String,
          map['detail'] as String,
          DateTime.fromMillisecondsSinceEpoch(map['time'] as int),
        );
    }
  }

  void _addIssue(IssueLevel level, String title, String detail, [DateTime? time]) {
    issues.insert(0, Issue(level, title, detail, time ?? DateTime.now()));
    if (issues.length > 100) issues.removeLast();
    unseenIssues++;
    notifyListeners();
  }

  void markIssuesSeen() {
    if (unseenIssues == 0) return;
    unseenIssues = 0;
    notifyListeners();
  }

  void clearIssues() {
    issues.clear();
    unseenIssues = 0;
    notifyListeners();
  }

  Future<void> _call(String method, [Map<String, Object?>? args]) async {
    try {
      await _methods.invokeMethod<void>(method, args);
    } on PlatformException catch (e) {
      _addIssue(IssueLevel.error, '操作失敗', '$method: ${e.code}\n${e.message ?? ''}\n${e.details ?? ''}');
    }
  }

  Future<void> setSurface(bool active) => _call('setSurface', {'active': active});
  Future<void> setPerformance(bool on) => _call('setPerformance', {'on': on});
  Future<void> setPenEnabled(bool on) => _call('setPenEnabled', {'on': on});
  Future<void> saveSettings(String json) => _call('saveSettings', {'json': json});

  /// The panel configuration last received from the host.
  Future<String?> loadConfig() async {
    try {
      return await _methods.invokeMethod<String>('loadConfig');
    } on PlatformException catch (e) {
      _addIssue(IssueLevel.error, '設定讀取失敗', '${e.code}\n${e.message ?? ''}');
      return null;
    }
  }

  Future<String?> loadSettings() async {
    try {
      return await _methods.invokeMethod<String>('loadSettings');
    } on PlatformException catch (e) {
      _addIssue(IssueLevel.error, '設定讀取失敗', '${e.code}\n${e.message ?? ''}');
      return null;
    }
  }

  /// Finger touches starting in [rects] (logical px) reach the surface even while the pen is near.
  Future<void> setTouchExempt(List<Rect> rects, double pixelRatio) => _call('setTouchExempt', {
        'rects': [
          for (final r in rects) ...[r.left, r.top, r.right, r.bottom].map((v) => v * pixelRatio),
        ],
      });

  void sendReport(int id, List<int> payload) {
    if (!connected) return;
    final bytes = Uint8List(payload.length + 1)
      ..[0] = id
      ..setRange(1, payload.length + 1, payload);
    _reports.send(bytes.buffer.asByteData());
  }
}
