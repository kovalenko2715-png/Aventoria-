// Серверные плановые пуши без Blaze и без сервисного ключа:
// GitHub Actions по крону (каждые 5 минут) ходит в Firestore/FCM
// от refresh-токена Firebase CLI (секрет GOOGLE_REFRESH_TOKEN, ставится
// из уже выполненного логина владельца). Дедуп — push_log/{key}.
const PROJECT = 'aventoria-84f57';
const CLIENT_ID = '563584335869-fgrhgmd47bqnekij5i8b5pr03ho849e6.apps.googleusercontent.com';
const CLIENT_SECRET = 'j9iVZfS8kkCEFUPaAeJV0sAi';

async function accessToken() {
  const refresh = process.env.GOOGLE_REFRESH_TOKEN || '';
  if (!refresh) { console.log('GOOGLE_REFRESH_TOKEN not set — skip.'); return null; }
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'refresh_token', refresh_token: refresh, client_id: CLIENT_ID, client_secret: CLIENT_SECRET }),
  });
  const j = await res.json();
  if (!res.ok || !j.access_token) throw new Error('token exchange failed ' + res.status);
  return j.access_token;
}

function fv(fields, name) {
  const v = fields && fields[name];
  if (!v) return undefined;
  if ('stringValue' in v) return v.stringValue;
  if ('integerValue' in v) return Number(v.integerValue);
  if ('doubleValue' in v) return v.doubleValue;
  if ('booleanValue' in v) return v.booleanValue;
  if ('timestampValue' in v) return Date.parse(v.timestampValue);
  if ('arrayValue' in v) return (v.arrayValue.values || []).map((x) => x.stringValue ?? x.integerValue ?? x.doubleValue);
  if ('mapValue' in v) { const o = {}; for (const [k, val] of Object.entries(v.mapValue.fields || {})) o[k] = fv({ [k]: val }, k); return o; }
  if ('nullValue' in v) return null;
  return undefined;
}

const BASE = `https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents`;

async function fsGet(token, path) {
  const res = await fetch(`${BASE}/${path}`, { headers: { Authorization: `Bearer ${token}` } });
  if (res.status === 404) return null;
  if (!res.ok) throw new Error('firestore get ' + res.status);
  return res.json();
}

async function fsList(token, collection, pageSize = 100) {
  const out = []; let pageToken = '';
  for (let page = 0; page < 5; page++) {
    const url = `${BASE}/${collection}?pageSize=${pageSize}` + (pageToken ? `&pageToken=${encodeURIComponent(pageToken)}` : '');
    const res = await fetch(url, { headers: { Authorization: `Bearer ${token}` } });
    if (!res.ok) throw new Error('firestore list ' + res.status);
    const j = await res.json();
    for (const d of j.documents || []) out.push(d);
    pageToken = j.nextPageToken || '';
    if (!pageToken) break;
  }
  return out;
}

async function fsCreateIfAbsent(token, path, fields) {
  const res = await fetch(`${BASE}/${path}?currentDocument.exists=false`, {
    method: 'PATCH',
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ fields }),
  });
  if (res.status === 409 || res.status === 412) return false;
  if (!res.ok) throw new Error('firestore create ' + res.status);
  return true;
}

async function fsUpdate(token, path, fields, maskPaths) {
  const qs = maskPaths.map((pp) => `updateMask.fieldPaths=${encodeURIComponent(pp)}`).join('&');
  const res = await fetch(`${BASE}/${path}?${qs}`, {
    method: 'PATCH',
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ fields }),
  });
  if (!res.ok) throw new Error('firestore update ' + res.status);
}

const strV = (s) => ({ stringValue: String(s) });
const intV = (n) => ({ integerValue: String(Math.round(Number(n))) });
const tsV = () => ({ timestampValue: new Date().toISOString() });

async function sendFcm(token, deviceToken, title, body, data) {
  const payload = { message: { token: deviceToken, notification: { title, body }, android: { priority: 'high' }, data: Object.fromEntries(Object.entries(data || {}).map(([k, v]) => [k, String(v)])) } };
  const res = await fetch(`https://fcm.googleapis.com/v1/projects/${PROJECT}/messages:send`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(payload),
  });
  return res.ok;
}

