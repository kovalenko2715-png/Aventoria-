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

// --- Серверные пуши PvP (FCM): вызов на арену и старт боя ---
const { onDocumentCreated } = require("firebase-functions/v2/firestore");

function userTokens(data) {
  const all = new Set();
  if (data && data.fcm_token) all.add(data.fcm_token);
  if (data && Array.isArray(data.fcm_tokens)) {
    for (const tok of data.fcm_tokens) if (tok) all.add(tok);
  }
  return [...all];
}

async function sendToTokens(tokens, title, body, data) {
  if (!tokens || !tokens.length) return;
  for (let i = 0; i < tokens.length; i += 500) {
    try {
      await admin.messaging().sendEachForMulticast({
        tokens: tokens.slice(i, i + 500),
        notification: { title, body },
        data: { ...data },
        android: { priority: 'high' },
      });
    } catch (e) {
      console.error('push failed', e);
    }
  }
}

async function sendToUser(uid, title, body, data) {
  if (!uid) return;
  try {
    const snap = await db.collection('users').doc(uid).get();
    if (!snap.exists) return;
    await sendToTokens(userTokens(snap.data()), title, body, data);
  } catch (e) {
    console.error('push failed', e);
  }
}

async function broadcastToAllUsers(title, body, data) {
  try {
    const snap = await db.collection('users').limit(1000).get();
    const byToken = new Map();
    snap.forEach((d) => {
      for (const tok of userTokens(d.data())) byToken.set(tok, true);
    });
    await sendToTokens([...byToken.keys()], title, body, data);
  } catch (e) {
    console.error('broadcast failed', e);
  }
}

exports.pvpChallengePush = onDocumentCreated('pvp_challenges/{id}', async (event) => {
  const c = event.data && event.data.data();
  if (!c) return;
  const betPart = (c.bet > 0) ? ` (ставка ${c.bet} золота)` : '';
  await sendToUser(
    c.to_uid,
    '⚔️ Вызов на арену!',
    `${c.from_name || 'Противник'} вызывает вас на бой${betPart}!`,
    { type: 'pvp_challenge', challenge_id: event.params.id },
  );
});

exports.pvpBattleStartedPush = onDocumentCreated('pvp_battles/{id}', async (event) => {
  const b = event.data && event.data.data();
  if (!b) return;
  const ps = Array.isArray(b.ps) ? b.ps : [];
  if (ps.length < 2) return;
  const challenger = ps[0];
  const foeName = (b.combat && b.combat[ps[1]] && b.combat[ps[1]].name) || 'Противник';
  await sendToUser(
    challenger,
    '⚔️ Бой начался!',
    `${foeName} принял вызов — бой ждёт вас на арене!`,
    { type: 'pvp_battle', battle_id: event.params.id, challenge_id: String(b.challenge_id || '') },
  );
});


// --- Плановые пуши по расписанию (сервер): работают при закрытой игре ---
// Дедуп — документы push_log/{key}: ключ пишется при успешной отправке.
const { onSchedule } = require("firebase-functions/v2/scheduler");

