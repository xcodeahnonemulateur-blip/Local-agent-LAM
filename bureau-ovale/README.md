# Bureau ovale Saraya (3D)

Le bureau de Sarah au centre, avec 4 bureaux autour : Traduction (Yohan), Développement (Raphaël), Recherche (Tom) et Studio création (Nathan et Ethel).

## Comment ça marche

- On écrit **toujours à Sarah**, la patronne. Elle choisit le bon agent.
- L'agent se lève, va voir Sarah, dit « d'accord », retourne à son bureau et affiche **son écran d'ordinateur** avec son outil.
- Le **mode 3D** et le **mode Texte** partagent la même discussion. Ce qui est écrit dans le chat fait bouger les agents en 3D.
- 🎤 : parler au lieu d'écrire. 🔊 : les agents répondent à voix haute.
- « réunion » : tout le monde va dans le bureau ovale. « fin » : chacun retourne à son bureau.

## Fichiers

- `index.html` + `app.js` : la page à ouvrir (marche sans internet).
- `src/` : le code. `data.js` (agents, pièces), `scene.js` (bâtiment), `robots.js` (mascottes), `tools.js` (écrans des agents), `main.js` (Sarah et le chat).
- `index-v1.html` : l'ancienne version.

Après une modification dans `src/`, reconstruire `app.js` :

```sh
npm install
npm run build
```

## Brancher le vrai moteur Saraya

```js
SarayaBureau.engine.reply = async (agentId, texte, historique) => "réponse";
SarayaBureau.engine.translate = async (texte, "fr", "he") => "traduction";
SarayaBureau.send("crée-moi un site");
```

Les écrans des agents (`src/tools.js`) sont volontairement simples. Ils peuvent être remplacés par les vraies interfaces de l'application, par exemple l'atelier de code.
