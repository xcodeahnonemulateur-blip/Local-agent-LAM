# LAM Lite · iPhone 7 (iOS 15)

Prototype natif indépendant de LAM : autre identifiant, pas de cible Watch, pas de substitution à la version publique. Le studio SceneKit simplifié et ses quatre postes fonctionnent sans modèle. Chat texte uniquement : pas de reprise du mode vocal, de Translate Live ou du générateur de sites de l'application complète.

Le téléchargement optionnel du [modèle Qwen2.5 0.5B Q2_K](https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF) fait 415 Mo. L'application vérifie son SHA-256 ; elle n'envoie pas les questions sur le réseau. Modèle Apache-2.0. Le moteur llama.cpp (MIT, b5046 épinglé) utilise le CPU ARM64, 2 threads, un contexte de 256 jetons et au plus 48 nouveaux jetons par réponse. Le modèle est déchargé après chaque question. La qualité, la latence et la mémoire sur A10 ne sont pas encore mesurées.

La compilation GitHub de contrôle est **non signée**. Avant de distribuer une version installable : confirmer la compilation et le binaire minOS 15.0, provisionner séparément com.localagentllm.apple.lite, puis essayer sur un vrai iPhone 7 sous iOS 15. Pour le premier essai, démarrer le studio hors ligne, sélectionner les quatre postes, installer le modèle en Wi-Fi puis lancer une question courte en mode avion. Vérifier mémoire, température, réactivité, et retour au studio. Ne pas modifier le produit LAM iPhone/Watch pour cette variante.
