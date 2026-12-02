import '../price_increases/manager_price_increases_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:connect_ui/connect_view.dart';
import '../../core/auth/manager_app_auth_gate.dart';
import '../../shared/app_shell/app_bottom_navigation.dart';
import '../../shared/app_shell/app_scaffold.dart';
import '../settings/presentation/providers/communication_settings_provider.dart';

class ConnectPage extends ConsumerWidget {
  const ConnectPage({super.key, this.initialMessageId, this.initialTaskId});
  final String? initialMessageId;
  final String? initialTaskId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ManagerAccessScope.of(context).user;
    final api = ref.watch(apiClientProvider);
    final view = ConnectView(key: ValueKey(user.userId), userId: user.userId, manager: user.isManager,
        initialMessageId: initialMessageId, initialTaskId: initialTaskId,
        openPriceNotice:(ctx,id) async { await Navigator.of(ctx).push(MaterialPageRoute<void>(builder:(_)=>ManagerPriceIncreasesPage(initialNoticeId:id))); },
        request: (method, path, {body, query}) => switch(method) {
          'GET' => api.get(path, queryParameters: query),
          'POST' => api.post(path, body: body),
          'PUT' => api.put(path, body: body),
          'DELETE' => api.delete(path),
          _ => throw UnsupportedError(method),
        },
      );
    if (initialMessageId != null || initialTaskId != null) return view;
    return AppScaffold(title: 'گفتگوها', currentDestination: AppShellDestination.conversations, body: view);
  }
}
