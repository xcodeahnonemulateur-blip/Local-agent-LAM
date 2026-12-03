# Consignes pour les assistants IA (Codex, ChatGPT, Claude…)

Ce dépôt contient l'application **Local Agent LAM** (iPhone + Apple Watch). Le propriétaire parle français et veut des explications simples.

## Tout est automatique, sans navigateur

| Demande du propriétaire | Ce que fait l'assistant |
|---|---|
| « Fais cette modification » | Modifier le code, vérifier qu'il compile, puis l'envoyer sur `main`. |
| « Envoie sur TestFlight » | Un changement dans `SarahIA/**` sur `main` lance tout seul la compilation (GitHub, ou Codemagic si aucun Mac GitHub n'est libre en 15 min) et l'envoi sur TestFlight. Le build arrive **sans question de chiffrement** et s'ajoute **tout seul** au groupe interne « Yoel ». Relance manuelle : `gh workflow run codemagic-ios.yml --ref main`. |
| « Publie pour tout le monde » / « Mets-la sur l'App Store » | 1) Essai : `gh workflow run publish-app-store.yml -f version=X.Y.Z -f build=NNNN -f whats_new="…"` ; 2) si l'essai est vert : même commande avec `-f confirm=PUBLIER`. La version est soumise à Apple et **sort seule** sur l'App Store dès qu'Apple la valide. |
| « Elle est acceptée ? » / « Où en est Apple ? » | `gh workflow run app-store-status.yml` puis lire le récapitulatif (`gh run view <id>`). Il tourne aussi tout seul toutes les heures. Répondre en une phrase simple : en attente, en vérification, acceptée, en ligne, ou refusée (avec la raison). |

### Ce qui est déjà réglé automatiquement
- **Chiffrement (export)** : `SarahIA/SarahIA/Info.plist` contient `ITSAppUsesNonExemptEncryption = false` ; l'app n'utilise que le chiffrement fourni par Apple (HTTPS, trousseau, SHA-256 de CryptoKit). Le script de publication le déclare aussi si Apple pose encore la question.
- **Fiche App Store** : description, captures et informations reprises de la version précédente ; le script remplit le texte « Nouveautés » et rattache le build.
- **Testeurs internes** : le groupe TestFlight « Yoel » reçoit automatiquement chaque nouveau build.
- **Publication** : « publication automatique après validation ». Apple vérifie toujours chaque version (obligatoire, rien ne la contourne).

### Règles
- Toujours faire l'essai avant `confirm=PUBLIER`, et ne publier que si le propriétaire l'a demandé.
- **Chiffrement** : si vous ajoutez un chiffrement maison ou une bibliothèque de chiffrement, mettez à jour `Info.plist` et prévenez le propriétaire avant de publier. Ne changez jamais cette déclaration sans raison.
- **Bureau 3D des agents** (`Views/BureauOvaleView.swift`) : si vous renommez, ajoutez ou retirez un agent, mettez à jour `Models/AgentType.swift` et ce fichier ensemble.
- Ne jamais afficher ni copier les secrets (clés Apple). Ne jamais publier sur `main` du code qui ne compile pas.
- Si Apple refuse ou si un automatisme échoue : lire le message, corriger, relancer, et expliquer au propriétaire en une phrase.
- Les textes publics (App Store, site) ne doivent promettre que ce qui marche réellement.
