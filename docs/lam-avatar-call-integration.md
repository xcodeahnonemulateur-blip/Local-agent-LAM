# Appel avatar LAM : chat, plein écran et PiP

Référence fonctionnelle : enregistrement d'écran du 27 décembre 2026 fourni par le propriétaire.

## Intégration de cette branche

Le dépôt accessible contient la base TestFlight 1254 (commit 90068fe2c56a928634e6cbe10cdd47ff0d11a265), pas les sources de 1271. Cette branche est donc une proposition isolée : ne pas la fusionner directement dans main ou publier une IPA 1254 à la place de 1271.

À reporter sur la branche réellement utilisée pour 1271 une fois disponible :
- Le bouton Téléphone doit ouvrir `beginAvatarCall()` et non démarrer une deuxième session d'écoute.
- Les trois modes sont des présentations d'une unique session `ChatViewModel`.
- Brancher `LAMAvatarCallArt.image` et le rendu PiP sur le fournisseur d'avatars de 1271 (portrait, version plein pied et animation existante); la base 1254 ne comporte que l'asset SarahAvatar. Les autres agents ont un symbole de repli, pas une nouvelle mascotte.
- Si 1271 a déjà un gestionnaire PiP, conserver un seul contrôleur AVKit et reporter les transitions/conditions de nettoyage au lieu d'en instancier deux.
- Le mode flottant utilise AVPictureInPictureController avec une source d'appel vidéo visible, sans caméra ni couche système privée. Le fond sonore et le micro sont conservés seulement si un appel explicite est en cours et que le PiP réussit.
- La version iOS 15 de l'écran d'accueil utilise son propre moteur vocal allégé. Cette proposition cible l'écran moderne iOS 16.2+ utilisé sur l'iPhone 14.

## Validation réelle sur iPhone (avant TestFlight)

1. Ouvrir un chat, sélectionner un avatar, toucher Téléphone. Vérifier que le micro ne démarre qu'une fois.
2. Vérifier que l'historique du chat reste accessible, que l'avatar est visible et que les boutons sont actionnables.
3. Couper/rétablir le micro. Agrandir et réduire trois fois pendant une réponse : aucune coupure, aucun redémarrage de l'écoute, aucun changement de conversation.
4. Mettre l'avatar en plein écran puis quitter LAM. Vérifier l'apparition de la fenêtre PiP et la réponse vocale. Glisser la fenêtre au bord puis la ramener.
5. Restaurer LAM depuis la fenêtre PiP : même conversation, même avatar, même état muet. Fermer réellement le PiP en arrière-plan : l'orange microphone doit disparaître.
6. Raccrocher pendant une capture et pendant une réponse : capture stoppée, parole stoppée, contrôleur PiP relâché, aucune reprise différée.
7. Si PiP est désactivé/non disponible, continuer dans LAM; en arrière-plan, arrêter le micro après le court délai de transition.
8. Répéter en thème clair/sombre et tester sur iPhone 14 ainsi que les agents installés. Vérifier Translate Live : jamais deux micros simultanés.

La compilation Xcode et la validation physique ne sont pas effectuées dans le conteneur Linux. Ne pas publier sans les vérifier.
