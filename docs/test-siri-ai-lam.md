# Siri AI : validation interne LAM

Branche expérimentale, sans envoi et sans activation par défaut. Compiler la cible iPhone avec Xcode 27.3 ou ultérieur et ajouter `LAM_SIRI_AI_PREVIEW` aux conditions Swift actives uniquement pour la build interne dédiée (conserver `$(inherited)`). Ne pas définir ce flag sur Watch ni sur la build classique. Le runner qui a compilé Siri classique utilisait Xcode 26.3, insuffisant pour tester le flag.

Sur iPhone compatible (iOS 27.3+, région et langue Siri éligibles), tester une build de développement signée ou TestFlight **interne**. Vérifier Translate Live, Piano Live, Parler à Sarah puis un outil et un agent en français et en anglais, app ouverte puis fermée. Hors app, inclure « Local Agent LLM » ; sans le nom, vérifier uniquement dans le contexte pris en charge par Apple. Garder les raccourcis classiques sur les iPhone et Watch non éligibles. Tester sur une Watch réelle que Translate Live, Piano Live et Sarah ouvrent bien les écrans locaux ; ne pas assimiler ce contrôle au support des outils personnalisés Siri AI.

Tester iPhone verrouillé : l’ouverture doit attendre l’authentification locale. Vérifier qu’aucune action Siri ne donne accès à Staff, ne lit des signalements, ne supprime, n’envoie de contenu ou ne transmet d’historique. Vérifier les permissions de micro habituelles et qu’une ouverture répétée ne duplique pas la session. Pas d’index Spotlight des données privées.

Apple indique que l’ajout d’un outil personnalisé remplace les App Shortcuts dans Siri pendant l’aperçu : valider toutes les routes avant d’envisager l’activation. Les raccourcis restent dans le code. Aucun envoi TestFlight ou App Store effectué par ce changement.
