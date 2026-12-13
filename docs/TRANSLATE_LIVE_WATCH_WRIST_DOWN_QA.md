# Translate Live : essai Apple Watch (écran éteint)

Le mode d’arrière-plan audio de la montre est déclaré par la cible `SarahiaWatch`. Le micro Watch est activé durant la gestuelle de départ (LIVE, app au premier plan), par l’API audio de watchOS. La luminosité, la veille et le réveil de l’écran restent gérés par watchOS. Aucune session de sport, écran maintenu ou audio silencieux n’est utilisé.

1. Jumeler l’iPhone et l’Apple Watch. Installer LAM sur les deux appareils, préparer les packs hébreu/français, puis ouvrir Translate Live sur la montre et toucher LIVE. Attendre **Audio reçu par l’iPhone**.
2. Sur Apple Watch SE (pas d’Always On), baisser le poignet et vérifier que l’écran est réellement noir pendant au moins 30 secondes. Dire trois phrases distinctes à portée de la montre. Laisser l’iPhone visible mais à distance du locuteur. Les trois phrases doivent arriver pendant que l’écran de la montre est noir, pas seulement au réveil.
3. Refaire en verrouillant aussi l’iPhone et en observant les sous-titres ou la lecture dans les écouteurs. Distinguer une suspension du traitement iPhone d’un arrêt du micro Watch. Si l’iPhone ne peut plus recevoir, l’interface doit le dire sans arrêter le micro ni le remplacer par le micro iPhone.
4. Durant une session active, couper puis rétablir brièvement la liaison Watch–iPhone. Vérifier la reprise automatique des phrases suivantes, sans double traduction d’un lot dont la livraison n’était pas confirmée. Ne pas s’attendre à récupérer plus que la fenêtre de 15 secondes en mémoire, ni à conserver le lot dont l’accusé a expiré.
5. Avec les deux écrans allumés, provoquer une interruption audio par un appel ou Siri. La reprise n’est permise que si le système l’autorise. Toucher **STOP** durant une reconnexion, puis baisser/relever le poignet : le micro ne doit pas redémarrer sans autre demande.

Vérifier au moins une montre physique avec et sans économie d’énergie. Le simulateur ou les tests de source ne prouvent ni la capture écran éteint ni une traduction de bout en bout sans interruption.
