import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/calls.dart';
import '../state/chats_store.dart';
import 'call_screen.dart';
import 'chats_list.dart';
import 'contacts.dart';
import 'feed.dart';
import 'profile.dart';

/// Accueil : Discussions, Fil (stories et publications), Contacts, Profil. Un appel s'affiche par-dessus.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  CallState _lastCall = CallState.idle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<ChatsStore>().load().catchError((_) {}));
  }

  @override
  Widget build(BuildContext context) {
    final calls = context.watch<Calls>();
    if (calls.state != _lastCall) {
      final opening = _lastCall == CallState.idle && calls.state != CallState.idle;
      _lastCall = calls.state;
      if (opening) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CallScreen(), fullscreenDialog: true)),
        );
      }
    }
    final unread = context.select<ChatsStore, int>((c) => c.totalUnread);
    return Scaffold(
      body: IndexedStack(index: _tab, children: const [ChatsListScreen(), FeedScreen(), ContactsScreen(), ProfileScreen()]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(
            icon: Badge(isLabelVisible: unread > 0, label: Text('$unread'), child: const Icon(Icons.chat_bubble_outline)),
            selectedIcon: const Icon(Icons.chat_bubble),
            label: 'Discussions',
          ),
          const NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome), label: 'Fil'),
          const NavigationDestination(icon: Icon(Icons.people_outline), selectedIcon: Icon(Icons.people), label: 'Contacts'),
          const NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profil'),
        ],
      ),
    );
  }
}
