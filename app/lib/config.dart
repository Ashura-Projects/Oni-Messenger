/// Adresse du serveur d'Oni-Messenger (VPS IONOS, HTTPS automatique par sslip.io).
const String kServer = 'https://217-160-249-236.sslip.io';
const String kWsServer = 'wss://217-160-249-236.sslip.io/ws';

/// Compte unique Ashura : c'est celui du site, utilisé par toutes les applications.
const String kSiteUrl = 'https://ashura-project.com';
const String kRegisterUrl = '$kSiteUrl/inscription';

/// Lien de téléchargement de l'application (toujours la dernière version publiée).
const String kDownloadUrl = '$kServer/apk/oni-messenger.apk';

/// Lien d'invitation (QR code ou partage) : `onimessenger://add/pseudo`.
String inviteLink(String username) => 'onimessenger://add/$username';

/// Durées proposées pour les messages éphémères (secondes ; 0 = « après lecture »).
const List<(int, String)> kEphemeralChoices = [
  (-1, 'Désactivé'),
  (0, 'Après lecture'),
  (30, '30 secondes'),
  (300, '5 minutes'),
  (3600, '1 heure'),
  (86400, '24 heures'),
  (604800, '7 jours'),
];

String mediaUrl(String path) => path.startsWith('http') ? path : '$kServer$path';
