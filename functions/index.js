const { onCall, HttpsError } = require("firebase-functions/v2/https");
const admin = require("firebase-admin");

admin.initializeApp();
const db = admin.firestore();

const EXP_PER_LEVEL = 300;

// Определения событий (как в клиенте EventService).
const EVENT_DEFS = {
  weekend_exp: { exp: 2, gold: 1 },
  gold_hour: { exp: 1, gold: 2 },
  easter: { exp: 2, gold: 2 },
  halloween: { exp: 2, gold: 2 },
  newyear: { exp: 2, gold: 2 },
};

function clampInt(v, lo, hi) {
  const n = Math.floor(Number(v) || 0);
  return Math.min(hi, Math.max(lo, n));
}

// Дата/время по Киеву (клиент тоже считает события по Киеву).
function kyivParts(d = new Date()) {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: "Europe/Kiev",
    hour12: false,
    weekday: 'short',
    hour: 'numeric',
  }).formatToParts(d);
  const out = {};
  for (const p of parts) out[p.type] = p.value;
  return out;
}

async function eventMultipliers() {
  let exp = 1, gold = 1;
  let off = {};
  const forced = {};
  try {
    const s = await db.collection('settings').doc('events').get();
    const data = s.data() || {};
    off = data.off || {};
    const f = data.forced || {};
    const now = Date.now();
    for (const k of Object.keys(f)) {
      if (Number(f[k]) > now) forced[k] = true;
    }
  } catch (e) { /* нет настроек — только календарные события */ }
  const p = kyivParts();
  const wd = { Sun: 0, Mon: 1, Tue: 2, Wed: 3, Thu: 4, Fri: 5, Sat: 6 }[p.weekday];
  const apply = (id) => {
    const def = EVENT_DEFS[id];
    if (!def) return;
    if (forced[id]) { exp *= def.exp; gold *= def.gold; return; }
    if (off[id] === true) return;
    if (id === "weekend_exp" && (wd === 0 || wd === 6)) { exp *= def.exp; gold *= def.gold; }
    if (id === "gold_hour" && Number(p.hour) === 21) { exp *= def.exp; gold *= def.gold; }
  };
  for (const id of Object.keys(EVENT_DEFS)) apply(id);
  return { exp, gold };
}

// Серверная выдача награды за бой (анти-чит этап 1): клиент присылает
// только базовые gold/exp за бой, сервер сам клампит значения, считает
// ивент-множители, опыт/уровень/очки статов и пишет транзакцией.
exports.claimBattleReward = onCall(async (req) => {
  const uid = req.auth && req.auth.uid;
  if (!uid) throw new HttpsError('unauthenticated', 'Нужно войти в аккаунт');

  const gold = clampInt(req.data && req.data.gold, 0, 1000);
  const exp = clampInt(req.data && req.data.exp, 0, 1000);
  const victory = req.data && req.data.victory === true;

  const m = await eventMultipliers();
  const goldGained = Math.round(gold * m.gold);
  const expGained = Math.round(exp * m.exp);

  const ref = db.collection('users').doc(uid);
  const result = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const cur = snap.data() || {};
    const levelBefore = Math.floor(Number(cur.level) || 1);
    const oldExp = Math.floor(Number(cur.exp) || 0);
    const newExp = oldExp + expGained;
    const levelAfter = 1 + Math.floor(newExp / EXP_PER_LEVEL);
    const statGain = levelAfter > levelBefore ? (levelAfter - levelBefore) * 3 : 0;
    tx.update(ref, {
      gold: admin.firestore.FieldValue.increment(goldGained),
      exp: newExp,
      level: levelAfter,
      stat_points: admin.firestore.FieldValue.increment(statGain),
      'stats_pvp.monsters': admin.firestore.FieldValue.increment(victory ? 1 : 0),
      'stats_pvp.earned': admin.firestore.FieldValue.increment(victory ? goldGained : 0),
    });
    return { goldGained, expGained, levelBefore, levelAfter, statPointsGained: statGain };
  });
  return result;
});
