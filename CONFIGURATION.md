# Configuration d'Oni-Messenger — à remplir

Remplis les lignes après les deux-points, puis appuie sur **Commit changes** en bas de la page.
⚠️ **Aucun mot de passe ici** : ce fichier est visible dans le dépôt. Le mot de passe du VPS va dans
Settings → Secrets and variables → Actions (voir en bas).

## Comptes
- Un seul compte pour tout Ashura : celui du site (`https://ashura-project.com`).
  Oni-Messenger ne crée pas de compte : l'application se connecte à `POST /api/login` du site, garde
  la session de son côté (le mot de passe n'est jamais stocké) et rafraîchit le profil par `GET /api/me`.
  Réglage serveur : `SITE_API_URL=https://ashura-project.com` (vide = comptes locaux, pour les tests).
- L'inscription se fait sur `ashura-project.com/inscription`.

## Serveur
- IP du VPS : 217.160.249.236
- Système du VPS (ex. Ubuntu 22.04, voir le panneau IONOS) :
- Domaine (laisse « sslip.io » ou écris ton nom DuckDNS) : sslip.io

## Application
- Nom affiché : Oni-Messenger
- Plateformes : Android d'abord, iPhone plus tard
- Couleurs : noir et rouge (comme le logo)
- Notifications : Firebase (configuré plus tard)

## Fonctions (écris oui ou non)
- Comptes (pseudo + mot de passe) : oui
- Messages privés à deux : oui
- Groupes : oui
- Envoi de photos : oui
- Messages vocaux : oui
- Appels audio : oui
- Appels vidéo : non
- Messages éphémères — délais proposés (ex. 1 min, 1 h, 24 h, après lecture) : oui
- Messages gardés (historique) : oui
- Ajouter un contact par (pseudo, code QR, lien) : oui
- Autre chose que tu veux : profil user pour mettre des publications public et photo profil
  groupe public et privé. et story public et privé pour mettre une publication ou image en story 24h
  

---

## À faire une seule fois (pas dans ce fichier)
1. Dépôt → **Settings → Secrets and variables → Actions → New repository secret** :
   - `VPS_HOST` = 217.160.249.236
   - `VPS_USER` = root
   - `VPS_PASSWORD` = le mot de passe root (panneau IONOS)
2. Panneau IONOS → Réseau → Stratégies de pare-feu : ouvrir **80, 443** (TCP), **3478** (TCP + UDP),
   **49152–49200** (UDP).
