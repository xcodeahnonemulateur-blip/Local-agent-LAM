# Local Agent LLM — Contrôles de publication

Publication bloquée jusqu'à preuve de conformité. Gratuit, sans publicité, moteur Sarah Engine.

- [x] Nom iPhone CFBundleDisplayName et CFBundleName : Local Agent LLM (Info.plist).
- [x] Manifeste de confidentialité iPhone présent dans les sources (contenu et inclusion finale à auditer).
- [x] Suppression des exceptions ATS globales et WebKit ; réseau local conservé pour compatibilité, à justifier et tester.
- [ ] Tester HTTPS, cartes, téléchargement, WebKit et réseau local après modification ATS.
- [ ] Inventorier tous les flux et SDK, vérifier reconnaissance vocale strictement locale, absence de télémétrie et d'inférence distante, sauvegardes et suppression.
- [ ] Vérifier manifeste iPhone/Watch et raisons API dans archive finale ; vérifier manifestes SDK et signatures requises.
- [ ] Figer dépendances CocoaPods et inventorier licences transitives (Podfile.lock non trouvé dans le dépôt au chemin SarahIA/Podfile.lock).
- [ ] Vérifier chaque poids du catalogue, provenance, SHA256, licence et redistribution commerciale.
- [ ] Compléter identité/contact éditeur, bases légales, conservation, destinataires et transferts ; publier politique et renseigner App Store Connect selon preuves.
- [ ] Vérifier droits musique, images, API alertes et chiffrement/export.
- [ ] Tester Piano Live MIDI, mélodie main droite, paysage, zoom, accessibilité et synchronisation Watch ; vérifier limites iPhone 7 (cible actuelle iOS 16.2).
- [ ] Vérifier stabilité sur appareils physiques et archive signée ; confirmer numéro de build et déclarations Apple.
- TestFlight interne est autorisé par le propriétaire pour les essais de l'application ; cette bêta ne lève aucun contrôle de conformité.
- [ ] Terminer les contrôles ci-dessus avant toute soumission publique App Store.

Références : https://developer.apple.com/app-store/review/guidelines/ ; https://developer.apple.com/documentation/bundleresources/privacy_manifest_files ; https://www.cnil.fr/fr/applications-mobiles-les-recommandations-de-la-cnil

