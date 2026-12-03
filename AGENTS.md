# Consignes pour les assistants IA (Codex, ChatGPT, Claude…)

Ce dépôt contient l'application **Local Agent LAM** (iPhone + Apple Watch). Le propriétaire parle français et veut des explications simples.

## Publier une version : tout est automatique, sans navigateur

| Demande du propriétaire | Ce que fait l'assistant |
|---|---|
| « Fais ces modifications » | Modifier le code sur une branche, vérifier, puis fusionner dans `main` quand il le demande. |
| « Envoie sur TestFlight » | Un changement dans `SarahIA/**` sur `main` lance tout seul la compilation (GitHub, ou Codemagic si aucun Mac GitHub n'est libre en 15 min) et l'envoi sur TestFlight. Pour relancer à la main : `gh workflow run codemagic-ios.yml --ref main`. |
| « Publie pour tout le monde » / « Mets-la sur l'App Store » | `gh workflow run publish-app-store.yml -f version=X.Y.Z -f build=NNNN -f whats_new="…" -f confirm=PUBLIER` |

### Ce qui est déjà réglé automatiquement
- **Chiffrement (export)** : `Info.plist` contient `ITSAppUsesNonExemptEncryption = false` ; l'app n'utilise que le chiffrement fourni par Apple (HTTPS, trousseau, SHA-256 de CryptoKit). Le script de publication le déclare aussi si Apple pose encore la question.
- **Testeurs internes** : le groupe TestFlight « Yoel » reçoit automatiquement chaque nouveau build.
- **Publication** : la version passe en « publication automatique après validation » ; Apple la vérifie toujours, puis elle sort seule sur l'App Store.

### Règles
- Toujours lancer d'abord **sans** `confirm=PUBLIER` (essai complet sans rien soumettre), lire le résultat, puis relancer avec `confirm=PUBLIER`.
- Ne jamais changer la déclaration de chiffrement si du chiffrement maison (non Apple) est ajouté : prévenir le propriétaire.
- Ne jamais afficher ni copier les secrets (clés Apple). Ne jamais publier sur `main` du code qui ne compile pas.
- Les textes publics (App Store, site) ne doivent promettre que ce qui marche réellement.
