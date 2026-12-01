# Local Agent LLM — Connexions MCP (préversion)

## Accès
Réglages → Connexions MCP, menu du chat → Connexions MCP, ou commande explicite `/mcp` ou `/suno <paroles>` dans le chat.

- Mail / Messages : les contrôleurs natifs d'iOS ouvrent des brouillons ; l'utilisateur approuve lui-même l'envoi. Aucune lecture de boîte Mail ou de SMS.
- Musique : autorisation Apple explicite ; affichage de 40 titres maximum dans la bibliothèque.
- Serveur externe : URL HTTPS de confiance, certificat accepté par iOS, jeton facultatif conservé seulement pendant la session. Le client ne suit pas les redirections et n'envoie pas de données de conversation par défaut.
- MCP Streamable HTTP, handshake version 2025-11-25 (également accepte 2025-06-18 et 2025-03-26 négociées), découverte tools/list, exécution tools/call après confirmation. Réponses JSON ou flux SSE finis uniquement. OAuth automatique, protocole 2026-07-28, flux persistants, notifications serveur et automatisation du LLM ne sont pas encore implémentés. Un serveur peut tourner sur un PC du réseau local si HTTPS et certificat compatibles.
- Résultat : affichage JSON, liens HTTPS explicites, lecture AVPlayer pour extensions audio connues ; l'utilisateur peut copier le résultat dans le chat. Ces données externes sont non vérifiées et exclues de la synchronisation automatique d'historique IA.

## Suno
Écrire/améliorer les paroles dans Sarah, les copier dans Suno ou les passer à un outil MCP autorisé. Aucun endpoint de génération Suno n'est supposé, aucun cookie ou mot de passe n'est collecté. La génération automatique et la récupération des deux versions dépendent d'une API autorisée et de ses outils, y compris les outils de suivi des tâches. Cette préversion ne promet pas la réception automatique en arrière-plan.

## Vérification requise
Compiler le projet sur macOS/Xcode, tester les permissions iOS sur appareil, connecter un serveur de test et vérifier les erreurs HTTP, le consentement, les résultats multi-pistes et les refus. Ne pas publier avant validation. Les alertes Yoan utilisent le son natif, pas des fichiers Higgsfield ni le WAV fabriqué au build.