const WB_ANCHOR = 1767258000000; // 2026-01-01 09:00 UTC, как в клиенте
const WB_SCHEDULE = {
  ancient_dragon: { periodMin: 120, offsetMin: 0, name: 'Древний Дракон, Хранитель Небес', location: 'Логово Дракона' },
  demon_lord: { periodMin: 180, offsetMin: 45, name: 'Повелитель Демонов, Князь Тьмы', location: 'Врата Ада' },
  archmage: { periodMin: 240, offsetMin: 95, name: 'Архимаг, Хранитель Знаний', location: 'Башня Арканума' },
};
const EVENT_BOSSES = [
  { id: 'pumpkin_king', icon: '🎃', name: 'Тыквоголовый', location: 'Тыквенное поле', sm: 10, sd: 25, em: 10, ed: 31 },
  { id: 'ice_giant', icon: '❄️', name: 'Ледяной великан', location: 'Ледяная вершина', sm: 12, sd: 25, em: 1, ed: 10 },
  { id: 'easter_bunny', icon: '🐰', name: 'Пасхальный кролик', location: 'Пасхальный луг', sm: 3, sd: 20, em: 4, ed: 15 },
  { id: 'gingerbread_golem', icon: '🍪', name: 'Имбирный голем', location: 'Сладкий лес', sm: 6, sd: 1, em: 6, ed: 7 },
];
const X2_EVENTS = {
  weekend_exp: { emoji: '🎉', name: 'ВЫХОДНЫЕ x2 ОПЫТА', desc: 'По выходным опыт за бои удваивается!' },
  gold_hour: { emoji: '💰', name: 'ЧАС ЗОЛОТА', desc: 'Каждый день с 21:00 до 22:00 золото за бои удваивается!' },
  easter: { emoji: '🐣', name: 'Пасха', desc: 'Пасхальный двойной опыт и золото!' },
  halloween: { emoji: '🎃', name: 'Хэллоуин', desc: 'Ночь страхов: двойной опыт и золото!' },
  newyear: { emoji: '🎄', name: 'Новый год', desc: 'Новогодний двойной опыт и золото!' },
};

function kyivPartsFull(date = new Date()) {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: 'Europe/Kyiv', year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23',
    weekday: 'short',
  }).formatToParts(date);
  const o = {};
  for (const part of parts) o[part.type] = part.value;
  o.year = Number(o.year); o.month = Number(o.month); o.day = Number(o.day);
  o.hour = Number(o.hour); o.minute = Number(o.minute); o.second = Number(o.second);
  return o;
}

// Epoch-мс для киевского wall-time (y,mo,d,h,mi) с учётом летнего времени.
function kyivTimeToMs(y, mo, d, h = 0, mi = 0) {
  const guess = Date.UTC(y, mo - 1, d, h, mi);
  const p = kyivPartsFull(new Date(guess));
  const asUtc = Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second);
  return 2 * guess - asUtc;
}

function kyivDatePlus(p, addDays) {
  const d = new Date(Date.UTC(p.year, p.month - 1, p.day + addDays));
  return { year: d.getUTCFullYear(), month: d.getUTCMonth() + 1, day: d.getUTCDate() };
}

function easterSunday(year) {
  const a = year % 19;
  const b = Math.floor(year / 100), c = year % 100;
  const dd = Math.floor(b / 4), e = b % 4;
  const f = Math.floor((b + 8) / 25);
  const g = Math.floor((b - f + 1) / 3);
  const h = (19 * a + b - dd - g + 15) % 30;
  const i = Math.floor(c / 4), k = c % 4;
  const l = (32 + 2 * e + 2 * i - h - k) % 7;
  const m = Math.floor((a + 11 * h + 22 * l) / 451);
  const month = Math.floor((h + l - 7 * m + 114) / 31);
  const day = ((h + l - 7 * m + 114) % 31) + 1;
  return { month, day };
}

