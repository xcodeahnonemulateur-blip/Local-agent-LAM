# LAM : une bêta, un fournisseur

Utiliser le workflow **LAM vers TestFlight (un seul fournisseur)** sur la révision à distribuer après installation du workflow sur la branche par défaut. GitHub en priorité : indiquer le prochain numéro de build (supérieur au dernier numéro traité dans App Store Connect). Un seul Mac compile, signe puis téléverse. Sur un dépôt privé, l’IPA signé est aussi conservé comme artefact pendant sept jours. Aucun changement de groupe de testeurs ni soumission App Store.

Utiliser **Codemagic** seulement si la facturation GitHub Actions indique le quota de minutes épuisé et qu’aucune compilation ou livraison de cette révision n’est en cours ou n’a réussi. Une file d’attente ou une erreur Swift ne justifient pas un basculement. Si GitHub bloque aussi le petit job de déclenchement Linux, lancer uniquement la même révision depuis le projet Codemagic déjà configuré, après avoir contrôlé l’absence de livraison. Ne jamais lancer les deux pour une version.

Ne pas publier de secrets : conserver uniquement les secrets existants dans GitHub et les profils autorisés. Le cache ne contient que les dépendances, pas les profils, les certificats, les clés ou l’IPA. Si Apple a reçu une build mais ne l’affiche pas encore, attendre son traitement au lieu de recommencer.
