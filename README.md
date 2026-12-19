# Share it

Envoie et reçois **tout type de fichier** — photos, vidéos, musique, documents, archives, applications — **d'appareil à appareil, sans internet et sans compte**.

<p align="center"><img src="app/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="96" alt="Icône Share it"></p>

**Android 9 et plus** — un seul APK universel (arm64, armv7, x86_64).

## Comment ça marche

| Étape | Expéditeur | Destinataire |
| :-- | :-- | :-- |
| 1 | Touche **Envoyer**, choisit des fichiers ou des **applications installées** | Touche **Recevoir** |
| 2 | Le téléphone crée **son propre point d'accès Wi-Fi** et affiche un **QR code** | Scanne le QR code |
| 3 | Voit la progression de chaque destinataire | Rejoint le point d'accès **automatiquement**, reçoit tout |

Autres chemins, sans QR code :
- **Même Wi-Fi** : l'expéditeur apparaît dans « À proximité » (annonce UDP) → code **PIN à 4 chiffres**.
- **Saisie manuelle** : adresse IP + PIN.

Aucun serveur distant : l'expéditeur fait tourner un mini-serveur local, le destinataire télécharge directement depuis lui, avec **reprise automatique** en cas de coupure.

## Lecteur intégré selon l'extension

| Type | Extensions (exemples) | Ce que fait l'app |
| :-- | :-- | :-- |
| Image | jpg, png, gif, webp, heic, bmp, avif | Affichage avec zoom |
| Vidéo | mp4, mkv, mov, webm, 3gp, avi | Lecteur intégré (lecture, avance/recul 10 s) |
| Audio | mp3, wav, ogg, opus, m4a, flac, aac | Lecteur intégré |
| Texte | txt, md, log, srt, ini | Lecture (2 premiers Mo) |
| Code | dart, py, js, html, css, java, kt, sql, svg… | Lecture en police à chasse fixe |
| Données | json, xml, yaml, toml | JSON indenté automatiquement |
| Tableau | csv, tsv | Tableau (séparateur `,` `;` ou tabulation détecté) |
| Contact | vcf | Fiches contact (nom, téléphone, e-mail) |
| Archive | zip, jar, tar, tar.gz | Liste du contenu |
| Application | apk | **Installer** (confirmation Android) |
| PDF, Office, livres, autres | pdf, docx, xlsx, epub… | **Ouvrir avec** l'app adaptée du téléphone |

Partout : partager, ouvrir avec, supprimer.

## Mises à jour OTA

Deux couches, comme demandé par la méthode (version.json + rollback) :

1. **En ligne** : à chaque release, la CI publie `share-it.apk` + `version.json` (`version`, `build`, `apk`, `sha256`, `notes`). L'app vérifie en silence au démarrage ; si une version plus récente existe, elle la télécharge, **vérifie l'empreinte SHA-256** puis lance l'installation.
2. **Hors ligne** : pendant un échange, si l'expéditeur a une version plus récente, le destinataire peut **se mettre à jour depuis son téléphone**.

Android refuse toute mise à jour qui n'est pas signée avec la même clé : une fausse version ne peut pas s'installer.
**Rollback** : republier l'APK précédent sous un nouveau tag (`v1.0.2` contenant le code de `v1.0.0`) — `version.json` pointe toujours vers la dernière release.

> Le manifeste est lu sur `https://github.com/<propriétaire>/<dépôt>/releases/latest/download/version.json` : le dépôt (ou au moins ses releases) doit être **public** pour que l'OTA en ligne fonctionne. La mise à jour entre téléphones marche dans tous les cas.

## Sécurité

- Chaque session a un **jeton aléatoire** (QR code) ; sans QR code, **PIN à 4 chiffres limité à 5 essais** (puis nouveau PIN).
- Point d'accès créé par l'app **chiffré WPA2/WPA3**.
- Noms de fichiers reçus **nettoyés** (`../../`, caractères piégés) ; jamais d'écrasement (`photo (1).jpg`).
- Rien n'est exécuté automatiquement : un APK ne s'installe que sur ton action, avec la confirmation d'Android.
- Fichiers lus **par morceaux** : mémoire constante, même pour plusieurs Go.
- Limite connue : sur le réseau local, le transport est en HTTP (pas de certificat possible sans autorité) ; la confidentialité repose sur le chiffrement Wi-Fi du point d'accès et le jeton de session.

## Autorisations Android (demandées au moment utile)

| Autorisation | Pourquoi |
| :-- | :-- |
| Appareils Wi-Fi à proximité (13+) / localisation (8–12) | Créer le point d'accès |
| Caméra | Scanner le QR code |
| Installer des applications | Installer un APK reçu ou une mise à jour |

## Développement

```bash
cd app
flutter pub get
flutter analyze
flutter test          # inclut un vrai transfert entre deux « appareils » en local
flutter run
```

Structure :

```
app/lib/
  core/            # couche applicative (Dart) : protocole, serveur local, client, découverte, OTA, types de fichiers
  screens/         # accueil, envoi, réception, transfert, lecteur, fichiers reçus, réglages
  android/.../MainActivity.kt   # couche native : point d'accès, connexion Wi-Fi, liste des applis
```

## CI / Releases

`.github/workflows/build.yml` : analyse + tests → APK universel signé (Android 9+) → à chaque push sur `main`, release `v<version du pubspec>` si elle n’existe pas encore (ou sur tag `v*`), avec `share-it.apk` et `version.json`. Pour publier une nouvelle version : augmenter `version:` dans `app/pubspec.yaml`.

Secrets attendus pour une signature stable : `SHAREIT_KEYSTORE_BASE64`, `SHAREIT_KEYSTORE_PASSWORD`, `SHAREIT_KEY_ALIAS`, `SHAREIT_KEY_PASSWORD`.
