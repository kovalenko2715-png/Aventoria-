// Бесплатная рассылка пуша «вышло обновление» через GitHub Actions.
// Запуск: node functions/notify-release.js
// Env: FIREBASE_SERVICE_ACCOUNT (JSON сервисного аккаунта, целиком),
//      RELEASE_TAG (необязательно: если пусто — берём latest релиз с GitHub API).
const admin = require('firebase-admin');

async function main() {
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT;
  if (!raw) {
    console.log('FIREBASE_SERVICE_ACCOUNT secret not set — skipping broadcast.');
    return;
  }
  const serviceAccount = JSON.parse(raw);
  admin.initializeApp({ credential: admin.credential.cert(serviceAccount) });
  const db = admin.firestore();

  let tag = process.env.RELEASE_TAG || '';
  if (!tag) {
    const res = await fetch(
      'https://api.github.com/repos/kovalenko2715-png/Aventoria-/releases/latest',
      { headers: { 'User-Agent': 'AventoriaBroadcast', Accept: 'application/vnd.github+json' } },
    );
    if (!res.ok) {
      console.log('GitHub latest release check failed:', res.status);
      return;
    }
    const j = await res.json();
    tag = j.tag_name || '';
  }
  if (!tag) {
    console.log('No release tag — skip.');
    return;
  }

  const stateRef = db.collection('settings').doc('app_state');
  const stateSnap = await stateRef.get();
  const cur = stateSnap.exists && stateSnap.data() ? stateSnap.data().notified_update_tag : null;
  if (cur === tag) {
    console.log('Already notified for', tag);
    return;
  }
  await stateRef.set({ notified_update_tag: tag }, { merge: true });

  const usersSnap = await db.collection('users').limit(1000).get();
  const byToken = new Map();
  usersSnap.forEach((d) => {
    const u = d.data() || {};
    if (u.fcm_token) byToken.set(u.fcm_token, true);
    if (Array.isArray(u.fcm_tokens)) {
      for (const tok of u.fcm_tokens) if (tok) byToken.set(tok, true);
    }
  });
  const tokens = [...byToken.keys()];
  console.log('Tokens:', tokens.length, 'tag:', tag);
  for (let i = 0; i < tokens.length; i += 500) {
    await admin.messaging().sendEachForMulticast({
      tokens: tokens.slice(i, i + 500),
      notification: {
        title: '🔄 Вышло обновление игры',
        body: `Версия ${tag} — пожалуйста, обновитесь`,
      },
      data: { type: 'update_available', tag },
      android: { priority: 'high' },
    });
  }
  console.log('Broadcast sent for', tag);
}

main()
  .then(() => process.exit(0))
  .catch((e) => {
    console.error(e);
    process.exit(1);
  });
