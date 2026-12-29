import 'package:flutter/widgets.dart';

bool disableDesktopEffects(AppLifecycleState state, bool disableWhenInactive) {
  return switch (state) {
    AppLifecycleState.resumed => false,
    AppLifecycleState.inactive => disableWhenInactive,
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => true,
  };
}
