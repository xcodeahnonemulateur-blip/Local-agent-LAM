# Studio vidéo local — HE → FR

Parcours iOS 16+ : Réglages → Skills → Studio vidéo, ou « ouvre le studio vidéo » dans le chat. Le fichier d’origine n’est pas modifié ; le résultat est un MP4 séparé. Vidéos locales jusqu’à trois minutes.

- Automatique : sous-titres incrustés dans le tiers inférieur quand Vision annonce l’hébreu sur l’appareil ; sinon Whisper multilingue déjà installé. Le mode audio est également sélectionnable.
- Fichier SRT UTF-8 : fournit des temps plus précis et évite la reconnaissance. Les sous-titres non visibles sans un lecteur externe ne sont pas extraits automatiquement de toutes les pistes conteneur.
- Packs HE/FR et voix française : installer les langues une première fois en ligne. L’analyse désactive le téléchargement automatique, ne fait pas appel à une API de transcription, et ne lit pas la source hébraïque comme si elle était traduite. La voix utilise le synthétiseur système Apple, sans coût par génération ; ce n’est pas un moteur open source.
- L’utilisateur peut corriger chaque segment, régler la part du son original pendant le français, puis écouter et partager. Si le français ne rentre pas dans son passage, le Studio demande de le raccourcir plutôt que de couper les mots.

## Contrôles sur iPhone avant TestFlight

1. Installer les langues et une voix française ; couper Wi-Fi et données. Lancer l'app, l'action Studio vidéo, puis importer depuis « Sur mon iPhone ».
2. Tester un clip vertical HE stéréo, sans sous-titres ; vérifier que la transcription audio fournit deux phrases différentes (par ex. « אני הולך ברגל » et « אני נוסע במכונית ») puis contrôler le français.
3. Rejouer avec un SRT et des temps connus. Tester aussi le mode sous-titres visuels ou vérifier le blocage explicite sur un appareil où Vision ne prend pas l’hébreu.
4. Exporter à 19 puis 0 %. Lire le MP4 : image et orientation conservées ; voix française centrée sur ses passages ; son original réduit pendant la voix et normal entre les passages ; aucun fichier réseau requis.
5. Avec packs absents, vérifier l’indication et la correction manuelle, sans réponse inventée. Vérifier l’annulation de l’analyse et de l’export puis réimporter un autre clip.
