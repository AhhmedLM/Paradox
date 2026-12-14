import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import '../core/math/bezier_curve.dart';

/// Active interactive tool on the 2.5D Viewport.
enum StylusTool {
  select('تحديد وتحريك', 'تحريك الطبقات على المستعرض بدقة القلم'),
  drawPath('رسم مسار', 'ارسم مساراً حراً بالقلم ليتحول تلقائياً إلى منحنى سلس'),
  rotate3d('تدوير 2.5D', 'إمالة وتدوير الطبقة حول محاور X و Y و Z'),
  camera('الكاميرا', 'تحريك الكاميرا الشبه ثلاثية الأبعاد ومعاينة العمق');

  const StylusTool(this.labelAr, this.tooltipAr);

  final String labelAr;
  final String tooltipAr;
}

/// Android Tablet Palm Rejection mode.
enum PalmRejectionMode {
  smart('عزل ذكي', 'يعزل راحة اليد تلقائياً عند اقتراب القلم أو اللمس الواسع'),
  stylusOnly('القلم فقط', 'يقبل القلم فقط للرسم والتحريك على المستعرض'),
  allInput('اللمس والقلم', 'يقبل القلم واللمس معاً على المستعرض');

  const PalmRejectionMode(this.labelAr, this.descriptionAr);

  final String labelAr;
  final String descriptionAr;
}

/// Configurable action for the S-Pen / Android Stylus side barrel button.
enum StylusSideButtonAction {
  toggleDrawAndSelect('تبديل الرسم / التحديد'),
  temporaryCamera('تحريك الكاميرا مؤقتاً'),
  addKeyframe('إضافة مفتاح حركة فوري'),
  undo('تراجع سريع');

  const StylusSideButtonAction(this.labelAr);

  final String labelAr;
}

/// Manages Android Tablet Stylus / S-Pen ergonomics: palm rejection, hover
/// reticle, pressure & tilt telemetry, path smoothing, and side-button mapping.
class StylusController extends ChangeNotifier {
  StylusTool _activeTool = StylusTool.select;
  PalmRejectionMode _palmRejectionMode = PalmRejectionMode.smart;
  StylusSideButtonAction _sideButtonAction =
      StylusSideButtonAction.toggleDrawAndSelect;

  bool _showHoverReticle = true;
  bool _pressureAffectsStroke = true;
  double _pathSmoothing = 0.6;
  double _simplifyTolerance = 14.0;

  bool _isHovering = false;
  DateTime _lastHoverAt = DateTime.fromMillisecondsSinceEpoch(0);
  Offset _hoverLocalPosition = Offset.zero;
  Vec2 _hoverStagePosition = Vec2.zero;
  double _lastPressure = 0.0;
  double _lastTiltRad = 0.0;
  PointerDeviceKind _lastDeviceKind = PointerDeviceKind.touch;
  DateTime _lastStylusSeen = DateTime.fromMillisecondsSinceEpoch(0);
  int _palmRejectedCount = 0;
  String? _lastTouchBlockMessage;

  StylusTool get activeTool => _activeTool;
  PalmRejectionMode get palmRejectionMode => _palmRejectionMode;
  StylusSideButtonAction get sideButtonAction => _sideButtonAction;
  bool get showHoverReticle => _showHoverReticle;
  bool get pressureAffectsStroke => _pressureAffectsStroke;
  double get pathSmoothing => _pathSmoothing;
  double get simplifyTolerance => _simplifyTolerance;

  bool get isHovering =>
      _isHovering &&
      DateTime.now().difference(_lastHoverAt).inMilliseconds < 500;
  Offset get hoverLocalPosition => _hoverLocalPosition;
  Vec2 get hoverStagePosition => _hoverStagePosition;
  double get lastPressure => _lastPressure;
  double get lastTiltRad => _lastTiltRad;
  PointerDeviceKind get lastDeviceKind => _lastDeviceKind;
  int get palmRejectedCount => _palmRejectedCount;
  String? get lastTouchBlockMessage => _lastTouchBlockMessage;

  bool get isStylusRecentlyActive =>
      DateTime.now().difference(_lastStylusSeen).inMilliseconds < 700;