function nextX2Start(id, nowMs) {
  const p = kyivPartsFull(new Date(nowMs));
  if (id === 'gold_hour') {
    let t = kyivTimeToMs(p.year, p.month, p.day, 21, 0);
    if (t <= nowMs) {
      const np = kyivDatePlus(p, 1);
      t = kyivTimeToMs(np.year, np.month, np.day, 21, 0);
    }
    return t;
  }
  if (id === 'weekend_exp') {
    const wd = { Sun: 0, Mon: 1, Tue: 2, Wed: 3, Thu: 4, Fri: 5, Sat: 6 }[p.weekday];
    const delta = ((6 - wd) % 7 + 7) % 7;
    const sd = kyivDatePlus(p, delta);
    let t = kyivTimeToMs(sd.year, sd.month, sd.day, 0, 0);
    if (t <= nowMs) {
      const nd = kyivDatePlus(sd, 7);
      t = kyivTimeToMs(nd.year, nd.month, nd.day, 0, 0);
    }
    return t;
  }
  if (id === 'halloween') {
    let t = kyivTimeToMs(p.year, 10, 31, 0, 0);
    if (t <= nowMs) t = kyivTimeToMs(p.year + 1, 10, 31, 0, 0);
    return t;
  }
  if (id === 'newyear') {
    let t = kyivTimeToMs(p.year, 12, 30, 0, 0);
    if (t <= nowMs) t = kyivTimeToMs(p.year + 1, 12, 30, 0, 0);
    return t;
  }
  if (id === 'easter') {
    const starts = [];
    for (let y = p.year - 1; y <= p.year + 1; y++) {
      const s = easterSunday(y);
      starts.push(kyivTimeToMs(y, s.month, s.day - 1, 0, 0));
    }
    starts.sort((a, b) => a - b);
    for (const t of starts) if (t > nowMs) return t;
    const s = easterSunday(p.year + 2);
    return kyivTimeToMs(p.year + 2, s.month, s.day - 1, 0, 0);
  }
  return null;
}

function nextEventBossWindow(b, nowMs) {
  const p = kyivPartsFull(new Date(nowMs));
  for (let add = 0; add < 2; add++) {
    const y = p.year + add;
    const start = kyivTimeToMs(y, b.sm, b.sd, 0, 0);
    let end = kyivTimeToMs(y, b.em, b.ed, 23, 59);
    if (end < start) end = kyivTimeToMs(y + 1, b.em, b.ed, 23, 59);
    if (end > nowMs) return { start, end };
  }
  return null;
}

async function claimPushKey(key) {
  const ref = db.collection('push_log').doc(key);
  const snap = await ref.get();
  if (snap.exists) return false;
  await ref.set({ ts: admin.firestore.FieldValue.serverTimestamp() });
  return true;
}

async function sendDailyReminders(kp) {
  const dayNumber = Math.floor(Date.UTC(kp.year, kp.month - 1, kp.day) / 86400000);
  const snap = await db.collection('users').limit(1000).get();
  for (const docSnap of snap.docs) {
    const u = docSnap.data() || {};
    if ((u.daily_last_day ?? -100) === dayNumber) continue;
    const tokens = userTokens(u);
    if (!tokens.length) continue;
    await sendToTokens(tokens, '🎁 Ежедневная награда ждёт!',
      'Заходи в Aventoria — забери золото и руны за сегодня!', { type: 'daily' });
  }
}

async function sendHpFullPushes(now) {
  const snap = await db.collection('users')
    .where('hp_full_at', '>', 0)
    .where('hp_full_at', '<=', now)
    .orderBy('hp_full_at')
    .limit(100)
    .get();
  for (const docSnap of snap.docs) {
    const u = docSnap.data() || {};
    const fullAt = u.hp_full_at;
    if (u.hp_full_notified_at === fullAt) continue;
    await sendToTokens(userTokens(u), '❤️ HP восстановлено полностью',
      'Здоровье в норме — можно снова в бой!', { type: 'hp_full' });
    try {
      await docSnap.ref.update({ hp_full_notified_at: fullAt });
    } catch (e) {
      console.error('hp push mark failed', e);
    }
  }
}

async function checkReleasePush() {
  try {
    const res = await fetch('https://api.github.com/repos/kovalenko2715-png/Aventoria-/releases/latest', {
      headers: { 'User-Agent': 'AventoriaFunctions', 'Accept': 'application/vnd.github+json' },
    });
    if (!res.ok) return;
    const j = await res.json();
    const tag = j && j.tag_name;
    if (!tag) return;
    const stateRef = db.collection('settings').doc('app_state');
    const snap = await stateRef.get();
    const cur = snap.exists && snap.data() ? snap.data().notified_update_tag : null;
    if (cur === tag) return;
    await stateRef.set({ notified_update_tag: tag }, { merge: true });
    await broadcastToAllUsers('🔄 Вышло обновление игры',
      `Версия ${tag} — пожалуйста, обновитесь`, { type: 'update_available', tag });
  } catch (e) {
    console.error('release check failed', e);
  }
}

