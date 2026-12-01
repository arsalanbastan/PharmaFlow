import 'package:flutter/material.dart';

enum AppShellDestination { home, orders, accounting, conversations, menu }

class AppBottomNavigation extends StatelessWidget {
  const AppBottomNavigation({
    required this.currentDestination,
    required this.onDestinationSelected,
    this.unreadCount = 0,
    super.key,
  });

  final int unreadCount;
  final AppShellDestination currentDestination;
  final ValueChanged<AppShellDestination> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final compactTheme = Theme.of(
      context,
    ).copyWith(visualDensity: const VisualDensity(horizontal: 0, vertical: -2));

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Theme(
        data: compactTheme,
        child: NavigationBar(
          height: 56,
          maintainBottomViewPadding: true,
          selectedIndex: currentDestination.index,
          onDestinationSelected: (index) {
            onDestinationSelected(AppShellDestination.values[index]);
          },
          destinations: [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'مالی',
            ),
            NavigationDestination(
              icon: Icon(Icons.shopping_cart_outlined),
              selectedIcon: Icon(Icons.shopping_cart),
              label: 'سفارشات',
            ),
            NavigationDestination(
              icon: Icon(Icons.calculate_outlined),
              selectedIcon: Icon(Icons.calculate),
              label: 'حسابداری',
            ),
            NavigationDestination(
              icon: Badge(isLabelVisible: unreadCount>0,label:Text(unreadCount>99?'99+':'$unreadCount'),child:const Icon(Icons.chat_bubble_outline)),
              selectedIcon: Badge(isLabelVisible: unreadCount>0,label:Text(unreadCount>99?'99+':'$unreadCount'),child:const Icon(Icons.chat_bubble)),
              label: 'گفتگوها',
            ),
            NavigationDestination(
              icon: Icon(Icons.menu_outlined),
              selectedIcon: Icon(Icons.menu),
              label: 'منو',
            ),
          ],
        ),
      ),
    );
  }
}
