# Local Agent LLM

> Nom officiel : Local Agent LLM. Moteur : Sarah Engine. Distribution gratuite, architecture locale exigée. Les possibilités d'inférence distante décrites historiquement ci-dessous ne sont pas autorisées dans la version cible et doivent être retirées du code avant publication. Voir [conformité](LAM_conformite.md) et [projet de politique de confidentialité](PRIVACY.md).


> **Spécifications prioritaires (19/11/2026) :** [Cahier des charges Local Agent LLM](CAHIER_DES_CHARGES_SARAHIA.md) · [Prompt à confier à Codex](PROMPT_CODEX_SARAHIA.md). Elles remplacent notamment l'ancienne obligation d'une IPA lourde contenant les poids des modèles. La nouvelle distribution prévoit une IPA légère et un téléchargement des modèles via Sarah Engine après installation. L'écran Traduction Live paysage attend validation de la maquette.\n\n
Local Agent LLM est une application iOS centrée sur **Sarah Engine**, son moteur principal. Local Agent LLM route les demandes vers les agents et moteurs adaptés, tout en indiquant clairement ce qui s’exécute localement et ce qui nécessite un runtime réseau configuré.

## 👥 Les agents

| Agent | Rôle principal |
| --- | --- |
| **Orchestrateur LAM** | Orchestration générale, conversation et coordination des modèles |
| 💻 **Raphaël** | Développement web, SwiftUI, scripts, automatisations et atelier de code |
| 🌍 **Tom** | Recherche, histoire et explications documentées |
| 🇮🇱 **Yohan** | Traduction français ↔ hébreu |
| 🤖 **Nathan** | Réseaux sociaux et contenus |
| ✨ **Ethel** | Création et design |

## 🧠 Sarah Engine

Sarah Engine pilote les familles de modèles de texte, code, vision, image, vidéo, musique, traduction et recherche. Les fonctions locales utilisent les capacités disponibles sur l’iPhone. Lorsqu’un moteur externe ou auto-hébergé est nécessaire, l’application doit l’indiquer au lieu de présenter le traitement comme local.

Le pipeline vocal s’appuie sur les frameworks audio Apple, la reconnaissance vocale et la synthèse `AVSpeechSynthesizer`. Les agents peuvent recevoir des profils vocaux Apple distincts selon les voix installées sur l’appareil.

## 💻 Raphaël · développement agentique

Le développement web utilise deux rôles complémentaires :

- **Qwen3-Coder-Next · Architecte** comprend la demande en langage naturel, le contexte du projet, les contraintes et prépare le plan de modification.
- **Qwen3-Coder-30B-A3B-Instruct · Code Worker** écrit, refactorise et corrige le code à partir du plan.

Ces modèles sont référencés sous licence Apache-2.0. Leurs gros poids ne sont pas embarqués dans l’IPA. Dans **Réglages > Sarah Engine**, un endpoint OpenAI-compatible auto-hébergé peut être configuré pour les utiliser. Sans endpoint disponible, Raphaël utilise le générateur local de secours et l’indique explicitement.

### Projet persistant et corrections successives

Raphaël conserve le projet web courant dans `Documents/VAI_Workspace/index.html` ainsi qu’un état de révision. Une consigne suivante telle que « corrige ce bouton », « change ce texte », « ajoute une section » ou « rends-le plus Apple » repart donc du projet existant plutôt que d’ouvrir un projet indépendant.

### Test intégré

Après la génération, Local Agent LLM effectue un audit HTML puis charge le résultat dans un `WKWebView` de test. Le contrôle vérifie notamment :

- le chargement du DOM ;
- les erreurs JavaScript interceptées ;
- le débordement horizontal sur une largeur mobile ;
- les images cassées ;
- la structure HTML et le viewport responsive.

Si le runtime de code est connecté et que le test échoue, le Code Worker peut recevoir le rapport d’erreur, corriger le document et le faire tester une seconde fois.

## 🎙️ Dictée et lecture

La dictée de la barre de saisie possède un état dédié avec niveau micro réel, arrêt vers le champ de saisie et envoi explicite. Les réponses de l’assistant disposent également d’une action de lecture à voix haute.

## 🌐 Rendu web

L’interface utilise un seul rendu web responsive adapté à la largeur du téléphone. L’ancien choix entre plusieurs simulateurs visuels n’est plus utilisé.

## 🔒 Principe de transparence

Local Agent LLM ne doit pas annoncer qu’un moteur lourd fonctionne directement sur l’iPhone si ce runtime n’est pas réellement présent. Les modèles externes restent optionnels et le comportement de secours local reste disponible quand ils ne sont pas configurés.

## IPA officielle unique

La release canonique est [Local Agent LLM version complète](https://github.com/xcodeahnonemulateur-blip/Local-agent-LAM/releases/tag/sarah-ia-latest-fix). Le build principal doit intégrer Whisper base multilingue et Qwen3 1.7B Q4_K_M GGUF (modèle local embarqué). Il refuse désormais d'écraser la release avec une IPA de moins de 1 Go. Le build de récupération ne publie pas de nouvelle release.

Les recherches de lieux utilisent MapKit pour afficher une petite fiche dans le chat, son agrandissement plein écran et les boutons Plans, Google Maps et Waze.

La traduction vocale en direct utilise Whisper/Apple pour transcrire et Google ML Kit ou la traduction iOS pour traduire. Les packs ML Kit sont à télécharger une première fois en ligne, puis sont utilisables hors ligne. Une traduction manquante ne doit plus être annoncée comme réussie. La fluidité et l'écho haut-parleur/micro doivent être testés sur iPhone.

Le nettoyage des anciennes releases s'exécute après la publication réussie de la version complète, jamais après une compilation incomplète. Les commits restent préservés.


### Demandes de lieux et d'adresses

La version principale reconnaît « Donne-moi l'adresse de la Tour Eiffel », « Montre-moi sur la carte la gare de Lyon », « 12 rue de Rivoli, Paris » et « Où se trouve le Louvre ? ». La recherche MapKit renvoie une fiche intégrée contenant le lieu, l'adresse et une carte compacte. Un toucher ouvre la carte en plein écran, avec des boutons vers Plans, Google Maps et Waze. Le résultat est issu d'Apple Plans, non d'une coordonnée inventée.


Le paquet complet contient aussi le modèle Qwen3 0.6B Q4_K_M de secours, afin de proposer une inférence locale adaptée à un budget mémoire plus réduit sans télécharger ce modèle après installation. Le téléchargement et les sommes de contrôle SHA-256 des deux poids GGUF sont vérifiés dans la compilation. Les très gros modèles de code restent optionnels sur serveur, comme expliqué dans le README.
