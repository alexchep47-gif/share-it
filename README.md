# Share it

Envoie et reçois **tout type de fichier** — photos, vidéos, musique, documents, archives, applications — **d'appareil à appareil, sans internet et sans compte**.

<p align="center"><img src="app/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="96" alt="Icône Share it"></p>

**Android 9 et plus** — un seul APK universel (arm64, armv7, x86_64), **moins de 40 Mo** (vérifié à chaque build).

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

### Transfert rapide

- **Wi-Fi 5 GHz direct** (Android 10+) : l'expéditeur crée un groupe Wi-Fi Direct sur la bande 5 GHz, bien plus rapide et moins encombrée que le 2,4 GHz. Si le téléphone ne le permet pas, retour automatique au point d'accès classique. Un bouton **Mode compatible (2,4 GHz)** sert aux téléphones qui ne captent pas le 5 GHz.
- **Plusieurs connexions en parallèle** : un gros fichier est découpé en 4 morceaux téléchargés en même temps ; un morceau terminé vient aider le plus lent. La reprise après coupure garde chaque morceau.
- **Plusieurs fichiers à la fois** (3) : les petits fichiers ne laissent plus le Wi-Fi au repos.
- **Gros blocs de 1 Mo** en lecture et en écriture, écran rafraîchi ~10 fois par seconde au lieu de chaque paquet.
- **Wi-Fi maintenu en pleine puissance** pendant le transfert (pas d'économie d'énergie qui bride le débit).

### En arrière-plan, et jusqu'à 10 personnes

- **Le transfert continue quand on quitte l'app** (bouton Accueil, autre application, écran éteint, et même app fermée depuis les applications récentes) : service Android au premier plan, Wi-Fi et processeur maintenus éveillés, moteur Flutter gardé en vie.
- **Barre de notifications** : fichier en cours, nombre de fichiers transférés sur le total (ex. « 3/10 fichiers reçus »), pourcentage, taille et vitesse. Côté envoi, une ligne par téléphone.
- **Notification de fin** : « Réception terminée », « Envoi terminé » (pour chaque téléphone, puis un récapitulatif), ou « Transfert interrompu / annulé ».
- **Jusqu'à 10 téléphones en même temps** sur le même code. Les connexions sont réparties selon le nombre de personnes (4 par gros fichier pour 1–2 personnes, moins au-delà) pour que le Wi-Fi soit partagé équitablement au lieu de s'étouffer. Le 11ᵉ reçoit un message clair et peut réessayer dès qu'une place se libère.

### Historique et annulation

- Onglet **Historique** : tous les envois et réceptions (avec qui, quand, quels fichiers, taille, durée, statut), filtrables *Tout / Envoyés / Reçus*. Touche une ligne pour voir le détail et rouvrir les fichiers encore présents. L'historique reste sur le téléphone ; l'effacer ne supprime aucun fichier.
- **Annuler une réception** : bouton « Annuler la réception » (ou retour arrière), avec confirmation. Les fichiers déjà reçus en entier sont gardés, les morceaux incomplets supprimés, et l'expéditeur voit « Annulé par … ».
- **Annuler un envoi** : sur l'écran d'envoi, « Annuler l'envoi » sous chaque téléphone connecté. Le destinataire est prévenu immédiatement.

## Lecteurs intégrés : tout s'ouvre dans l'app

N'importe quel fichier du téléphone s'ouvre dans Share it, même sans l'avoir reçu :
- bouton **Ouvrir un fichier** sur l'accueil et dans « Fichiers » ;
- depuis toute autre application : **Ouvrir avec → Share it** (gestionnaire de fichiers, messagerie, navigateur…).

Chaque type de fichier a son propre lecteur, sans autre application. Si l'extension manque ou ment, le type est **reconnu d'après le contenu** du fichier.

| Type | Extensions (exemples) | Lecteur |
| :-- | :-- | :-- |
| Image | jpg, png, gif, webp, heic, avif, bmp, svg | Zoom jusqu'à ×10, SVG vectoriel |
| Vidéo | mp4, mkv, mov, webm, 3gp, avi | Plein écran, vitesse ×0,5 à ×2, boucle, sous-titres .srt/.vtt automatiques |
| Audio | mp3, m4a, ogg, opus, flac, wav, aac, amr | Lecteur avec vitesse et boucle |
| PDF | pdf | Moteur PDF d'Android : pages à la demande, « aller à la page », zoom haute définition |
| Word / Writer | docx, odt, doc, rtf, pages | Titres, gras, italique, listes, tableaux, images ; taille du texte réglable |
| Excel / Calc | xlsx, ods, csv, tsv, xls, numbers | Tableur : feuilles, lignes et colonnes numérotées, milliers de lignes |
| PowerPoint / Impress | pptx, odp, ppt, key | Diapositives : titres, textes, tableaux, images |
| Livres | epub, mobi, azw3, fb2 | Liseuse : table des matières, chapitres, position mémorisée |
| Texte / code | txt, md, html, json, xml, py, js, dart… | Markdown et HTML mis en forme (ou source), JSON indenté, numéros de ligne, recherche |
| Sous-titres | srt, vtt | Liste des répliques minutées |
| Contacts | vcf | Fiches (téléphones, e-mails, adresse, anniversaire) |
| Agenda | ics | Évènements datés, lieu, description |
| E-mail | eml | En-têtes, message, pièces jointes ouvertes dans l'app |
| Archives | zip, tar, gz, bz2, xz, zst, xapk, apks, ipa | Contenu, recherche, ouverture d'un élément, « Tout extraire », zip protégé par mot de passe |
| Application | apk | Fiche : icône, version, version déjà installée, Android requis, accès sensibles, installation |
| Police | ttf, otf | Aperçu avec texte d'essai |
| Tout le reste | … | Lecteur hexadécimal (n'importe quelle taille) |

Partout : partager, informations, contenu brut, « Ouvrir avec… » en dernier recours.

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

> Notifications (Android 13+) : demandées au début d'un transfert, pour suivre l'avancement hors de l'app. Un refus ne bloque rien.

| Autorisation | Pourquoi |
| :-- | :-- |
| Appareils Wi-Fi à proximité (13+) / localisation (8–12) | Créer le point d'accès ou le réseau Wi-Fi Direct 5 GHz |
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
