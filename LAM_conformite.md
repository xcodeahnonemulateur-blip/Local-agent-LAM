# Local Agent LLM — Registre de conformité avant publication
Date : 2 décembre 2026. Périmètre : iPhone, Apple Watch, Sarah Engine, Piano Live. Distribution gratuite, possibilité de vente ultérieure.
Référence audit : aa864e120cabaeec303ec327c82b2ec5dd762245.

**Bêta interne TestFlight autorisée par le propriétaire pour ses essais.** La soumission publique App Store reste bloquée : audit incomplet, aucune certification juridique.

| Contrôle | État | Preuve nécessaire |
|---|---|---|
| Distribution gratuite | Exigence confirmée | App Store Connect |
| Dépendances | Non validé | Inventaire exhaustif, versions, licences |
| Whisper, Qwen et autres modèles | Non validé | Provenance, licence des poids, redistribution, SHA-256, notices |
| Sarah Engine | Non validé | Manifeste authentifié, taille, consentement, intégrité, ressources non exécutables |
| Piano Live | Non validé | Tests MIDI, zoom, accessibilité, montre, extraction mélodique |
| Audio et partitions | Non validé | Droits du code, poids et contenus importés |
| Images et logos | Non validé | Licences, attributions, marques |
| Confidentialité | Non validé | Cartographie des flux, finalités, bases légales, conservation, destinataires, droits, contact |
| Permissions | Non validé | Micro, photo, Bluetooth, localisation, capture écran |
| Alertes Israël | Non validé | Droits API, fiabilité, limites, complément aux alertes officielles |
| Chiffrement/export | Non validé | Classification applicable et justificatifs |
| Éditeur | Non validé | Identité, titularité, capacité légale |
| App Store | Non validé | Métadonnées, accès revue, politique publiée, tests physiques |

## Architecture exigée
Local Agent LLM est le seul nom du produit ; Sarah Engine désigne uniquement son moteur. Aucun serveur propriétaire d'inférence, aucun compte obligatoire, aucune télémétrie publicitaire. Les conversations, traductions, fichiers, notes MIDI et traitements de vision doivent rester sur les appareils. Désactiver tout endpoint d'inférence distant et faire échouer localement les fonctions indisponibles, sans envoi silencieux. Ces exigences sont des objectifs à vérifier, non des affirmations sur le binaire actuel.

## Règles de publication
Bloquer les composants sans preuve de licence ; privilégier MIT, BSD, Apache-2.0 et conserver les notices. Vérifier séparément les poids. Ne pas télécharger de code modifiant les fonctions hors exceptions Apple. Déclarer taille et fonctionnalités des ressources. Aucun catalogue musical protégé sans droits ; les accords ne suffisent pas à reconstruire la mélodie. Inventorier l'IPA et son extension Watch et rattacher les preuves au commit/build. La bêta TestFlight interne sert aux essais du propriétaire et ne vaut pas validation de conformité. Ne pas soumettre en App Store public tant que les preuves et essais ne sont pas réunis.

Voir PRIVACY.md pour le projet de politique et les exigences RGPD. Le README historique mentionne des endpoints distants optionnels et des services de cartes et traduction : leur suppression ou leur comportement réel doit être contrôlé avant toute déclaration définitive.
Sources : https://developer.apple.com/app-store/review/guidelines/ ; https://www.cnil.fr/fr/applications-mobiles-les-recommandations-de-la-cnil
Limites : aucun inventaire exhaustif, test physique ou examen IPA réalisé.

