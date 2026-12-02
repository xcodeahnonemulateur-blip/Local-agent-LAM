// Données de l'équipe Saraya : agents, logos, pièces et chemins.

export const LOGO = {
  saraya: `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><defs><linearGradient id="sg" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#ff7ab6"/><stop offset="1" stop-color="#b04dff"/></linearGradient></defs><rect x="2" y="2" width="60" height="60" rx="18" fill="url(#sg)"/><path d="M42 19c-3-3-7-4-11-4-6 0-10 3-10 8 0 11 22 7 22 18 0 5-5 8-11 8-5 0-9-2-12-5" fill="none" stroke="#fff" stroke-width="6" stroke-linecap="round"/><path d="M48 8l1.6 3.6L53 13l-3.4 1.4L48 18l-1.6-3.6L43 13l3.4-1.4z" fill="#fff"/></svg>`,
  sarah:  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M3.5 17.5V8l4.8 4.3L12 5.5l3.7 6.8L20.5 8v9.5z" fill="#fff"/><rect x="3.5" y="18.6" width="17" height="2.2" rx="1" fill="#fff"/></svg>`,
  nathan: `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><rect x="3" y="5" width="18" height="14" rx="4" fill="none" stroke="#fff" stroke-width="2.2"/><path d="M10 9l5 3-5 3z" fill="#fff"/></svg>`,
  raphael:`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#fff" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M8 7l-5 5 5 5M16 7l5 5-5 5M13.5 5l-3 14"/></svg>`,
  tom:    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#fff" stroke-width="2"><circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c3 3 3 14 0 17M12 3.5c-3 3-3 14 0 17"/></svg>`,
  yohan:  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M2.5 4.5h11v8h-6l-3.5 3v-3H2.5z" fill="#fff"/><path d="M10.5 10.5h11v8h-1.5v3l-3.5-3h-6z" fill="none" stroke="#fff" stroke-width="1.8"/><text x="8" y="11" font-size="7" font-weight="900" text-anchor="middle" fill="#222" font-family="Arial">A</text><text x="16" y="17.2" font-size="7" font-weight="900" text-anchor="middle" fill="#fff" font-family="Arial">א</text></svg>`,
  ethel:  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M12 3a9 9 0 1 0 0 18c1.4 0 2-1 1.6-2.1-.5-1.3.3-2.4 1.7-2.4H18a3 3 0 0 0 3-3C21 7 17 3 12 3z" fill="#fff"/><circle cx="7.5" cy="11" r="1.6" fill="#ef4444"/><circle cx="10" cy="7" r="1.6" fill="#3b6cf6"/><circle cx="14.5" cy="7" r="1.6" fill="#ef4444"/><circle cx="17" cy="11" r="1.6" fill="#3b6cf6"/></svg>`,
};

// side : -1 = aile gauche, +1 = aile droite. dz : de quel côté du bureau l'agent passe.
export const AGENTS = [
  { id: "sarah",   name: "Sarah",   role: "Patronne · administratrice", job: "organiser et répartir le travail",
    c: "#ff5fa2", head: "#ff5fa2", glow: "#ffe0ef", boss: true, home: { x: 0, z: -2.35 }, face: 0 },
  { id: "yohan",   name: "Yohan",   role: "Traduction FR ⇄ HE", job: "la traduction", tool: "Traduction",
    c: "#f59e0b", head: "#f59e0b", glow: "#fff3d0", room: "trad", side: -1, home: { x: -11.1, z: -5.5 }, dz: 1.2 },
  { id: "raphael", name: "Raphaël", role: "Développeur · code", job: "le code", tool: "Atelier code",
    c: "#38a8f5", head: "#38a8f5", glow: "#d3f3ff", room: "dev", side: 1, home: { x: 11.1, z: -5.5 }, dz: 1.2 },
  { id: "tom",     name: "Tom",     role: "Recherche · actualités", job: "la recherche", tool: "Recherche",
    c: "#10b981", head: "#10b981", glow: "#d0ffec", room: "rech", side: 1, home: { x: 11.1, z: 5.75 }, dz: -1.2 },
  { id: "nathan",  name: "Nathan",  role: "Messages · réseaux sociaux", job: "les messages et les réseaux", tool: "Messages",
    c: "#8b5cf6", head: "#8b5cf6", glow: "#e6dcff", room: "studio", side: -1, home: { x: -11.1, z: 4.55 }, dz: -1.2 },
  { id: "ethel",   name: "Ethel",   role: "Création · design", job: "le design", tool: "Studio design",
    c: "#3b6cf6", head: "#ef4444", glow: "#ffe2e2", room: "studio", side: -1, home: { x: -11.1, z: 6.95 }, dz: 1.2 },
];
export const byId = Object.fromEntries(AGENTS.map(a => [a.id, a]));