  static bool isStylusKind(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;

  static bool isSideButtonPressed(int buttons) =>
      (buttons & kPrimaryStylusButton) != 0 ||
      (buttons & kSecondaryStylusButton) != 0;

  void setTool(StylusTool tool) {
    if (_activeTool == tool) return;
    _activeTool = tool;
    notifyListeners();
  }

  void toggleDrawAndSelect() {
    setTool(
      _activeTool == StylusTool.drawPath
          ? StylusTool.select
          : StylusTool.drawPath,
    );
  }

  void setPalmRejectionMode(PalmRejectionMode mode) {
    if (_palmRejectionMode == mode) return;
    _palmRejectionMode = mode;
    if (mode != PalmRejectionMode.stylusOnly) {
      _lastTouchBlockMessage = null;
    }
    notifyListeners();
  }

  void clearTouchBlockMessage() {
    if (_lastTouchBlockMessage == null) return;
    _lastTouchBlockMessage = null;
    notifyListeners();
  }

  void cyclePalmRejectionMode() {
    final values = PalmRejectionMode.values;
    final next = values[(_palmRejectionMode.index + 1) % values.length];
    setPalmRejectionMode(next);
  }

  void setSideButtonAction(StylusSideButtonAction action) {
    if (_sideButtonAction == action) return;
    _sideButtonAction = action;
    notifyListeners();
  }

  void setShowHoverReticle(bool value) {
    if (_showHoverReticle == value) return;
    _showHoverReticle = value;
    notifyListeners();
  }

  void setPressureAffectsStroke(bool value) {
    if (_pressureAffectsStroke == value) return;
    _pressureAffectsStroke = value;
    notifyListeners();
  }

  void setPathSmoothing(double value) {
    _pathSmoothing = value.clamp(0.0, 1.0);
    notifyListeners();
  }

  void setSimplifyTolerance(double value) {
    _simplifyTolerance = value.clamp(4.0, 40.0);
    notifyListeners();
  }

  final ValueNotifier<int> hoverTick = ValueNotifier<int>(0);

  void updateHover(PointerHoverEvent event, Vec2 stagePos) {
    if (isStylusKind(event.kind)) {
      _lastStylusSeen = DateTime.now();
    }
    _lastDeviceKind = event.kind;
    _isHovering = true;
    _lastHoverAt = DateTime.now();
    _hoverLocalPosition = event.localPosition;
    _hoverStagePosition = stagePos;
    _lastTiltRad = event.tilt;
    hoverTick.value = hoverTick.value + 1;
  }

  void clearHover() {
    if (!_isHovering) return;
    _isHovering = false;
    hoverTick.value = hoverTick.value + 1;
  }

  @override
  void dispose() {
    hoverTick.dispose();
    super.dispose();
  }

  void recordPointerTelemetry(PointerEvent event) {
    _lastDeviceKind = event.kind;
    if (isStylusKind(event.kind)) {
      _lastStylusSeen = DateTime.now();
      final pMax = event.pressureMax > event.pressureMin
          ? (event.pressure - event.pressureMin) /
              (event.pressureMax - event.pressureMin)
          : event.pressure;
      _lastPressure = pMax.clamp(0.0, 1.0);
      _lastTiltRad = event.tilt;
    } else {
      _lastPressure = 1.0;
    }
  }

  /// Decides whether a pointer-down event on the Viewport canvas should be
  /// accepted or rejected as an accidental palm contact.
  bool shouldAcceptCanvasPointer(PointerDownEvent event) {
    final kind = event.kind;
    if (isStylusKind(kind) || kind == PointerDeviceKind.mouse) {
      if (isStylusKind(kind)) {
        _lastStylusSeen = DateTime.now();
      }
      if (_lastTouchBlockMessage != null) {
        _lastTouchBlockMessage = null;
        notifyListeners();
      }
      return true;
    }

    if (_palmRejectionMode == PalmRejectionMode.allInput) {
      if (_lastTouchBlockMessage != null) {
        _lastTouchBlockMessage = null;
        notifyListeners();
      }
      return true;
    }

    if (_palmRejectionMode == PalmRejectionMode.stylusOnly) {
      _palmRejectedCount++;
      _lastTouchBlockMessage = 'وضع «القلم فقط» مفعّل — اضغط هنا لتفعيل اللمس';
      notifyListeners();
      return false;
    }

    // Smart Palm Rejection:
    // 1. Reject touch while stylus is actively hovering or was active within 700ms
    // 2. Reject unusually large contact radius (palm / heel of hand resting on tablet)
    final isLargePalmContact =
        event.radiusMajor > 38.0 || event.size > 0.55;
    if (isHovering || isStylusRecentlyActive || isLargePalmContact) {
      _palmRejectedCount++;
      notifyListeners();
      return false;
    }
    if (_lastTouchBlockMessage != null) {
      _lastTouchBlockMessage = null;
      notifyListeners();
    }
    return true;
  }
}
