import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/session.dart';
import '../widgets/common.dart';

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

/// Connexion ou création de compte.
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _register = false;
  bool _busy = false;
  final _user = TextEditingController();
  final _name = TextEditingController();
  final _pass = TextEditingController();

  Future<void> _go() async {
    setState(() => _busy = true);
    final s = context.read<Session>();
    await guard(context, () async {
      if (_register) {
        await s.register(_user.text.trim(), _name.text.trim(), _pass.text);
      } else {
        await s.login(_user.text.trim(), _pass.text);
      }
    });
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
                TextField(controller: _user, decoration: const InputDecoration(hintText: 'Pseudo', prefixIcon: Icon(Icons.alternate_email)), autocorrect: false),
                if (_register) ...[
                  const SizedBox(height: 12),
                  TextField(controller: _name, decoration: const InputDecoration(hintText: 'Nom affiché', prefixIcon: Icon(Icons.badge_outlined))),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _pass,
                  obscureText: true,
                  decoration: InputDecoration(hintText: _register ? 'Mot de passe (8 caractères au moins)' : 'Mot de passe', prefixIcon: const Icon(Icons.lock_outline)),
                  onSubmitted: (_) => _go(),
                ),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: _busy ? null : _go,
                  child: _busy
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Text(_register ? 'Créer mon compte' : 'Se connecter', style: const TextStyle(fontSize: 17)),
                ),
                TextButton(
                  onPressed: () => setState(() => _register = !_register),
                  child: Text(_register ? 'J\'ai déjà un compte' : 'Créer un compte', style: const TextStyle(color: kText)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
