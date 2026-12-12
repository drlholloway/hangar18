import 'dart:ui' show AppLifecycleState;

/// Turns the app's lifecycle states into the lines a session log gets, so
/// a log that stops shows whether the app was in front at the time.
///
/// Android brings an app back in steps (paused, hidden, inactive, resumed)
/// and only calls it resumed once its window has the focus. With the lock
/// screen or the notification shade on top it stops at inactive and goes
/// back down, which used to leave two "app in the background" lines in a
/// row with nothing between them.
class LifecycleLog {
  AppLifecycleState? _previous;
  bool _cameUp = false;
  String? _last;

  /// The line to write for [state], or null for none.
  String? next(AppLifecycleState state) {
    final from = _previous;
    _previous = state;
    String? text;
    switch (state) {
      case AppLifecycleState.resumed:
        _cameUp = false;
        text = 'app in front';
      case AppLifecycleState.inactive:
        // On the way up only; on the way down it is about to be hidden.
        if (from == AppLifecycleState.hidden ||
            from == AppLifecycleState.paused) {
          _cameUp = true;
        }
      case AppLifecycleState.hidden:
        if (_cameUp) {
          _cameUp = false;
          text = 'app shown, but not in front';
        }
      case AppLifecycleState.paused:
        text = 'app in the background';
      case AppLifecycleState.detached:
        text = 'app closing';
    }
    // A desktop window that loses and regains the focus is resumed again
    // without having left; say it once.
    if (text == null || text == _last) return null;
    return _last = text;
  }
}