exports.scheduledPushes = onSchedule(
  { schedule: 'every 1 minutes', timeZone: 'Europe/Kyiv' },
  async () => {
    const now = Date.now();
    const due = (t) => t <= now && now < t + 120000;
    const candidates = [];

    for (const [id, s] of Object.entries(WB_SCHEDULE)) {
      const periodMs = s.periodMin * 60000;
      const offMs = s.offsetMin * 60000;
      const k0 = Math.floor((now - WB_ANCHOR - offMs) / periodMs);
      const locPart = s.location ? ` (${s.location})` : '';
      for (let k = Math.max(0, k0 - 1); k <= k0 + 1; k++) {
        const start = WB_ANCHOR + offMs + k * periodMs;
        if (due(start - 5 * 60000)) {
          candidates.push({
            key: `wbwarn_${id}_${start}`,
            title: '⚔️ Мировой босс скоро!',
            body: `${s.name} пробудится через 5 минут${locPart}. Готовься!`,
            data: { type: 'boss_warn', boss_id: id },
          });
        }
        if (due(start)) {
          candidates.push({
            key: `wbstart_${id}_${start}`,
            title: '🔥 Босс пробуждается!',
            body: `${s.name} вышел на охоту${locPart}. Успей вступить!`,
            data: { type: 'boss_start', boss_id: id },
          });
        }
      }
    }

    for (const b of EVENT_BOSSES) {
      const w = nextEventBossWindow(b, now);
      if (!w) continue;
      const locPart = b.location ? ` (${b.location})` : '';
      if (due(w.start - 5 * 60000)) {
        candidates.push({
          key: `ebwarn_${b.id}_${w.start}`,
          title: `${b.icon} Событийный босс скоро!`,
          body: `${b.name} появится через 5 минут${locPart}. Готовься!`,
          data: { type: 'event_boss_warn', boss_id: b.id },
        });
      }
      if (due(w.start)) {
        candidates.push({
          key: `ebstart_${b.id}_${w.start}`,
          title: `${b.icon} Событийный босс: ${b.name}!`,
          body: `${b.name} уже здесь${locPart}. В бой!`,
          data: { type: 'event_boss_start', boss_id: b.id },
        });
      }
    }

    for (const id of Object.keys(X2_EVENTS)) {
      const def = X2_EVENTS[id];
      const start = nextX2Start(id, now);
      if (!start) continue;
      if (due(start - 10 * 60000)) {
        candidates.push({
          key: `x2warn_${id}_${start}`,
          title: `${def.emoji} Скоро: ${def.name}`,
          body: `Через 10 минут: ${def.desc}`,
          data: { type: 'x2_warn', event_id: id },
        });
      }
      if (due(start)) {
        candidates.push({
          key: `x2start_${id}_${start}`,
          title: `${def.emoji} ${def.name} началось!`,
          body: def.desc,
          data: { type: 'x2_start', event_id: id },
        });
      }
    }

    for (const c of candidates) {
      if (await claimPushKey(c.key)) {
        await broadcastToAllUsers(c.title, c.body, c.data);
      }
    }

    const kp = kyivPartsFull(new Date(now));
    if (kp.hour === 12 && kp.minute < 2) {
      const dateKey = `${kp.year}${String(kp.month).padStart(2, '0')}${String(kp.day).padStart(2, '0')}`;
      if (await claimPushKey(`daily_${dateKey}`)) {
        await sendDailyReminders(kp);
      }
    }

    await sendHpFullPushes(now);

    if (new Date(now).getUTCMinutes() % 15 === 0) {
      await checkReleasePush();
    }
  },
);

