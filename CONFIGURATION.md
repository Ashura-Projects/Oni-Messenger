# Configuration d'Oni-Messenger — à remplir

Remplis les lignes après les deux-points, puis appuie sur **Commit changes** en bas de la page.
⚠️ **Aucun mot de passe ici** : ce fichier est visible dans le dépôt. Le mot de passe du VPS va dans
Settings → Secrets and variables → Actions (voir en bas).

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
- Groupes :
- Envoi de photos :
- Messages vocaux :
- Appels audio :
- Appels vidéo :
- Messages éphémères — délais proposés (ex. 1 min, 1 h, 24 h, après lecture) :
- Messages gardés (historique) : oui
- Ajouter un contact par (pseudo, code QR, lien) :
- Autre chose que tu veux :

---

## À faire une seule fois (pas dans ce fichier)
1. Dépôt → **Settings → Secrets and variables → Actions → New repository secret** :
   - `VPS_HOST` = 217.160.249.236
   - `VPS_USER` = root
   - `VPS_PASSWORD` = le mot de passe root (panneau IONOS)
2. Panneau IONOS → Réseau → Stratégies de pare-feu : ouvrir **80, 443** (TCP), **3478** (TCP + UDP),
   **49152–49200** (UDP).
