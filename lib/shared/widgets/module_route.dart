import 'package:flutter/material.dart';

import 'access_guard.dart';

export 'access_guard.dart';

/// Check access before building a route, including when a notification or an
/// activity link skips the module's home screen. Re-check while the route is
/// mounted so revoking access also closes live forms and their subscriptions.
class ModuleRoute<T> extends MaterialPageRoute<T> {
  ModuleRoute._(String scope, WidgetBuilder build, {super.fullscreenDialog})
      : super(
          builder: (_) => AccessGuard(
            scope: scope,
            child: Builder(builder: build),
          ),
        );

  ModuleRoute.business({required WidgetBuilder builder})
      : this._('business', builder);

  ModuleRoute.hireService({required WidgetBuilder builder})
      : this._('hire_service', builder);

  ModuleRoute.findJob({required WidgetBuilder builder})
      : this._('find_job', builder);

  ModuleRoute.instantHelp({required WidgetBuilder builder})
      : this._('instant_help', builder);

  ModuleRoute.earnHourly({
    required WidgetBuilder builder,
    bool fullscreenDialog = false,
  }) : this._('earn_hourly', builder, fullscreenDialog: fullscreenDialog);

  /// The same booking screens serve both parties. A registered worker can
  /// also hire someone, so use the role on the booking, not the account.
  ModuleRoute.booking({
    required bool isWorker,
    required WidgetBuilder builder,
    bool fullscreenDialog = false,
  }) : this._(isWorker ? 'earn_hourly' : 'instant_help', builder,
            fullscreenDialog: fullscreenDialog);
}
