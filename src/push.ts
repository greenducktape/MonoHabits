// Apple Push Notifications (token-based auth) and the prewritten "punch" messages.
//
// Needs these server env vars (Vercel → Settings → Environment Variables):
//   APNS_KEY      contents of the AuthKey_XXXX.p8 file (newlines may be written as \n)
//   APNS_KEY_ID   the key's 10-character ID
//   APNS_TEAM_ID  Apple developer team ID
//   APNS_TOPIC    app bundle ID (default com.daniellizardo.monohabits)
// Without them, punches are still stored and shown in the app on next open.
import http2 from 'http2';
import jwt from 'jsonwebtoken';

export const PUNCH_KEYS = ['couch', 'watching', 'excuses', 'tick', 'legend'] as const;
export type PunchKey = typeof PUNCH_KEYS[number];

type Lang = 'en' | 'de' | 'es';
const MESSAGES: Record<Lang, Record<PunchKey, (name: string) => string>> = {
  en: {
    couch: n => `👊 ${n}: Get off the couch. Your habits are waiting.`,
    watching: n => `👊 ${n} is watching. Today's list isn't going to tick itself.`,
    excuses: n => `👊 ${n}: Excuses don't count as reps.`,
    tick: n => `👊 ${n} already ticked half their day. Your move.`,
    legend: n => `👊 ${n}: Legends don't skip days. Prove it.`,
  },
  de: {
    couch: n => `👊 ${n}: Runter vom Sofa. Deine Habits warten.`,
    watching: n => `👊 ${n} schaut zu. Deine Liste hakt sich nicht von allein ab.`,
    excuses: n => `👊 ${n}: Ausreden zählen nicht als Wiederholungen.`,
    tick: n => `👊 ${n} hat schon den halben Tag abgehakt. Du bist dran.`,
    legend: n => `👊 ${n}: Legenden lassen keinen Tag aus. Beweis es.`,
  },
  es: {
    couch: n => `👊 ${n}: Levántate del sofá. Tus hábitos te esperan.`,
    watching: n => `👊 ${n} te está mirando. Tu lista no se marca sola.`,
    excuses: n => `👊 ${n}: Las excusas no cuentan como repeticiones.`,
    tick: n => `👊 ${n} ya marcó medio día. Te toca.`,
    legend: n => `👊 ${n}: Las leyendas no se saltan días. Demuéstralo.`,
  },
};

export const langOf = (raw: unknown): Lang => {
  const l = String(raw || '').slice(0, 2).toLowerCase();
  return l === 'de' || l === 'es' ? l : 'en';
};

export const punchText = (key: PunchKey, from: string, lang: unknown) => MESSAGES[langOf(lang)][key](from);

export const pushConfigured = () => !!(process.env.APNS_KEY && process.env.APNS_KEY_ID && process.env.APNS_TEAM_ID);

let cached: { token: string; at: number } | null = null;
const providerToken = () => {
  // Apple accepts a provider token for up to an hour; refresh after 50 minutes.
  if (cached && Date.now() - cached.at < 50 * 60 * 1000) return cached.token;
  const key = String(process.env.APNS_KEY).replace(/\\n/g, '\n');
  const token = jwt.sign({ iss: process.env.APNS_TEAM_ID }, key, {
    algorithm: 'ES256', header: { alg: 'ES256', kid: process.env.APNS_KEY_ID! },
  });
  cached = { token, at: Date.now() };
  return token;
};

export interface PushResult { token: string; ok: boolean; gone: boolean }

/** Sends one alert to one device. `gone` = the token is dead and should be forgotten. */
export const sendPush = (deviceToken: string, env: string, body: string, data: Record<string, unknown> = {}): Promise<PushResult> =>
  new Promise(resolve => {
    if (!/^[0-9a-f]{32,200}$/i.test(deviceToken)) return resolve({ token: deviceToken, ok: false, gone: true });
    const host = env === 'development' ? 'https://api.sandbox.push.apple.com' : 'https://api.push.apple.com';
    let client: http2.ClientHttp2Session;
    try {
      client = http2.connect(host);
    } catch {
      return resolve({ token: deviceToken, ok: false, gone: false });
    }
    const done = (r: PushResult) => { try { client.close(); } catch {} resolve(r); };
    client.on('error', () => done({ token: deviceToken, ok: false, gone: false }));
    const req = client.request({
      ':method': 'POST',
      ':path': `/3/device/${deviceToken}`,
      authorization: `bearer ${providerToken()}`,
      'apns-topic': process.env.APNS_TOPIC || 'com.daniellizardo.monohabits',
      'apns-push-type': 'alert',
      'apns-priority': '10',
      'content-type': 'application/json',
    });
    let status = 0, text = '';
    req.setTimeout(8000, () => { req.close(); done({ token: deviceToken, ok: false, gone: false }); });
    req.on('response', h => { status = Number(h[':status']); });
    req.on('data', c => { text += c; });
    req.on('end', () => {
      const gone = status === 410 || (status === 400 && /BadDeviceToken|DeviceTokenNotForTopic/.test(text));
      done({ token: deviceToken, ok: status === 200, gone });
    });
    req.on('error', () => done({ token: deviceToken, ok: false, gone: false }));
    req.end(JSON.stringify({ aps: { alert: { body }, sound: 'default' }, ...data }));
  });
