import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:connect_ui/connect_status.dart';
import '../../features/settings/presentation/providers/communication_settings_provider.dart';
import 'package:go_router/go_router.dart';

import 'app_bottom_navigation.dart';

class AppScaffold extends ConsumerWidget {
  const AppScaffold({
    required this.title,
    required this.currentDestination,
    required this.body,
    super.key,
  });

  final String title;
  final AppShellDestination currentDestination;
  final Widget body;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: title.isEmpty ? null : AppBar(title: Text(title)),

        body: SafeArea(child: body),

        bottomNavigationBar: ConnectStatus(
          request: (method,path,{body,query}) async {
            final api=ref.read(apiClientProvider);
            return method=='GET' ? await api.get(path,queryParameters:query) : await api.post(path,body:body);
          },
          builder: (context,count) => AppBottomNavigation(
          unreadCount: count,
          currentDestination: currentDestination,
          onDestinationSelected: (destination) {
            switch (destination) {
              case AppShellDestination.home:
                if (currentDestination != AppShellDestination.home) {
                  context.go('/');
                }

              case AppShellDestination.orders:
                if (currentDestination != AppShellDestination.orders) {
                  context.go('/orders');
                }
              case AppShellDestination.accounting:
                if (currentDestination != AppShellDestination.accounting) {
                  context.go('/accounting');
                }
              case AppShellDestination.conversations:
                if (currentDestination != AppShellDestination.conversations) {
                  context.go('/connect');
                }

              case AppShellDestination.menu:
                if (currentDestination != AppShellDestination.menu) {
                  context.go('/menu');
                }
            }
          },
        )),
      ),
    );
  }
}
