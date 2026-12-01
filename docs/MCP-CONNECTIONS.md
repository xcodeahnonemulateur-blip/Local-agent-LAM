# Local Agent LLM — Connexions MCP (préversion)

## Accès
Réglages → Connexions MCP, menu du chat → Connexions MCP, ou commande explicite `/mcp` ou `/suno <paroles>` dans le chat.

- Mail / Messages : les contrôleurs natifs d'iOS ouvrent des brouillons ; l'utilisateur approuve lui-même l'envoi. Aucune lecture de boîte Mail ou de SMS.
- Musique : autorisation Apple explicite ; affichage de 40 titres maximum dans la bibliothèque.
- Serveur externe : URL HTTPS de confiance, certificat accepté par iOS, jeton facultatif conservé seulement pendant la session. Le client ne suit pas les redirections et n'envoie pas de données de conversation par défaut.
- MCP Streamable HTTP, handshake version 2025-11-25 (également accepte 2025-06-18 et 2025-03-26 négociées), découverte tools/list, exécution tools/call après confirmation. Réponses JSON ou flux SSE finis uniquement. OAuth automatique, flux persistants et notifications serveur ne sont pas encore implémentés. Gmail utilise maintenant le protocole stateless 2026-07-28. Un serveur peut tourner sur un PC du réseau local si HTTPS et certificat compatibles.
- Résultat : affichage JSON, liens HTTPS explicites, lecture AVPlayer pour extensions audio connues ; l'utilisateur peut copier le résultat dans le chat. Ces données externes sont non vérifiées et exclues de la synchronisation automatique d'historique IA.

## Suno
Écrire/améliorer les paroles dans Sarah, les copier dans Suno ou les passer à un outil MCP autorisé. Aucun endpoint de génération Suno n'est supposé, aucun cookie ou mot de passe n'est collecté. La génération automatique et la récupération des deux versions dépendent d'une API autorisée et de ses outils, y compris les outils de suivi des tâches. Cette préversion ne promet pas la réception automatique en arrière-plan.

## Vérification requise
Compiler le projet sur macOS/Xcode, tester les permissions iOS sur appareil, connecter un serveur de test et vérifier les erreurs HTTP, le consentement, les résultats multi-pistes et les refus. Ne pas publier avant validation. Les alertes Yoan utilisent le son natif, pas des fichiers Higgsfield ni le WAV fabriqué au build.

## Catalogue et Gmail
Le bouton @ Connexions est maintenant dans le tiroir des discussions. Catalogue initial de 28 entrées, comprenant les neuf serveurs Google Workspace documentés par Google, des serveurs distants publics et des fiches de services nécessitant une configuration. Le registre officiel est accessible depuis le catalogue : https://registry.modelcontextprotocol.io/. Aucune installation automatique, aucun compte connecté par défaut.

Gmail : l'adresse officielle est https://gmailmcp.googleapis.com/mcp/v1. Le client découvre les outils puis utilise search_threads (query, pageSize, view THREAD_VIEW_SUMMARY) et get_message (messageId, messageFormat PLAIN_TEXT) pour consulter les messages dans l'application. L'authentification nécessite un jeton OAuth valide avec les permissions nécessaires, un projet Google Cloud et un client marqué comme agent IA. Le parcours OAuth interactif reste à implémenter et les réponses réelles à tester. Les résultats privés restent en mémoire de session, sauf import manuel explicite. Les résultats masqués par Google ne sont pas contournés.

Références : https://developers.google.com/workspace/guides/configure-mcp-servers ; https://developers.google.com/workspace/gmail/api/reference/mcp ; https://docs.github.com/en/copilot/how-tos/copilot-in-your-ide/customize-copilot/extend-copilot-with-tools-and-context/set-up-the-github-mcp-server ; https://linear.app/docs/mcp ; https://docs.slack.dev/ai/slack-mcp-server/ ; https://developers.figma.com/docs/figma-mcp-server/. Figma/Canva peuvent limiter les clients tiers ; les entrées ne garantissent pas l'accès.

## Cartes Gmail dans la conversation
La session Gmail reste active en mémoire après fermeture de Connexions, jusqu'à la déconnexion, au changement de service ou à la fermeture de l'application. Les commandes de lecture en français (« regarde mes derniers mails », « recherche dans mes mails Google AI Studio ») et /gmail <requête Gmail> déclenchent directement search_threads. 20 aperçus maximum par recherche de chat. Les cartes contiennent des données privées conservées en mémoire ; seul un marqueur générique est enregistré dans l'historique. Elles sont effacées lors d'un changement de session. Consulter appelle get_message, Résumer présente un extrait textuel local de 500 caractères (pas de résumé génératif), Répondre appelle reply après rédaction et confirmation, Effacer appelle trash_message après confirmation. Les cartes ne disparaissent qu'après résultat MCP complet sans erreur. Aucune suppression définitive, aucun envoi automatique.

Gmail /mcp/v1 utilise server/discover et les métadonnées 2026-07-28 pour les appels, y compris les validations form elicitation. Les réponses aux demandes Google sont limitées à ALLOW_ONCE et DENY_ONCE si proposées, sans autorisation permanente. Les paramètres et requestState sont conservés à l'identique pour le retry. Si le format n'est pas reconnu, l'action est interrompue ; aucun contournement. Références : https://developers.google.com/workspace/guides/mcp-elicitation ; https://developers.google.com/workspace/gmail/api/reference/mcp/tools_list/reply ; https://developers.google.com/workspace/gmail/api/reference/mcp/tools_list/trash_message.

Tests encore nécessaires sur Xcode/iPhone : OAuth valide du projet Google Cloud, recherche, ouverture, refus et acceptation des validations Google, erreur réseau, corbeille réelle avec message de test, réponse à un destinataire de test et isolation entre comptes. Aucun email réel lu, envoyé ou effacé durant cette modification du code.
