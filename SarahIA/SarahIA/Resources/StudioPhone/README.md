# iPhone virtuel, Studio LAM

Source : [simulateur de Yoel, c89b41c](https://github.com/200012Yoel/-mulateur-iPhone-/tree/c89b41c09c6cbebee1740e3c522e4f26b4e55e86). Le document original est embarqué localement ; le gestionnaire du geste Accueil n'a pas été modifié. Les données du projet sont des éléments de maquette affichés comme texte ou images, jamais du code exécutable. Les apps internes sont des simulations : aucune permission caméra/micro ni navigation externe n'est donnée au téléphone virtuel. Les fonds locaux reprennent les images Unsplash déjà référencées dans l'original.

Test navigateur : installer Playwright et Chromium, puis exécuter depuis la racine
`LAM_TEST_URL="file://$PWD/SarahIA/SarahIA/Resources/StudioPhone/index.html" node .github/scripts/test_lam_studio_html.cjs`.
La validation sur Chromium ne remplace pas un lancement avec WebKit sur iPhone.
