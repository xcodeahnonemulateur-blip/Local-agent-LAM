# Invitations et billets Apple Wallet (pilote)

iPhone : Apps → Create App → Invitations Wallet. Le brouillon local contient un titre, une date, un lieu facultatif et le lien HTTPS d'une page existante. Il se partage via la feuille système. L'écran peut ouvrir un fichier .pkpass signé, vérifié par PassKit, et demander son ajout à Wallet. Il ne consulte pas les autres cartes de Wallet. Le brouillon n’ouvre ni caisse ni site, et ne crée pas de faux billet.

## Déploiement restant

1. Un organisateur doit configurer un **Pass Type ID** et un certificat de signature correspondant dans le compte Apple associé à LAM. Le signer reçoit le certificat PEM, sa clé privée et l’intermédiaire Apple WWDR correspondant, jamais dans l’app, un dépôt, un navigateur ou les logs. Les certificats de distribution iOS et les clés Apple Pay ne sont pas interchangeables avec ce certificat.
2. Sur un domaine et un serveur HTTPS contrôlés par l’organisateur, créer l’événement avec ses prix et devises côté serveur, puis permettre l’inscription. Ne collecter ni adresse postale ni nom si le billet n’en a pas besoin. Si une adresse de facturation est obligatoire, la traiter dans la caisse hébergée, pas dans le QR ni dans le pass. Aucun compte de paiement ou serveur public n’est configuré par ce pilote.
3. Pour un événement payant, utiliser une caisse hébergée et une notification de paiement **signée** ; vérifier côté serveur l'identifiant de session, événement, prix, devise, compte et état capturé. Un paramètre de redirection ou JSON envoyé par l’invité n’atteste jamais un paiement. Stocker l’émission de manière transactionnelle et idempotente ; attribuer le QR une seule fois.
4. Appeler le signer **seulement avec une émission issue de la base de données du serveur** (voir ci-dessous). Servir le fichier sur le bouton officiel Ajouter à Apple Wallet avec le type application/vnd.apple.pkpass et Cache-Control: private, no-store. Utiliser une URL privée non devinable et révocable, échangée après authentification ou en preuve de possession, qui ne contienne ni nom ni adresse. Aucun secret serveur dans les URL, aucun public listing de billets.
5. Le QR porte un jeton aléatoire opaque (au moins 32 octets aléatoires encodés en base64url, sans identifiant personnel). Le QR n’est pas à usage unique sans serveur de contrôle : valider pour le bon événement, consommer atomiquement à l'entrée, refuser les relectures et révoquer après remboursement ou annulation. Aucun service de contrôle d’entrée ni de mises à jour Wallet n’est déployé. Ne jamais présenter un billet non signé comme prêt à transférer.

Exemple de commande interne, après configuration des variables WALLET_PASS_TYPE_ID, WALLET_TEAM_ID, WALLET_ISSUER, WALLET_CERT_PEM, WALLET_KEY_PEM, WALLET_WWDR_PEM (éventuellement WALLET_KEY_PASSPHRASE dans le stockage de secrets) :

    python3 sign_wallet_pass.py --claims /run/private/issued-ticket.json --icons /srv/wallet/assets --output /run/private/ticket.pkpass

Les claims de confiance contiennent kind (free ou paid), status (registered ou payment_verified, respectivement), event, starts_at (date ISO 8601 avec fuseau), venue (facultatif), serial et qr_token. Le signer refuse d’écraser un billet existant. Les icônes PNG côté serveur mesurent 29, 58 et 87 px carrés (seule l’icône 1× obligatoire pour le signer) ; ne pas créer de marque trompeuse. Cette CLI privée n’est ni un webhook ni une preuve de paiement en elle-même.

Test : `python3 -m unittest -v test_sign_wallet_pass.py` depuis ce dossier. Le certificat de test est généré localement et ne peut pas produire un billet accepté par Wallet. La vérification finale exige un vrai certificat et un essai Safari + Wallet sur iPhone.

Apple : [Identifiants et certificats Wallet](https://developer.apple.com/help/account/capabilities/create-wallet-identifiers-and-certificates), [Format et signature d’un pass](https://developer.apple.com/documentation/walletpasses/building-a-pass), [Distribution du pass](https://developer.apple.com/documentation/WalletPasses/distributing-and-updating-a-pass).