// Les 4 bureaux autour du bureau ovale de Sarah
export const ROOMS = [
  { id: "trad",   name: "Traduction",    cx: -9.5, cz: -5.5,  w: 7, d: 5.5, side: -1, floor: "#d9b98f", accent: "#f59e0b" },
  { id: "dev",    name: "Développement", cx:  9.5, cz: -5.5,  w: 7, d: 5.5, side:  1, floor: "#c9d3dc", accent: "#38a8f5" },
  { id: "rech",   name: "Recherche",     cx:  9.5, cz:  5.75, w: 7, d: 5.5, side:  1, floor: "#d6c4a6", accent: "#10b981" },
  { id: "studio", name: "Studio création", cx: -9.5, cz: 5.75, w: 7, d: 5.5, side: -1, floor: "#e3d2c7", accent: "#8b5cf6" },
];

export const OVAL = { rx: 4.4, rz: 3.4, deskZ: -1.45 };

// Place d'un visiteur devant le bureau de Sarah, et places de réunion
export const VISIT = { "-1": { x: -0.95, z: -0.1 }, "1": { x: 0.95, z: -0.1 } };
export const MEET = {
  yohan:   { x: -1.85, z: -0.7 },
  nathan:  { x: -1.15, z: 0.3 },
  ethel:   { x: 0,     z: 0.7 },
  tom:     { x: 1.15,  z: 0.3 },
  raphael: { x: 1.85,  z: -0.7 },
};

// Chemin du bureau d'un agent jusqu'à l'intérieur du bureau ovale
export function pathToOval(a) {
  const room = ROOMS.find(r => r.id === a.room);
  const s = a.side, inner = s * (Math.abs(room.cx) - room.w / 2); // mur côté couloir
  return [
    { x: a.home.x, z: a.home.z + a.dz },
    { x: inner + s * 1.2, z: a.home.z + a.dz },
    { x: inner + s * 0.9, z: room.cz },
    { x: inner - s * 0.9, z: room.cz },   // dans le couloir
    { x: s * 5.2, z: 0 },                 // devant la porte du bureau ovale
    { x: s * 3.5, z: 0 },                 // juste à l'intérieur
  ];
}

// Petit dictionnaire hors ligne pour l'outil de traduction (exemples courants)
export const PHRASES = [
  ["bonjour", "שלום"], ["salut", "היי"], ["bonsoir", "ערב טוב"], ["bonne nuit", "לילה טוב"],
  ["merci", "תודה"], ["merci beaucoup", "תודה רבה"], ["s'il te plaît", "בבקשה"], ["s'il vous plaît", "בבקשה"],
  ["oui", "כן"], ["non", "לא"], ["au revoir", "להתראות"], ["comment ça va", "מה שלומך"], ["ça va", "בסדר"],
  ["je t'aime", "אני אוהב אותך"], ["bienvenue", "ברוכים הבאים"], ["pardon", "סליחה"], ["excuse-moi", "סליחה"],
  ["bon appétit", "בתיאבון"], ["félicitations", "מזל טוב"], ["bonne chance", "בהצלחה"], ["shabbat shalom", "שבת שלום"],
  ["bonne semaine", "שבוע טוב"], ["famille", "משפחה"], ["maison", "בית"], ["eau", "מים"], ["pain", "לחם"],
  ["ami", "חבר"], ["amie", "חברה"], ["travail", "עבודה"], ["école", "בית ספר"], ["aujourd'hui", "היום"],
  ["demain", "מחר"], ["hier", "אתמול"], ["où", "איפה"], ["quoi", "מה"], ["pourquoi", "למה"], ["combien", "כמה"],
  ["je", "אני"], ["tu", "אתה"], ["nous", "אנחנו"], ["bien", "טוב"], ["très", "מאוד"], ["beau", "יפה"],
  ["grand", "גדול"], ["petit", "קטן"], ["paix", "שלום"], ["vie", "חיים"], ["amour", "אהבה"], ["temps", "זמן"],
  ["argent", "כסף"], ["voiture", "מכונית"], ["téléphone", "טלפון"], ["ordinateur", "מחשב"], ["café", "קפה"],
  ["mère", "אמא"], ["père", "אבא"], ["enfant", "ילד"], ["frère", "אח"], ["sœur", "אחות"], ["israël", "ישראל"],
  ["france", "צרפת"], ["jérusalem", "ירושלים"], ["paris", "פריז"], ["un", "אחת"], ["deux", "שתיים"], ["trois", "שלוש"],
];
