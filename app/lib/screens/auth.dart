import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/session.dart';
import '../widgets/common.dart';
import '../config.dart';

/// Écran de démarrage : logo d'Ashura, puis le masque d'Oni-Messenger.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 900),
          builder: (c, v, child) => Opacity(opacity: v, child: Transform.scale(scale: 0.9 + 0.1 * v, child: child)),
          child: Image.asset('assets/logo_dev.png', width: 300),
        ),
      ),
    );
  }
}

/// Connexion avec le compte Ashura (unique, commun à toutes les applications).
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _busy = false;
  final _user = TextEditingController();
  final _pass = TextEditingController();

  Future<void> _go() async {
    setState(() => _busy = true);
    final s = context.read<Session>();
    await guard(context, () => s.login(_user.text.trim(), _pass.text));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Image.asset('assets/logo_app.png', height: 170),
                const SizedBox(height: 8),
                const Text('Oni-Messenger', textAlign: TextAlign.center, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: kRed, letterSpacing: 1)),
                const Text('Messages chiffrés de bout en bout', textAlign: TextAlign.center, style: TextStyle(color: kTextDim)),
                const SizedBox(height: 28),
                TextField(
                  controller: _user,
                  decoration: const InputDecoration(hintText: 'Pseudo ou email Ashura', prefixIcon: Icon(Icons.alternate_email)),
                  autocorrect: false,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _pass,
                  obscureText: true,
                  decoration: const InputDecoration(hintText: 'Mot de passe', prefixIcon: Icon(Icons.lock_outline)),
                  onSubmitted: (_) => _go(),
                ),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: _busy ? null : _go,
                  child: _busy
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('Se connecter', style: TextStyle(fontSize: 17)),
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: kSurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: kSurface2),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Un seul compte', style: TextStyle(fontWeight: FontWeight.w700, color: kText)),
                      SizedBox(height: 6),
                      Text(
                        'Votre compte Ashura fonctionne sur toutes les applications. '
                        'Créez-le sur ashura-project.com/inscription, puis connectez-vous ici.',
                        style: TextStyle(color: kTextDim, fontSize: 13, height: 1.35),
                      ),
                      SizedBox(height: 6),
                      SelectableText(
                        kRegisterUrl,
                        style: TextStyle(color: kRed, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