function userTokens(fields) {
  const all = new Set();
  const single = fv(fields, 'fcm_token'); if (single) all.add(single);
  const arr = fv(fields, 'fcm_tokens');
  if (Array.isArray(arr)) for (const t of arr) if (t) all.add(t);
  return [...all];
}

async function sendToTokens(token, tokens, title, body, data) {
  let ok = 0;
  for (const t of tokens) { if (await sendFcm(token, t, title, body, data).catch(() => false)) ok++; }
  return ok;
}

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

async function main() {
  const token = await accessToken();
  if (!token) return;
  const now = Date.now();
  const users = await fsList(token, 'users');
  const tokensByUid = new Map();
  const allTokens = new Set();
  for (const d of users) {
    const id = d.name.split('/').pop();
    const toks = userTokens(d.fields || {});
    tokensByUid.set(id, toks);
    for (const t of toks) allTokens.add(t);
  }
  const due = (t) => t <= now && now < t + 360000;
  const candidates = [];

  for (const [id, s] of Object.entries(WB_SCHEDULE)) {
    const periodMs = s.periodMin * 60000;
    const offMs = s.offsetMin * 60000;
    const k0 = Math.floor((now - WB_ANCHOR - offMs) / periodMs);
    const locPart = s.location ? ` (${s.location})` : '';
    for (let k = Math.max(0, k0 - 1); k <= k0 + 1; k++) {
      const start = WB_ANCHOR + offMs + k * periodMs;
      if (due(start - 5 * 60000)) candidates.push({ key: `wbwarn_${id}_${start}`, title: '⚔️ Мировой босс скоро!', body: `${s.name} пробудится через 5 минут${locPart}. Готовься!`, data: { type: 'boss_warn', boss_id: id } });
      if (due(start)) candidates.push({ key: `wbstart_${id}_${start}`, title: '🔥 Босс пробуждается!', body: `${s.name} вышел на охоту${locPart}. Успей вступить!`, data: { type: 'boss_start', boss_id: id } });
    }
  }

  for (const b of EVENT_BOSSES) {
    const w = nextEventBossWindow(b, now);
    if (!w) continue;
    const locPart = b.location ? ` (${b.location})` : '';
    if (due(w.start - 5 * 60000)) candidates.push({ key: `ebwarn_${b.id}_${w.start}`, title: `${b.icon} Событийный босс скоро!`, body: `${b.name} появится через 5 минут${locPart}. Готовься!`, data: { type: 'event_boss_warn', boss_id: b.id } });
    if (due(w.start)) candidates.push({ key: `ebstart_${b.id}_${w.start}`, title: `${b.icon} Событийный босс: ${b.name}!`, body: `${b.name} уже здесь${locPart}. В бой!`, data: { type: 'event_boss_start', boss_id: b.id } });
  }

  for (const id of Object.keys(X2_EVENTS)) {
    const def = X2_EVENTS[id];
    const start = nextX2Start(id, now);
    if (!start) continue;
    if (due(start - 10 * 60000)) candidates.push({ key: `x2warn_${id}_${start}`, title: `${def.emoji} Скоро: ${def.name}`, body: `Через 10 минут: ${def.desc}`, data: { type: 'x2_warn', event_id: id } });
    if (due(start)) candidates.push({ key: `x2start_${id}_${start}`, title: `${def.emoji} ${def.name} началось!`, body: def.desc, data: { type: 'x2_start', event_id: id } });
  }

  for (const c of candidates) {
    if (await fsCreateIfAbsent(token, `push_log/${c.key}`, { ts: tsV() })) {
      const sent = await sendToTokens(token, [...allTokens], c.title, c.body, c.data);
      console.log('push', c.key, 'sent', sent);
    }
  }

  const kp = kyivPartsFull(new Date(now));
  if (kp.hour === 12 && kp.minute < 10) {
    const dateKey = `${kp.year}${String(kp.month).padStart(2, '0')}${String(kp.day).padStart(2, '0')}`;
    if (await fsCreateIfAbsent(token, `push_log/daily_${dateKey}`, { ts: tsV() })) {
      const dayNumber = Math.floor(Date.UTC(kp.year, kp.month - 1, kp.day) / 86400000);
      for (const d of users) {
        const f = d.fields || {};
        if (fv(f, 'daily_last_day') === dayNumber) continue;
        const id = d.name.split('/').pop();
        await sendToTokens(token, tokensByUid.get(id) || [], '🎁 Ежедневная награда ждёт!', 'Заходи в Aventoria — забери золото и руны за сегодня!', { type: 'daily' });
      }
      console.log('daily reminders done');
    }
  }

  for (const d of users) {
    const f = d.fields || {};
    const fullAt = fv(f, 'hp_full_at');
    if (!fullAt || fullAt > now) continue;
    if (fv(f, 'hp_full_notified_at') === fullAt) continue;
    const id = d.name.split('/').pop();
    await sendToTokens(token, tokensByUid.get(id) || [], '❤️ HP восстановлено полностью', 'Здоровье в норме — можно снова в бой!', { type: 'hp_full' });
    await fsUpdate(token, `users/${id}`, { hp_full_notified_at: intV(fullAt) }, ['hp_full_notified_at']).catch(() => {});
  }

  try {
    const challenges = await fsList(token, 'pvp_challenges', 50);
    for (const d of challenges) {
      const f = d.fields || {};
      if (fv(f, 'status') !== 'pending') continue;
      const created = fv(f, 'created_at');
      if (!created || now - created > 6 * 60000 || created > now) continue;
      const chId = d.name.split('/').pop();
      if (!await fsCreateIfAbsent(token, `push_log/pvpc_${chId}`, { ts: tsV() })) continue;
      const bet = fv(f, 'bet') || 0;
      await sendToTokens(token, tokensByUid.get(fv(f, 'to_uid')) || [], '⚔️ Вызов на арену!', `${fv(f, 'from_name') || 'Противник'} вызывает вас на бой${bet > 0 ? ` (ставка ${bet} золота)` : ''}!`, { type: 'pvp_challenge', challenge_id: chId });
    }
    const battles = await fsList(token, 'pvp_battles', 50);
    for (const d of battles) {
      const f = d.fields || {};
      const created = fv(f, 'created_at');
      if (!created || now - created > 6 * 60000 || created > now) continue;
      const bid = d.name.split('/').pop();
      const ps = fv(f, 'ps') || [];
      if (!Array.isArray(ps) || ps.length < 2) continue;
      if (!await fsCreateIfAbsent(token, `push_log/pvpb_${bid}`, { ts: tsV() })) continue;
      const combat = fv(f, 'combat') || {};
      const foeName = (combat[String(ps[1])] && combat[String(ps[1])].name) || 'Противник';
      await sendToTokens(token, tokensByUid.get(String(ps[0])) || [], '⚔️ Бой начался!', `${foeName} принял вызов — бой ждёт вас на арене!`, { type: 'pvp_battle', battle_id: bid, challenge_id: String(fv(f, 'challenge_id') || '') });
    }
  } catch (e) {
    console.error('pvp polling failed', String(e).slice(0, 200));
  }

  if (new Date(now).getUTCMinutes() % 30 < 5) {
    try {
      const res = await fetch('https://api.github.com/repos/kovalenko2715-png/Aventoria-/releases/latest', { headers: { 'User-Agent': 'AventoriaCron', Accept: 'application/vnd.github+json' } });
      if (res.ok) {
        const j = await res.json();
        const tag = j.tag_name || '';
        if (tag) {
          const stateDoc = await fsGet(token, 'settings/app_state');
          const cur = stateDoc ? fv(stateDoc.fields || {}, 'notified_update_tag') : null;
          if (cur !== tag) {
            await fsUpdate(token, 'settings/app_state', { notified_update_tag: strV(tag) }, ['notified_update_tag']);
            const sent = await sendToTokens(token, [...allTokens], '🔄 Вышло обновление игры', `Версия ${tag} — пожалуйста, обновитесь`, { type: 'update_available', tag });
            console.log('update broadcast', tag, 'sent', sent);
          }
        }
      }
    } catch (e) {
      console.error('release check failed', String(e).slice(0, 200));
    }
  }

  console.log('cron-push done, users:', users.length);
}

main().then(() => process.exit(0)).catch((e) => { console.error(e); process.exit(1); });
