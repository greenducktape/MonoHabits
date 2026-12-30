import express from 'express';
import path from 'path';
import { fileURLToPath } from 'url';
import cookieParser from 'cookie-parser';
import jwt from 'jsonwebtoken';
import bcrypt from 'bcryptjs';
import { randomBytes } from 'crypto';
import { getDb } from './db.js';
import {
  summarizeDays, lifetimes, outcome, inactiveHabitIds, statusForValue, goalOf, kindOf,
  periodOf, weekStart, weekAmount, weekDone,
  type HabitRow, type RecordRow,
} from './habitLogic.js';
import { PUNCH_KEYS, punchText, pushConfigured, sendPush, type PunchKey } from './push.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

// Require JWT_SECRET in production
if (process.env.NODE_ENV === 'production' && !process.env.JWT_SECRET) {
  throw new Error('JWT_SECRET environment variable is required in production');
}
const JWT_SECRET = process.env.JWT_SECRET || 'super-secret-key-for-dev';

// Date utility
const todayStr = () => new Date().toISOString().split('T')[0];

// Set in createApp once the database is ready.
let sharedDb: { query: (text: string, params?: any[]) => Promise<{ rows: any[] }> } | null = null;

// Rate limiter shared by all server instances (Vercel runs many): counts live in the
// database. Falls back to memory if the database is unavailable.
const rateLimitMemory = new Map<string, { count: number; resetAt: number }>();
const rateLimit = (maxRequests: number, windowMs: number) => async (req: any, res: any, next: any) => {
  const ip = String(req.headers['x-forwarded-for'] || req.ip || req.socket?.remoteAddress || 'unknown').split(',')[0].trim();
  const key = `${req.path}:${ip}`;
  const now = Date.now();
  let count = 1;
  try {
    if (!sharedDb) throw new Error('no db');
    const row = (await sharedDb.query('SELECT count, reset_at FROM rate_limits WHERE key = $1', [key])).rows[0];
    if (!row || now > Number(row.reset_at)) {
      if (row) await sharedDb.query('UPDATE rate_limits SET count = 1, reset_at = $2 WHERE key = $1', [key, now + windowMs]);
      else await sharedDb.query('INSERT INTO rate_limits (key, count, reset_at) VALUES ($1, 1, $2)', [key, now + windowMs]);
    } else {
      count = Number(row.count) + 1;
      await sharedDb.query('UPDATE rate_limits SET count = $2 WHERE key = $1', [key, count]);
    }
  } catch {
    const entry = rateLimitMemory.get(key);
    if (!entry || now > entry.resetAt) rateLimitMemory.set(key, { count: 1, resetAt: now + windowMs });
    else count = ++entry.count;
  }
  if (count > maxRequests) {
    return res.status(429).json({ error: 'Too many requests, please try again later' });
  }
  next();
};

// Tokens of deleted accounts must stop working. Existence is cached briefly so
// this costs at most one small query per user per minute and instance.
const userSeen = new Map<number, number>();
const userExists = async (id: number) => {
  if (!sharedDb) return true;
  const t = userSeen.get(id);
  if (t && Date.now() - t < 60_000) return true;
  const ok = (await sharedDb.query('SELECT 1 FROM users WHERE id = $1', [id])).rows.length > 0;
  if (ok) userSeen.set(id, Date.now()); else userSeen.delete(id);
  return ok;
};

// Middleware to authenticate user
const requireAuth = async (req: any, res: any, next: any) => {
  let token = req.cookies.auth_token;
  if (!token && req.headers.authorization?.startsWith('Bearer ')) {
    token = req.headers.authorization.split(' ')[1];
  }
  if (!token) return res.status(401).json({ error: 'Unauthorized' });
  let user: any;
  try {
    user = jwt.verify(token, JWT_SECRET);
  } catch {
    return res.status(401).json({ error: 'Invalid token' });
  }
  try {
    if (!(await userExists(Number(user.id)))) return res.status(401).json({ error: 'Account no longer exists' });
  } catch {
    // Database hiccup: don't lock people out; the route itself will fail if the DB is down.
  }
  req.user = user;
  next();
};

const AUTH_COOKIE_OPTIONS = {
  secure: true,
  sameSite: 'lax' as const,
  httpOnly: true,
  maxAge: 7 * 24 * 60 * 60 * 1000
};

// Native clients (the iOS app) get long-lived tokens so users aren't logged
// out every week; the browser keeps the 7-day cookie session.
const tokenLifetime = (body: any) => (body?.client === 'ios' ? '365d' : '7d');

// Habit frequency: 'daily' or 'weekly:<days>' with ISO weekdays 1=Mon … 7=Sun.
const normalizeFrequency = (raw: unknown): string => {
  if (typeof raw !== 'string') return 'daily';
  const m = /^weekly:([1-7](,[1-7])*)$/.exec(raw.trim());
  if (!m) return 'daily';
  const days = [...new Set(m[1].split(',').map(Number))].sort();
  return days.length === 7 ? 'daily' : `weekly:${days.join(',')}`;
};

// Habit type and numeric goal from a request body.
const normalizeKind = (raw: unknown) => (raw === 'avoid' ? 'avoid' : 'build');
const normalizeGoal = (raw: unknown, kind: string): number | null => {
  if (raw === null || raw === undefined || raw === '') return null; // default goal (1 / 0)
  const n = Math.round(Number(raw));
  if (!Number.isFinite(n)) return null;
  return Math.min(Math.max(n, kind === 'avoid' ? 0 : 1), 100000);
};
const normalizeUnit = (raw: unknown) =>
  typeof raw === 'string' && raw.trim() ? raw.trim().slice(0, 20) : null;
// 'day' (default) or 'week' (goal / max per ISO week).
const normalizePeriod = (raw: unknown) => (raw === 'week' ? 'week' : 'day');
// Variants of a habit ("Running", "Gym", "Other"): up to 8 short names, stored as JSON.
const normalizeOptions = (raw: unknown): string | null => {
  if (!Array.isArray(raw)) return null;
  const list = [...new Set(raw.filter(x => typeof x === 'string').map(x => x.trim().slice(0, 24)).filter(Boolean))].slice(0, 8);
  return list.length ? JSON.stringify(list) : null;
};
const parseOptions = (raw: unknown): string[] => {
  if (typeof raw !== 'string' || !raw) return [];
  try { const v = JSON.parse(raw); return Array.isArray(v) ? v.filter(x => typeof x === 'string') : []; } catch { return []; }
};
const normalizeVariant = (raw: unknown) =>
  typeof raw === 'string' && raw.trim() ? raw.trim().slice(0, 24) : null;
const shiftDate = (d: string, n: number) =>
  new Date(new Date(`${d}T00:00:00Z`).getTime() + n * 86400000).toISOString().slice(0, 10);

// Password-reset email via Resend (https://resend.com). Needs RESEND_API_KEY and
// MAIL_FROM (e.g. "Otro <no-reply@lizardo.co>") in the server environment.
const sendResetEmail = async (to: string, code: string) => {
  const res = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: `Bearer ${process.env.RESEND_API_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      from: process.env.MAIL_FROM || 'Otro <onboarding@resend.dev>',
      to,
      subject: `${code} is your Otro reset code`,
      text: `Your code to reset your Otro password is ${code}.\n\nIt expires in 30 minutes. If you didn't ask for it, ignore this email.`,
      html: `<div style="font-family:-apple-system,Helvetica,Arial,sans-serif;max-width:420px;margin:0 auto;padding:32px 20px;color:#0e0e0e">
        <div style="font-weight:900;letter-spacing:.04em;text-transform:uppercase;font-size:13px">Otro</div>
        <p style="font-size:15px;line-height:1.5">Your code to reset your password:</p>
        <div style="font:700 36px/1 Menlo,monospace;letter-spacing:6px;padding:18px 0;border-top:1px solid #0e0e0e;border-bottom:1px solid #0e0e0e">${code}</div>
        <p style="font-size:13px;color:#6b6b66;line-height:1.5">It expires in 30 minutes. If you didn't ask for it, you can ignore this email.</p></div>`,
    }),
  });
  if (!res.ok) throw new Error(`Resend ${res.status}: ${await res.text()}`);
};

// Abuse reports go to the operator's inbox (REPORT_EMAIL, default daniel@lizardo.co).
const sendReportEmail = async (text: string) => {
  if (!process.env.RESEND_API_KEY) return;
  await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: `Bearer ${process.env.RESEND_API_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      from: process.env.MAIL_FROM || 'Otro <onboarding@resend.dev>',
      to: process.env.REPORT_EMAIL || 'daniel@lizardo.co',
      subject: 'Otro: user report',
      text,
    }),
  }).catch(() => {});
};

const VALID_MILESTONE_STATUSES = new Set(['locked', 'active', 'completed']);

export const createApp = async () => {
  const app = express();
  const db = await getDb();
  sharedDb = db;

  // Default is 100kb, too small for CSV imports of a year+ of history. Vercel caps bodies at 4.5 MB.
  app.use(express.json({ limit: '4mb' }));
  app.use(cookieParser());

  const authRateLimit = rateLimit(10, 15 * 60 * 1000); // 10 requests per 15 min per IP

  // Auth Routes
  app.post('/api/auth/register', authRateLimit, async (req, res) => {
    const { email, password } = req.body;
    if (!email || !password) {
      return res.status(400).json({ error: 'Email and password are required' });
    }
    if (typeof email !== 'string' || !email.includes('@') || email.length > 254) {
      return res.status(400).json({ error: 'Invalid email address' });
    }
    if (typeof password !== 'string' || password.length < 8) {
      return res.status(400).json({ error: 'Password must be at least 8 characters' });
    }

    try {
      const normalizedEmail = email.toLowerCase().trim();
      const existingUser = await db.query('SELECT id FROM users WHERE email = $1', [normalizedEmail]);
      if (existingUser.rows.length > 0) {
        return res.status(400).json({ error: 'Email already in use' });
      }

      const hashedPassword = await bcrypt.hash(password, 10);
      const google_id = 'local:' + normalizedEmail;
      const recoveryCode = randomBytes(4).toString('hex').toUpperCase();
      const now = new Date().toISOString();

      const result = await db.query(
        'INSERT INTO users (google_id, email, password, recovery_code, recovery_code_created_at) VALUES ($1, $2, $3, $4, $5) RETURNING id',
        [google_id, normalizedEmail, hashedPassword, recoveryCode, now]
      );

      const userId = result.lastInsertRowid || result.rows[0]?.id;
      const authToken = jwt.sign({ id: userId, email: normalizedEmail }, JWT_SECRET, { expiresIn: tokenLifetime(req.body) });
      res.cookie('auth_token', authToken, AUTH_COOKIE_OPTIONS);

      res.json({ success: true, user: { id: userId, email: normalizedEmail, recoveryCode }, token: authToken });
    } catch (err) {
      console.error('Register error:', err);
      res.status(500).json({ error: 'Registration failed' });
    }
  });

  app.post('/api/auth/login', authRateLimit, async (req, res) => {
    const { email, password } = req.body;
    if (!email || !password) {
      return res.status(400).json({ error: 'Email and password are required' });
    }

    try {
      const normalizedEmail = email.toLowerCase().trim();
      const result = await db.query('SELECT * FROM users WHERE email = $1', [normalizedEmail]);
      const user = result.rows[0];

      if (!user || !user.password || !(await bcrypt.compare(password, user.password))) {
        return res.status(401).json({ error: 'Invalid email or password' });
      }

      const authToken = jwt.sign({ id: user.id, email: user.email }, JWT_SECRET, { expiresIn: tokenLifetime(req.body) });
      res.cookie('auth_token', authToken, AUTH_COOKIE_OPTIONS);

      res.json({ success: true, user: { id: user.id, email: user.email, name: user.name }, token: authToken });
    } catch (err) {
      console.error('Login error:', err);
      res.status(500).json({ error: 'Login failed' });
    }
  });

  // Which recovery options this server offers (the app adapts its UI).
  app.get('/api/auth/config', (req, res) => {
    res.json({ emailReset: Boolean(process.env.RESEND_API_KEY) });
  });

  // Step 1 of email reset: send a 6-digit code (valid 30 min). Always answers
  // success so the endpoint can't be used to find out which emails exist.
  app.post('/api/auth/forgot', authRateLimit, async (req, res) => {
    if (!process.env.RESEND_API_KEY) return res.status(503).json({ error: 'Email reset is not available' });
    const email = typeof req.body?.email === 'string' ? req.body.email.toLowerCase().trim() : '';
    if (!email.includes('@')) return res.status(400).json({ error: 'Enter a valid email' });
    try {
      const result = await db.query('SELECT id FROM users WHERE email = $1', [email]);
      if (result.rows[0]) {
        const code = String(Math.floor(100000 + Math.random() * 900000));
        const expires = new Date(Date.now() + 30 * 60 * 1000).toISOString();
        await db.query('UPDATE users SET reset_code_hash = $1, reset_code_expires = $2 WHERE id = $3',
          [await bcrypt.hash(code, 10), expires, result.rows[0].id]);
        await sendResetEmail(email, code);
      }
      res.json({ success: true });
    } catch (err) {
      console.error('Forgot password error:', err);
      res.status(500).json({ error: 'Could not send the email' });
    }
  });

  // Step 2: set a new password with either the emailed code or the legacy recovery code.
  app.post('/api/auth/reset-password', authRateLimit, async (req, res) => {
    const { email, recoveryCode, code, newPassword } = req.body;
    if (!email || !(recoveryCode || code) || !newPassword) {
      return res.status(400).json({ error: 'Email, code and new password are required' });
    }
    if (typeof newPassword !== 'string' || newPassword.length < 8) {
      return res.status(400).json({ error: 'Password must be at least 8 characters' });
    }

    if (code) {
      try {
        const normalizedEmail = String(email).toLowerCase().trim();
        const r = await db.query('SELECT id, reset_code_hash, reset_code_expires FROM users WHERE email = $1', [normalizedEmail]);
        const u = r.rows[0];
        const valid = u && u.reset_code_hash && u.reset_code_expires && Date.now() < new Date(u.reset_code_expires).getTime()
          && await bcrypt.compare(String(code).trim(), u.reset_code_hash);
        if (!valid) return res.status(400).json({ error: 'Invalid or expired code' });
        await db.query('UPDATE users SET password = $1, reset_code_hash = NULL, reset_code_expires = NULL WHERE id = $2',
          [await bcrypt.hash(newPassword, 10), u.id]);
        return res.json({ success: true });
      } catch (err) {
        console.error('Reset (email code) error:', err);
        return res.status(500).json({ error: 'Password reset failed' });
      }
    }

    try {
      const normalizedEmail = email.toLowerCase().trim();
      const normalizedCode = String(recoveryCode).trim().toUpperCase();
      const result = await db.query(
        'SELECT id, recovery_code_created_at FROM users WHERE email = $1 AND recovery_code = $2',
        [normalizedEmail, normalizedCode]
      );
      if (result.rows.length === 0) {
        return res.status(404).json({ error: 'Invalid email or recovery code' });
      }

      // Enforce 24-hour expiry on recovery codes
      const createdAt = result.rows[0].recovery_code_created_at;
      if (createdAt) {
        const expiresAt = new Date(createdAt).getTime() + 24 * 60 * 60 * 1000;
        if (Date.now() > expiresAt) {
          return res.status(400).json({ error: 'Recovery code has expired. Please contact support to get a new one.' });
        }
      }

      const hashedPassword = await bcrypt.hash(newPassword, 10);
      // Rotate recovery code after use so it can't be reused
      const newRecoveryCode = randomBytes(4).toString('hex').toUpperCase();
      await db.query(
        'UPDATE users SET password = $1, recovery_code = $2, recovery_code_created_at = $3 WHERE email = $4',
        [hashedPassword, newRecoveryCode, new Date().toISOString(), normalizedEmail]
      );
      res.json({ success: true });
    } catch (err) {
      console.error('Reset password error:', err);
      res.status(500).json({ error: 'Password reset failed' });
    }
  });

  app.get('/api/auth/me', requireAuth, async (req: any, res) => {
    const result = await db.query('SELECT id, email, name, picture FROM users WHERE id = $1', [req.user.id]);
    res.json(result.rows[0]);
  });

  // Display name shown to friends.
  app.put('/api/auth/profile', requireAuth, async (req: any, res) => {
    const name = typeof req.body?.name === 'string' ? req.body.name.trim().slice(0, 40) : '';
    await db.query('UPDATE users SET name = $1 WHERE id = $2', [name || null, req.user.id]);
    res.json({ success: true, name });
  });

  // Permanently delete the account and all its data (App Store guideline 5.1.1(v)).
  // Requires the password so a stolen/forgotten-open session can't wipe an account.
  app.delete('/api/auth/account', requireAuth, authRateLimit, async (req: any, res) => {
    const { password } = req.body || {};
    if (typeof password !== 'string' || !password) {
      return res.status(400).json({ error: 'Password is required' });
    }
    try {
      const result = await db.query('SELECT id, password FROM users WHERE id = $1', [req.user.id]);
      const user = result.rows[0];
      if (!user || !user.password || !(await bcrypt.compare(password, user.password))) {
        return res.status(401).json({ error: 'Wrong password' });
      }
      // Children first (foreign keys).
      await db.query('DELETE FROM friendships WHERE user_id = $1 OR friend_id = $1', [user.id]);
      await db.query('DELETE FROM invites WHERE user_id = $1', [user.id]);
      await db.query('DELETE FROM devices WHERE user_id = $1', [user.id]);
      await db.query('DELETE FROM punches WHERE from_id = $1 OR to_id = $1', [user.id]);
      await db.query('DELETE FROM blocks WHERE blocker_id = $1 OR blocked_id = $1', [user.id]);
      await db.query('DELETE FROM milestone_edges WHERE user_id = $1', [user.id]);
      await db.query('DELETE FROM milestones WHERE user_id = $1', [user.id]);
      await db.query('DELETE FROM completions WHERE user_id = $1', [user.id]);
      await db.query('DELETE FROM habits WHERE user_id = $1', [user.id]);
      await db.query('DELETE FROM users WHERE id = $1', [user.id]);
      userSeen.delete(Number(user.id));
      res.clearCookie('auth_token', { secure: true, sameSite: 'lax', httpOnly: true });
      res.json({ success: true });
    } catch (err) {
      console.error('Delete account error:', err);
      res.status(500).json({ error: 'Account deletion failed' });
    }
  });

  app.post('/api/auth/logout', (req, res) => {
    res.clearCookie('auth_token', { secure: true, sameSite: 'lax', httpOnly: true });
    res.json({ success: true });
  });

  // API Routes
  app.get('/api/health', (req, res) => {
    // Don't expose server paths publicly.
    res.json({ status: 'ok' });
  });

  // All habits + records of a user (small per user; used for every day computation).
  const loadUserData = async (userId: number) => {
    const [h, r] = await Promise.all([
      db.query('SELECT * FROM habits WHERE user_id = $1 ORDER BY sort_order ASC, created_at DESC', [userId]),
      db.query('SELECT habit_id, date, status, value FROM completions WHERE user_id = $1', [userId]),
    ]);
    const records: RecordRow[] = r.rows.map((x: any) => ({
      habit_id: Number(x.habit_id), date: String(x.date).slice(0, 10), status: x.status, value: x.value === null || x.value === undefined ? null : Number(x.value),
    }));
    return { habits: h.rows as HabitRow[] & any[], records };
  };

  // Habits quiet for 30+ days are archived (they show up under Archived in Settings).
  const autoArchiveInactive = async (userId: number, habits: any[], records: RecordRow[]) => {
    const ids = inactiveHabitIds(habits, records);
    for (const id of ids) {
      const last = records.filter(r => r.habit_id === id).map(r => r.date).sort().pop() ?? todayStr();
      await db.query('UPDATE habits SET archived = 1, archived_at = $1 WHERE id = $2 AND user_id = $3', [last, id, userId]);
      const h = habits.find(x => Number(x.id) === id);
      if (h) { h.archived = 1; h.archived_at = last; }
    }
  };

  // Habits of a user on a date, each with its record and whether it counts that day.
  // Same rules as the heatmap (see habitLogic.ts), so Today and Trends always agree.
  const habitsForDate = async (userId: number, rawDate: string | undefined, _includeInactive = false) => {
    const today = todayStr();
    // Clients send their *local* date. Allow up to one day ahead of UTC so
    // users east of UTC (e.g. Europe just after midnight) get their real "today".
    const tomorrowUtc = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString().split('T')[0];
    const targetDate = (rawDate && /^\d{4}-\d{2}-\d{2}$/.test(rawDate) && rawDate <= tomorrowUtc)
      ? rawDate
      : today;

    // Only what's needed: each habit's first/last record (lifetime + inactivity) and this day's records.
    // Avoids loading a user's whole history on the most frequent request.
    const monday = weekStart(targetDate);
    const [h, span, day, week] = await Promise.all([
      db.query('SELECT * FROM habits WHERE user_id = $1 ORDER BY sort_order ASC, created_at DESC', [userId]),
      db.query('SELECT habit_id, MIN(date) as first_date, MAX(date) as last_date FROM completions WHERE user_id = $1 GROUP BY habit_id', [userId]),
      db.query('SELECT habit_id, date, status, value, variant FROM completions WHERE user_id = $1 AND date = $2', [userId, targetDate]),
      // This ISO week's records, for weekly goals ("3× this week").
      db.query('SELECT habit_id, date, status, value FROM completions WHERE user_id = $1 AND date >= $2 AND date <= $3', [userId, monday, shiftDate(monday, 6)]),
    ]);
    const weekRecs = new Map<number, RecordRow[]>();
    for (const r of week.rows as any[]) {
      const id = Number(r.habit_id);
      if (!weekRecs.has(id)) weekRecs.set(id, []);
      weekRecs.get(id)!.push({ habit_id: id, date: String(r.date).slice(0, 10), status: r.status,
        value: r.value === null || r.value === undefined ? null : Number(r.value) });
    }
    const habits = h.rows as any[];
    // First/last dates stand in for full history: lifetimes() and inactiveHabitIds() only use dates.
    const spanRecords: RecordRow[] = span.rows.flatMap((r: any) => [
      { habit_id: Number(r.habit_id), date: String(r.first_date).slice(0, 10), status: null },
      { habit_id: Number(r.habit_id), date: String(r.last_date).slice(0, 10), status: null },
    ]);
    await autoArchiveInactive(userId, habits, spanRecords);
    const lt = lifetimes(habits, spanRecords);
    const dayRecs = new Map<number, RecordRow>(day.rows.map((r: any) => [Number(r.habit_id), {
      habit_id: Number(r.habit_id), date: String(r.date).slice(0, 10), status: r.status,
      value: r.value === null || r.value === undefined ? null : Number(r.value), variant: r.variant ?? null,
    }]));

    return habits
      .filter((h: any) => {
        const archived = Number(h.archived) === 1;
        if (!archived) return true;
        // Archived habits still appear on past days they were alive (history stays editable).
        const l = lt.get(Number(h.id));
        return targetDate < today && !!l && (!l.start || l.start <= targetDate) && (!!l.end && targetDate <= l.end);
      })
      .map((h: any) => {
        const rec = dayRecs.get(Number(h.id)) as (RecordRow & { variant?: string | null }) | undefined;
        const wr = weekRecs.get(Number(h.id)) ?? [];
        const o = outcome(h, rec, targetDate, lt.get(Number(h.id)), wr.filter(r => r.date <= targetDate));
        const l = lt.get(Number(h.id));
        const weekly = periodOf(h) === 'week';
        const amount = weekly ? weekAmount(h, wr) : null;
        return {
          ...h,
          kind: kindOf(h),
          goal: goalOf(h),
          period: periodOf(h),
          options: parseOptions(h.options),
          status: rec?.status ?? null,
          completed: o === 'done',
          value: rec?.value ?? null,
          variant: rec?.variant ?? null,
          week_amount: amount,
          week_done: weekly ? weekDone(h, amount!) : null,
          outcome: o,
          // Created after this day and never logged before it: shown, but not counted.
          started: !l?.start || l.start <= targetDate,
        };
      });
  };

  app.get('/api/habits', requireAuth, async (req: any, res) => {
    try {
      res.json(await habitsForDate(req.user.id, req.query.date as string | undefined, req.query.include_inactive === '1'));
    } catch (err) {
      console.error('GET /api/habits error:', err);
      res.status(500).json({ error: 'Failed to fetch habits' });
    }
  });

  app.get('/api/habits/archived', requireAuth, async (req: any, res) => {
    const result = await db.query(
      'SELECT * FROM habits WHERE archived = 1 AND user_id = $1 ORDER BY created_at DESC',
      [req.user.id]
    );
    res.json(result.rows);
  });

  app.post('/api/habits/:id/restore', requireAuth, async (req: any, res) => {
    const { id } = req.params;
    await db.query(
      `UPDATE habits SET archived = 0, archived_at = NULL, revived_at = $3 WHERE id = $1 AND user_id = $2`,
      [id, req.user.id, todayStr()]
    );
    res.json({ success: true });
  });

  app.post('/api/habits', requireAuth, async (req: any, res) => {
    const title = typeof req.body.title === 'string' ? req.body.title.trim() : '';
    const frequency = normalizeFrequency(req.body.frequency);
    const kind = normalizeKind(req.body.kind);
    const goal = normalizeGoal(req.body.goal, kind);
    const unit = normalizeUnit(req.body.unit);
    const period = normalizePeriod(req.body.period);
    const options = normalizeOptions(req.body.options);
    if (!title) return res.status(400).json({ error: 'Title is required' });
    if (title.length > 100) return res.status(400).json({ error: 'Title must be 100 characters or less' });

    try {
      // New habits go to the top of the list.
      const minResult = await db.query('SELECT MIN(sort_order) as min_order FROM habits WHERE user_id = $1', [req.user.id]);
      const sortOrder = Number(minResult.rows[0]?.min_order ?? 0) - 1;
      const result = await db.query(
        'INSERT INTO habits (user_id, title, frequency, sort_order, kind, goal, unit, period, options) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9) RETURNING id',
        [req.user.id, title, frequency, sortOrder, kind, goal, unit, period, options]
      );

      const newId = result.lastInsertRowid || result.rows[0]?.id;
      res.json({ id: newId, title, frequency, kind, goal: goalOf({ kind, goal }), unit, period, options: parseOptions(options), completed: false });
    } catch (error) {
      console.error('Database error during habit creation:', error);
      res.status(500).json({ error: 'Internal server error' });
    }
  });

  // One habit's full history (stats sheet), instead of downloading the whole export.
  app.get('/api/habits/:id/history', requireAuth, async (req: any, res) => {
    try {
      const own = await db.query('SELECT id FROM habits WHERE id = $1 AND user_id = $2', [req.params.id, req.user.id]);
      if (own.rows.length === 0) return res.status(404).json({ error: 'Habit not found' });
      const r = await db.query(
        'SELECT date, status, value, variant FROM completions WHERE habit_id = $1 AND user_id = $2 ORDER BY date',
        [req.params.id, req.user.id]);
      res.json(r.rows.map((x: any) => ({ date: String(x.date).slice(0, 10), status: x.status, value: x.value ?? null, variant: x.variant ?? null })));
    } catch (err) {
      console.error('History error:', err);
      res.status(500).json({ error: 'Failed to load history' });
    }
  });

  // Reorder: body { ids: [habitId, ...] } in the desired order.
  // Registered before /api/habits/:id so "order" isn't taken as an id.
  app.put('/api/habits/order', requireAuth, async (req: any, res) => {
    const ids: number[] = Array.isArray(req.body.ids) ? req.body.ids.map(Number).filter(Number.isInteger) : [];
    if (ids.length === 0 || ids.length > 500) return res.status(400).json({ error: 'ids must be a non-empty array' });
    try {
      const cases = ids.map((_, i) => `WHEN $${i + 2} THEN ${i}`).join(' ');
      const inList = ids.map((_, i) => `$${i + 2}`).join(', ');
      await db.query(
        `UPDATE habits SET sort_order = CASE id ${cases} ELSE sort_order END WHERE user_id = $1 AND id IN (${inList})`,
        [req.user.id, ...ids]
      );
      res.json({ success: true });
    } catch (err) {
      console.error('Reorder error:', err);
      res.status(500).json({ error: 'Failed to reorder habits' });
    }
  });

  app.put('/api/habits/:id', requireAuth, async (req: any, res) => {
    const title = typeof req.body.title === 'string' ? req.body.title.trim() : '';
    // Omitted frequency keeps the current schedule (COALESCE below).
    const frequency = req.body.frequency === undefined ? null : normalizeFrequency(req.body.frequency);
    const { id } = req.params;
    if (!title) return res.status(400).json({ error: 'Title is required' });
    if (title.length > 100) return res.status(400).json({ error: 'Title must be 100 characters or less' });

    try {
      const cur = (await db.query('SELECT * FROM habits WHERE id = $1 AND user_id = $2', [id, req.user.id])).rows[0];
      if (!cur) return res.status(404).json({ error: 'Habit not found' });
      // Omitted fields keep their current value.
      const kind = req.body.kind === undefined ? kindOf(cur) : normalizeKind(req.body.kind);
      const goal = req.body.goal === undefined ? (cur.goal ?? null) : normalizeGoal(req.body.goal, kind);
      const unit = req.body.unit === undefined ? (cur.unit ?? null) : normalizeUnit(req.body.unit);
      const period = req.body.period === undefined ? periodOf(cur) : normalizePeriod(req.body.period);
      const options = req.body.options === undefined ? (cur.options ?? null) : normalizeOptions(req.body.options);
      await db.query(
        'UPDATE habits SET title = $1, frequency = COALESCE($2, frequency), kind = $3, goal = $4, unit = $5, period = $6, options = $7 WHERE id = $8 AND user_id = $9',
        [title, frequency, kind, goal, unit, period, options, id, req.user.id]
      );
      // A new goal, type or period changes which logged values count as done.
      if (kind !== kindOf(cur) || goal !== (cur.goal ?? null) || period !== periodOf(cur)) {
        const recs = await db.query(
          "SELECT id, value, status FROM completions WHERE habit_id = $1 AND user_id = $2 AND status <> 'skipped'", [id, req.user.id]);
        for (const r of recs.rows) {
          const v = r.value === null || r.value === undefined ? (r.status === 'completed' || r.status === 'slipped' ? 1 : 0) : Number(r.value);
          const st = statusForValue({ kind, goal, period }, v);
          if (st === null) await db.query('DELETE FROM completions WHERE id = $1', [r.id]);
          else if (st !== r.status) await db.query('UPDATE completions SET status = $1 WHERE id = $2', [st, r.id]);
        }
      }
      res.json({ success: true });
    } catch (err) {
      console.error('PUT /api/habits/:id error:', err);
      res.status(500).json({ error: 'Failed to update habit' });
    }
  });

  app.delete('/api/habits/:id', requireAuth, async (req: any, res) => {
    const { id } = req.params;
    await db.query(
      `UPDATE habits SET archived = 1, archived_at = $1 WHERE id = $2 AND user_id = $3`,
      [todayStr(), id, req.user.id]
    );
    res.json({ success: true });
  });

  app.post('/api/habits/:id/skip', requireAuth, async (req: any, res) => {
    const { id } = req.params;
    const { date } = req.body;
    const targetDate = date || todayStr();

    const habitResult = await db.query(
      'SELECT id FROM habits WHERE id = $1 AND user_id = $2',
      [id, req.user.id]
    );
    if (habitResult.rows.length === 0) return res.status(404).json({ error: 'Habit not found' });

    const checkResult = await db.query(
      'SELECT id, status FROM completions WHERE habit_id = $1 AND date = $2 AND user_id = $3',
      [id, targetDate, req.user.id]
    );
    const existing = checkResult.rows[0];

    if (existing) {
      if (existing.status === 'skipped') {
        await db.query('DELETE FROM completions WHERE id = $1 AND user_id = $2', [existing.id, req.user.id]);
        return res.json({ status: null, completed: false });
      } else {
        await db.query(
          'UPDATE completions SET status = $1 WHERE id = $2 AND user_id = $3',
          ['skipped', existing.id, req.user.id]
        );
        return res.json({ status: 'skipped', completed: false });
      }
    }

    await db.query(
      'INSERT INTO completions (habit_id, user_id, date, status) VALUES ($1, $2, $3, $4)',
      [id, req.user.id, targetDate, 'skipped']
    );
    res.json({ status: 'skipped', completed: false });
  });

  // Shared write: set (or clear) one habit's record for a day.
  const writeRecord = async (userId: number, habitId: string | number, date: string, status: string | null, value: number | null, variant: string | null = null) => {
    const existing = (await db.query(
      'SELECT id FROM completions WHERE habit_id = $1 AND date = $2 AND user_id = $3', [habitId, date, userId])).rows[0];
    if (status === null) {
      if (existing) await db.query('DELETE FROM completions WHERE id = $1 AND user_id = $2', [existing.id, userId]);
    } else if (existing) {
      await db.query('UPDATE completions SET status = $1, value = $2, variant = $3 WHERE id = $4 AND user_id = $5', [status, value, variant, existing.id, userId]);
    } else {
      await db.query('INSERT INTO completions (habit_id, user_id, date, status, value, variant) VALUES ($1, $2, $3, $4, $5, $6)', [habitId, userId, date, status, value, variant]);
    }
  };

  const validDate = (d: unknown) => (typeof d === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(d) ? d : todayStr());

  // Tap: build habit → done / not done (numeric: jumps to the goal); avoid habit → slip / clean.
  app.post('/api/habits/:id/toggle', requireAuth, async (req: any, res) => {
    const { id } = req.params;
    const targetDate = validDate(req.body?.date);
    try {
      const habit = (await db.query('SELECT * FROM habits WHERE id = $1 AND user_id = $2', [id, req.user.id])).rows[0];
      if (!habit) return res.status(404).json({ error: 'Habit not found' });
      const existing = (await db.query(
        'SELECT status, value, variant FROM completions WHERE habit_id = $1 AND date = $2 AND user_id = $3', [id, targetDate, req.user.id])).rows[0];
      const variant = normalizeVariant(req.body?.variant);
      const weekly = periodOf(habit) === 'week';
      let status: string | null, value: number | null;
      if (kindOf(habit) === 'avoid') {
        const slipped = existing?.status === 'slipped';
        status = slipped ? null : 'slipped';
        // Weekly max: each slip day adds one to the week.
        value = slipped ? null : (weekly ? null : goalOf(habit) + 1);
      } else {
        const done = existing?.status === 'completed';
        // Picking a different variant on a done day switches it instead of undoing.
        const switchVariant = done && variant !== null && variant !== (existing?.variant ?? null);
        status = done && !switchVariant ? null : 'completed';
        value = status === null ? null : switchVariant ? existing.value : (habit.goal && !weekly ? goalOf(habit) : null);
      }
      await writeRecord(req.user.id, id, targetDate, status, value, status === null ? null : variant);
      res.json({ status, value, variant: status === null ? null : variant,
        completed: kindOf(habit) === 'avoid' ? status !== 'slipped' : status === 'completed' });
    } catch (err) {
      console.error('Toggle error:', err);
      res.status(500).json({ error: 'Failed to update habit' });
    }
  });

  // Numeric habits: set the logged amount for a day (pages, glasses, times…).
  app.post('/api/habits/:id/value', requireAuth, async (req: any, res) => {
    const { id } = req.params;
    const targetDate = validDate(req.body?.date);
    const raw = Number(req.body?.value);
    if (!Number.isFinite(raw) || raw < 0 || raw > 1000000) return res.status(400).json({ error: 'Invalid value' });
    const value = Math.round(raw);
    try {
      const habit = (await db.query('SELECT * FROM habits WHERE id = $1 AND user_id = $2', [id, req.user.id])).rows[0];
      if (!habit) return res.status(404).json({ error: 'Habit not found' });
      const status = value === 0 && kindOf(habit) === 'avoid' ? null : statusForValue(habit, value);
      await writeRecord(req.user.id, id, targetDate, status, status === null ? null : value,
        status === null ? null : normalizeVariant(req.body?.variant));
      res.json({ status, value: status === null ? null : value, completed: kindOf(habit) === 'avoid' ? status !== 'slipped' : status === 'completed' });
    } catch (err) {
      console.error('Value error:', err);
      res.status(500).json({ error: 'Failed to update habit' });
    }
  });

  // Stats for any user (own Trends screen and friends' views).
  const buildStats = async (userId: number) => {
    const { habits, records } = await loadUserData(userId);
    const days = summarizeDays(habits, records);
    const due = days.reduce((a, d) => a + d.total, 0);
    const done = days.reduce((a, d) => a + d.count, 0);

    // Current streak: consecutive days (ending today or yesterday) with ≥1 done habit.
    const active = new Set(days.filter(d => d.count > 0).map(d => d.date));
    const shift = (d: string, n: number) => new Date(new Date(`${d}T00:00:00Z`).getTime() + n * 86400000).toISOString().slice(0, 10);
    let cursor = todayStr();
    if (!active.has(cursor)) cursor = shift(cursor, -1);
    let currentStreak = 0;
    while (active.has(cursor)) { currentStreak++; cursor = shift(cursor, -1); }

    return {
      heatmap: days,
      totalHabits: habits.filter((h: any) => Number(h.archived) !== 1).length,
      activeHabitsPerMonth: [],
      completionRate: due > 0 ? Math.round((done / due) * 100) : 0,
      currentStreak,
    };
  };

  app.get('/api/stats', requireAuth, async (req: any, res) => {
    try {
      res.json(await buildStats(req.user.id));
    } catch (err) {
      console.error('GET /api/stats error:', err);
      res.status(500).json({ error: 'Failed to load stats' });
    }
  });

  app.post('/api/reset', requireAuth, async (req: any, res) => {
    await db.query('DELETE FROM completions WHERE user_id = $1', [req.user.id]);
    await db.query('DELETE FROM habits WHERE user_id = $1', [req.user.id]);
    res.json({ success: true });
  });

  app.get('/api/export', requireAuth, async (req: any, res) => {
    try {
      const result = await db.query(
        `SELECT h.title, c.date, c.status, c.value
         FROM completions c
         JOIN habits h ON c.habit_id = h.id
         WHERE c.user_id = $1
         ORDER BY c.date DESC, h.title ASC`,
        [req.user.id]
      );

      const today = new Date().toISOString().slice(0, 10);
      const lines = ['Habit Title,Date,Status,Value'];
      for (const row of result.rows) {
        const title = String(row.title).replace(/"/g, '""');
        lines.push(`"${title}",${row.date},${row.status},${row.value ?? ''}`);
      }

      res.setHeader('Content-Type', 'text/csv; charset=utf-8');
      res.setHeader('Content-Disposition', `attachment; filename="monohabit_export_${today}.csv"`);
      res.send(lines.join('\n'));
    } catch (err) {
      console.error('Export error:', err);
      res.status(500).json({ error: 'Export failed' });
    }
  });

  app.post('/api/seed', requireAuth, async (req: any, res) => {
    await db.query('DELETE FROM completions WHERE user_id = $1', [req.user.id]);
    await db.query('DELETE FROM habits WHERE user_id = $1', [req.user.id]);

    const habitTitles = ['Drink 2L Water', 'Read 30 mins', 'Meditate', 'No Sugar', 'Run 5km'];
    const habitIds: number[] = [];

    for (const title of habitTitles) {
      const result = await db.query(
        'INSERT INTO habits (user_id, title, frequency) VALUES ($1, $2, $3) RETURNING id',
        [req.user.id, title, 'daily']
      );
      habitIds.push(result.lastInsertRowid as number || result.rows[0]?.id);
    }

    // Build all rows in memory, then insert in chunks to stay under SQLite's 999 parameter limit
    const rows: [number, number, string, string][] = [];
    const start = new Date('2026-01-01');
    const end = new Date();
    end.setHours(0, 0, 0, 0);

    const current = new Date(start);
    while (current <= end) {
      const dateStr = current.toISOString().split('T')[0];
      for (let i = 0; i < habitIds.length; i++) {
        const status = Math.random() > (i === 0 ? 0.2 : 0.5) ? 'completed' : 'skipped';
        rows.push([habitIds[i], req.user.id, dateStr, status]);
      }
      current.setDate(current.getDate() + 1);
    }

    // 50 rows × 4 params = 200 params per chunk, well within SQLite's 999 limit
    const CHUNK_SIZE = 50;
    for (let i = 0; i < rows.length; i += CHUNK_SIZE) {
      const chunk = rows.slice(i, i + CHUNK_SIZE);
      const placeholders = chunk.map((_, j) => `($${j * 4 + 1}, $${j * 4 + 2}, $${j * 4 + 3}, $${j * 4 + 4})`);
      await db.query(
        `INSERT INTO completions (habit_id, user_id, date, status) VALUES ${placeholders.join(', ')}`,
        chunk.flat()
      );
    }

    res.json({ success: true });
  });

  app.post('/api/import', requireAuth, async (req: any, res) => {
    const { data } = req.body;
    if (!Array.isArray(data)) return res.status(400).json({ error: 'Invalid data format' });

    try {
      const userId = req.user.id;

      // 1. Normalize all rows up front
      const validItems = (data as any[])
        .filter(item => item.title && item.date)
        .map(item => {
          const title = String(item.title).trim().slice(0, 100);
          if (!title) return null;
          const status: string = item.status === 'skipped' ? 'skipped'
            : item.status === 'completed' ? 'completed'
            : item.completed !== false ? 'completed' : 'skipped';
          return { title, date: String(item.date), status };
        })
        .filter(Boolean) as { title: string; date: string; status: string }[];

      if (validItems.length === 0) {
        return res.status(400).json({ error: 'No valid data found. CSV must have "Date" and "Habit Title" columns.' });
      }

      // 2. One query to find all existing habits with matching titles
      const uniqueTitles = [...new Set(validItems.map(i => i.title))];
      const titleParams = uniqueTitles.map((_, i) => `$${i + 2}`).join(', ');
      const existingHabits = await db.query(
        `SELECT id, title, created_at FROM habits WHERE user_id = $1 AND title IN (${titleParams})`,
        [userId, ...uniqueTitles]
      );
      const habitMap = new Map<string, number>(existingHabits.rows.map((h: any) => [h.title, Number(h.id)]));

      // Build a map of title → earliest date in this CSV (used as created_at for new habits,
      // and to backfill created_at for existing habits whose stored date is too late)
      const earliestDateByTitle = new Map<string, string>();
      for (const item of validItems) {
        const cur = earliestDateByTitle.get(item.title);
        if (!cur || item.date < cur) earliestDateByTitle.set(item.title, item.date);
      }

      // 3. Insert missing habits using earliest CSV date as created_at
      for (const title of uniqueTitles.filter(t => !habitMap.has(t))) {
        const createdAt = earliestDateByTitle.get(title) ?? todayStr();
        const result = await db.query(
          'INSERT INTO habits (user_id, title, frequency, created_at) VALUES ($1, $2, $3, $4) RETURNING id',
          [userId, title, 'daily', createdAt]
        );
        const newId = Number(result.lastInsertRowid ?? result.rows[0]?.id);
        habitMap.set(title, newId);
      }

      // Backfill created_at for existing habits if the CSV shows an earlier date
      for (const h of existingHabits.rows) {
        const storedDate = h.created_at ? new Date(h.created_at).toISOString().slice(0, 10) : todayStr();
        const csvEarliest = earliestDateByTitle.get(h.title);
        if (csvEarliest && csvEarliest < storedDate) {
          await db.query(
            'UPDATE habits SET created_at = $1 WHERE id = $2',
            [csvEarliest, Number(h.id)]
          );
        }
      }

      // 4. One query to fetch all relevant existing completions
      const allHabitIds = [...habitMap.values()];
      const allDates = [...new Set(validItems.map(i => i.date))];
      const habitIdParams = allHabitIds.map((_, i) => `$${i + 2}`).join(', ');
      const dateParams = allDates.map((_, i) => `$${allHabitIds.length + i + 2}`).join(', ');
      const existingResult = await db.query(
        `SELECT id, habit_id, date, status FROM completions
         WHERE user_id = $1 AND habit_id IN (${habitIdParams}) AND date IN (${dateParams})`,
        [userId, ...allHabitIds, ...allDates]
      );
      const existingMap = new Map<string, { id: number; status: string }>(
        existingResult.rows.map((c: any) => [`${c.habit_id}:${c.date}`, { id: Number(c.id), status: c.status }])
      );

      // 5. Categorize rows: new inserts vs status updates
      const toInsert: { habitId: number; date: string; status: string }[] = [];
      const toUpdate: { id: number; status: string }[] = [];
      const seenKeys = new Set<string>();

      for (const item of validItems) {
        const habitId = habitMap.get(item.title);
        if (!habitId) continue;
        const key = `${habitId}:${item.date}`;
        if (seenKeys.has(key)) continue; // dedupe same habit+date in CSV
        seenKeys.add(key);

        const existing = existingMap.get(key);
        if (!existing) {
          toInsert.push({ habitId, date: item.date, status: item.status });
        } else if (existing.status !== item.status) {
          toUpdate.push({ id: existing.id, status: item.status });
        }
      }

      // 6. Bulk INSERT in a single query
      if (toInsert.length > 0) {
        const valueRows = toInsert.map((_, i) => `($${i * 4 + 1}, $${i * 4 + 2}, $${i * 4 + 3}, $${i * 4 + 4})`).join(', ');
        const params = toInsert.flatMap(r => [r.habitId, userId, r.date, r.status]);
        await db.query(
          `INSERT INTO completions (habit_id, user_id, date, status) VALUES ${valueRows}`,
          params
        );
      }

      // 7. Updates (typically few — only when re-importing changed statuses)
      for (const u of toUpdate) {
        await db.query('UPDATE completions SET status = $1 WHERE id = $2', [u.status, u.id]);
      }

      // 8. Backfill archived_at for archived habits that still have NULL archived_at.
      //    Use their last completion date as the best estimate of when they stopped.
      await db.query(`
        UPDATE habits SET archived_at = (
          SELECT MAX(date) FROM completions WHERE habit_id = habits.id
        ) WHERE user_id = $1 AND archived = 1 AND archived_at IS NULL
      `, [userId]);

      res.json({ success: true, count: toInsert.length + toUpdate.length });
    } catch (error) {
      console.error('Import error:', error);
      res.status(500).json({ error: 'Failed to import data' });
    }
  });

  // Day detail: all completions for a specific date (including archived habits)
  app.get('/api/completions/:date', requireAuth, async (req: any, res) => {
    const { date } = req.params;
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) {
      return res.status(400).json({ error: 'Invalid date format' });
    }
    try {
      const habits = await habitsForDate(req.user.id, date);
      const counted = habits.filter((h: any) => h.outcome === 'done' || h.outcome === 'missed' || h.outcome === 'skipped');
      const order = { done: 0, missed: 1, skipped: 2 } as Record<string, number>;
      counted.sort((a: any, b: any) => order[a.outcome] - order[b.outcome] || String(a.title).localeCompare(String(b.title)));
      const done = counted.filter((h: any) => h.outcome === 'done').length;
      const total = counted.filter((h: any) => h.outcome !== 'skipped').length;
      res.json({
        // status kept for older clients: completed | skipped | missed | slipped
        completions: counted.map((h: any) => ({
          title: h.title, kind: h.kind, value: h.value, goal: h.goal, unit: h.unit ?? null, outcome: h.outcome,
          status: h.outcome === 'done' ? 'completed' : h.outcome === 'skipped' ? 'skipped' : (h.kind === 'avoid' ? 'slipped' : 'missed'),
        })),
        monthTotal: total,
        dayTotal: total,
        done,
      });
    } catch (err) {
      console.error('GET /api/completions/:date error:', err);
      res.status(500).json({ error: 'Failed to fetch completions' });
    }
  });

  // --- Friends ---
  // Invite link: one stable token per user. Whoever accepts it becomes a mutual
  // friend: both can see each other's day, trends and stats (read-only).
  const displayName = (u: any) => u?.name || String(u?.email || 'Friend').split('@')[0];

  const areFriends = async (a: number, b: number) =>
    (await db.query('SELECT 1 FROM friendships WHERE user_id = $1 AND friend_id = $2', [a, b])).rows.length > 0;

  app.post('/api/friends/invite', requireAuth, async (req: any, res) => {
    try {
      let r = await db.query('SELECT token FROM invites WHERE user_id = $1', [req.user.id]);
      let token = r.rows[0]?.token;
      if (!token) {
        token = randomBytes(9).toString('base64url');
        await db.query('INSERT INTO invites (token, user_id) VALUES ($1, $2)', [token, req.user.id]);
      }
      const host = req.headers['x-forwarded-host'] || req.headers.host || 'mono-habits.vercel.app';
      res.json({ token, url: `https://${host}/f/${token}` });
    } catch (err) {
      console.error('Invite error:', err);
      res.status(500).json({ error: 'Could not create invite' });
    }
  });

  // Public: who sent this invite (for the landing page / confirm sheet).
  app.get('/api/friends/invite/:token', async (req, res) => {
    const r = await db.query('SELECT u.name, u.email FROM invites i JOIN users u ON u.id = i.user_id WHERE i.token = $1', [req.params.token]);
    if (!r.rows[0]) return res.status(404).json({ error: 'Invite not found' });
    res.json({ name: displayName(r.rows[0]) });
  });

  app.post('/api/friends/accept', requireAuth, async (req: any, res) => {
    const token = typeof req.body?.token === 'string' ? req.body.token : '';
    try {
      const r = await db.query('SELECT user_id FROM invites WHERE token = $1', [token]);
      const inviter = r.rows[0]?.user_id;
      if (!inviter) return res.status(404).json({ error: 'Invite not found' });
      if (Number(inviter) === Number(req.user.id)) return res.status(400).json({ error: "That's your own invite link" });
      const blocked = await db.query(
        'SELECT 1 FROM blocks WHERE (blocker_id = $1 AND blocked_id = $2) OR (blocker_id = $2 AND blocked_id = $1)', [req.user.id, inviter]);
      if (blocked.rows.length) return res.status(403).json({ error: 'This invite is no longer available' });
      for (const [a, b] of [[req.user.id, inviter], [inviter, req.user.id]]) {
        if (!(await areFriends(a, b))) await db.query('INSERT INTO friendships (user_id, friend_id) VALUES ($1, $2)', [a, b]);
      }
      const u = await db.query('SELECT name, email FROM users WHERE id = $1', [inviter]);
      res.json({ success: true, friend: { id: Number(inviter), name: displayName(u.rows[0]) } });
    } catch (err) {
      console.error('Accept invite error:', err);
      res.status(500).json({ error: 'Could not accept invite' });
    }
  });

  // Friends with a compact summary for the list.
  app.get('/api/friends', requireAuth, async (req: any, res) => {
    try {
      const date = (req.query.date as string) || todayStr();
      const r = await db.query(
        'SELECT u.id, u.name, u.email FROM friendships f JOIN users u ON u.id = f.friend_id WHERE f.user_id = $1 ORDER BY u.name, u.email',
        [req.user.id]);
      const friends = await Promise.all(r.rows.map(async (u: any) => {
        const [stats, habits] = await Promise.all([buildStats(u.id), habitsForDate(u.id, date, false)]);
        const due = habits.filter((h: any) => h.outcome === 'done' || h.outcome === 'missed');
        const last7 = Array.from({ length: 7 }, (_, k) => {
          const d = new Date(new Date(`${date}T00:00:00Z`).getTime() - (6 - k) * 86400000).toISOString().slice(0, 10);
          const day = stats.heatmap.find((x: any) => String(x.date) === d);
          return day ? Math.min(1, day.count / Math.max(day.total, 1)) : 0;
        });
        return {
          id: Number(u.id), name: displayName(u),
          today: { done: due.filter((h: any) => h.outcome === 'done').length, total: due.length },
          currentStreak: stats.currentStreak, completionRate: stats.completionRate, last7,
        };
      }));
      res.json(friends);
    } catch (err) {
      console.error('GET /api/friends error:', err);
      res.status(500).json({ error: 'Failed to load friends' });
    }
  });

  // A friend's full picture: today's habits + heatmap (read-only).
  app.get('/api/friends/:id', requireAuth, async (req: any, res) => {
    const friendId = Number(req.params.id);
    if (!(await areFriends(req.user.id, friendId))) return res.status(404).json({ error: 'Not a friend' });
    try {
      const date = (req.query.date as string) || todayStr();
      const [u, stats, habits, week] = await Promise.all([
        db.query('SELECT name, email FROM users WHERE id = $1', [friendId]),
        buildStats(friendId), habitsForDate(friendId, date, false), weekGrid(friendId, date)]);
      res.json({
        id: friendId, name: displayName(u.rows[0]), stats, week,
        habits: habits.map((h: any) => ({ id: h.id, title: h.title, frequency: h.frequency, status: h.status,
          kind: h.kind, goal: h.goal, unit: h.unit ?? null, value: h.value, outcome: h.outcome, started: h.started,
          period: h.period, week_amount: h.week_amount, week_done: h.week_done, variant: h.variant })),
      });
    } catch (err) {
      console.error('GET /api/friends/:id error:', err);
      res.status(500).json({ error: 'Failed to load friend' });
    }
  });

  // A user's last 7 days (ending `date`), one row per active habit: done / missed / skipped / off.
  const weekGrid = async (userId: number, date: string) => {
    const { habits, records } = await loadUserData(userId);
    const lt = lifetimes(habits, records);
    const days = Array.from({ length: 7 }, (_, k) => shiftDate(date, k - 6));
    const byKey = new Map(records.map(r => [`${r.habit_id}|${r.date}`, r]));
    const rows = (habits as any[])
      .filter(h => Number(h.archived) !== 1)
      .map(h => ({
        id: Number(h.id), title: h.title, kind: kindOf(h), period: periodOf(h),
        days: days.map(d => {
          const monday = weekStart(d);
          const wr = periodOf(h) === 'week' ? records.filter(r => r.habit_id === Number(h.id) && r.date >= monday && r.date <= d) : undefined;
          return outcome(h, byKey.get(`${h.id}|${d}`), d, lt.get(Number(h.id)), wr);
        }),
      }));
    return { days, habits: rows };
  };

  // --- Punches: a cheeky prewritten push to a friend ---
  // Allowed only once you've done at least half of your own day, and once per friend every 2 hours.
  const PUNCH_COOLDOWN_MS = 2 * 60 * 60 * 1000;
  const toMillis = (v: unknown) => {
    if (v instanceof Date) return v.getTime();
    const s = String(v ?? '');
    return Date.parse(/[zZ]|[+-]\d\d:?\d\d$/.test(s) ? s : `${s.replace(' ', 'T')}Z`);
  };
  const ownProgress = async (userId: number, date: string) => {
    const habits = await habitsForDate(userId, date, false);
    const due = habits.filter((h: any) => h.outcome === 'done' || h.outcome === 'missed');
    return { done: due.filter((h: any) => h.outcome === 'done').length, total: due.length };
  };

  app.post('/api/devices', requireAuth, async (req: any, res) => {
    const token = typeof req.body?.token === 'string' ? req.body.token.trim() : '';
    if (!/^[0-9a-f]{32,200}$/i.test(token)) return res.status(400).json({ error: 'Invalid token' });
    const env = req.body?.env === 'development' ? 'development' : 'production';
    const lang = typeof req.body?.lang === 'string' ? req.body.lang.slice(0, 8) : null;
    try {
      await db.query('DELETE FROM devices WHERE token = $1', [token]);
      await db.query('INSERT INTO devices (token, user_id, env, lang) VALUES ($1, $2, $3, $4)', [token, req.user.id, env, lang]);
      res.json({ success: true });
    } catch (err) {
      console.error('Device register error:', err);
      res.status(500).json({ error: 'Could not register device' });
    }
  });

  app.delete('/api/devices', requireAuth, async (req: any, res) => {
    const token = typeof req.body?.token === 'string' ? req.body.token.trim() : '';
    await db.query('DELETE FROM devices WHERE token = $1 AND user_id = $2', [token, req.user.id]);
    res.json({ success: true });
  });

  app.post('/api/friends/:id/punch', requireAuth, async (req: any, res) => {
    const friendId = Number(req.params.id);
    const key = String(req.body?.message || '') as PunchKey;
    if (!PUNCH_KEYS.includes(key)) return res.status(400).json({ error: 'Unknown message' });
    if (!(await areFriends(req.user.id, friendId))) return res.status(404).json({ error: 'Not a friend' });
    try {
      const date = validDate(req.body?.date);
      const mine = await ownProgress(req.user.id, date);
      if (mine.total === 0 || mine.done * 2 < mine.total) {
        return res.status(403).json({ error: 'Do half of your own habits first', code: 'not_earned', done: mine.done, total: mine.total });
      }
      const last = (await db.query('SELECT created_at FROM punches WHERE from_id = $1 AND to_id = $2 ORDER BY id DESC LIMIT 1',
        [req.user.id, friendId])).rows[0];
      const since = last ? Date.now() - toMillis(last.created_at) : Infinity;
      if (since < PUNCH_COOLDOWN_MS) {
        return res.status(429).json({ error: 'You already punched them recently', code: 'cooldown', retryInMinutes: Math.ceil((PUNCH_COOLDOWN_MS - since) / 60000) });
      }
      await db.query('INSERT INTO punches (from_id, to_id, message) VALUES ($1, $2, $3)', [req.user.id, friendId, key]);
      const me = (await db.query('SELECT name, email FROM users WHERE id = $1', [req.user.id])).rows[0];
      let delivered = 0;
      if (pushConfigured()) {
        const devices = (await db.query('SELECT token, env, lang FROM devices WHERE user_id = $1', [friendId])).rows;
        const results = await Promise.all(devices.map((d: any) =>
          sendPush(d.token, d.env, punchText(key, displayName(me), d.lang), { punch: key, from: Number(req.user.id) })));
        for (const r of results) {
          if (r.ok) delivered++;
          if (r.gone) await db.query('DELETE FROM devices WHERE token = $1', [r.token]);
        }
      }
      res.json({ success: true, delivered });
    } catch (err) {
      console.error('Punch error:', err);
      res.status(500).json({ error: 'Could not send punch' });
    }
  });

  // Punches you haven't seen yet (shown in the app; also the fallback when push is off).
  app.get('/api/punches', requireAuth, async (req: any, res) => {
    try {
      const r = await db.query(
        'SELECT p.id, p.message, p.created_at, u.id as from_id, u.name, u.email FROM punches p JOIN users u ON u.id = p.from_id WHERE p.to_id = $1 AND p.seen = 0 ORDER BY p.id DESC LIMIT 20',
        [req.user.id]);
      if (r.rows.length) await db.query('UPDATE punches SET seen = 1 WHERE to_id = $1 AND seen = 0', [req.user.id]);
      const lang = String(req.headers['accept-language'] || 'en');
      res.json(r.rows.map((p: any) => ({
        id: Number(p.id), fromId: Number(p.from_id), from: displayName(p), message: p.message,
        text: PUNCH_KEYS.includes(p.message) ? punchText(p.message, displayName(p), lang) : '👊',
        createdAt: new Date(toMillis(p.created_at)).toISOString(),
      })));
    } catch (err) {
      console.error('Punches error:', err);
      res.status(500).json({ error: 'Failed to load punches' });
    }
  });

  // Block (and optionally report) a friend: ends the friendship both ways, stops
  // punches and re-friending. Reports are stored and emailed to the operator.
  app.post('/api/friends/:id/block', requireAuth, async (req: any, res) => {
    const otherId = Number(req.params.id);
    if (!Number.isInteger(otherId) || otherId === Number(req.user.id)) return res.status(400).json({ error: 'Invalid user' });
    const report = req.body?.report === true;
    const reason = typeof req.body?.reason === 'string' ? req.body.reason.trim().slice(0, 500) : '';
    try {
      const other = (await db.query('SELECT id, name, email FROM users WHERE id = $1', [otherId])).rows[0];
      if (!other) return res.status(404).json({ error: 'User not found' });
      await db.query('DELETE FROM friendships WHERE (user_id = $1 AND friend_id = $2) OR (user_id = $2 AND friend_id = $1)', [req.user.id, otherId]);
      await db.query('DELETE FROM punches WHERE from_id = $1 AND to_id = $2', [otherId, req.user.id]);
      await db.query('DELETE FROM blocks WHERE blocker_id = $1 AND blocked_id = $2', [req.user.id, otherId]);
      await db.query('INSERT INTO blocks (blocker_id, blocked_id) VALUES ($1, $2)', [req.user.id, otherId]);
      if (report) {
        await db.query('INSERT INTO reports (reporter_id, reported_id, reason) VALUES ($1, $2, $3)', [req.user.id, otherId, reason || null]);
        const me = (await db.query('SELECT email FROM users WHERE id = $1', [req.user.id])).rows[0];
        const habits = (await db.query('SELECT title FROM habits WHERE user_id = $1 AND archived = 0', [otherId])).rows.map((h: any) => h.title);
        await sendReportEmail(`Reporter: #${req.user.id} ${me?.email ?? ''}\nReported: #${otherId} ${other.email} (${displayName(other)})\nReason: ${reason || '(none)'}\nTheir habit names: ${habits.join(' | ')}\n\nThe reporter has blocked them. Review within 24 h.`);
      }
      res.json({ success: true });
    } catch (err) {
      console.error('Block error:', err);
      res.status(500).json({ error: 'Could not block' });
    }
  });

  app.delete('/api/friends/:id', requireAuth, async (req: any, res) => {
    const friendId = Number(req.params.id);
    await db.query('DELETE FROM friendships WHERE (user_id = $1 AND friend_id = $2) OR (user_id = $2 AND friend_id = $1)', [req.user.id, friendId]);
    res.json({ success: true });
  });

  // --- Milestones API ---
  app.get('/api/milestones', requireAuth, async (req: any, res) => {
    try {
      const nodesResult = await db.query('SELECT * FROM milestones WHERE user_id = $1', [req.user.id]);
      const edgesResult = await db.query('SELECT * FROM milestone_edges WHERE user_id = $1', [req.user.id]);
      res.json({ nodes: nodesResult.rows, edges: edgesResult.rows });
    } catch (error) {
      console.error('Failed to fetch milestones:', error);
      res.status(500).json({ error: 'Failed to fetch milestones' });
    }
  });

  app.post('/api/milestones', requireAuth, async (req: any, res) => {
    const title = typeof req.body.title === 'string' ? req.body.title.trim() : '';
    const { x, y, status } = req.body;
    if (!title) return res.status(400).json({ error: 'Title is required' });
    if (title.length > 100) return res.status(400).json({ error: 'Title must be 100 characters or less' });
    if (typeof x !== 'number' || typeof y !== 'number') return res.status(400).json({ error: 'x and y must be numbers' });
    const resolvedStatus = VALID_MILESTONE_STATUSES.has(status) ? status : 'locked';

    try {
      const result = await db.query(
        'INSERT INTO milestones (user_id, title, x, y, status) VALUES ($1, $2, $3, $4, $5) RETURNING id',
        [req.user.id, title, x, y, resolvedStatus]
      );
      const id = result.lastInsertRowid || result.rows[0]?.id;
      res.json({ id, user_id: req.user.id, title, x, y, status: resolvedStatus });
    } catch (error) {
      console.error('Failed to create milestone:', error);
      res.status(500).json({ error: 'Failed to create milestone' });
    }
  });

  app.put('/api/milestones/:id', requireAuth, async (req: any, res) => {
    const { id } = req.params;
    const title = typeof req.body.title === 'string' ? req.body.title.trim() : '';
    const { x, y, status } = req.body;
    if (!title) return res.status(400).json({ error: 'Title is required' });
    if (title.length > 100) return res.status(400).json({ error: 'Title must be 100 characters or less' });
    if (typeof x !== 'number' || typeof y !== 'number') return res.status(400).json({ error: 'x and y must be numbers' });
    if (status !== undefined && !VALID_MILESTONE_STATUSES.has(status)) {
      return res.status(400).json({ error: 'Invalid status. Must be locked, active, or completed' });
    }

    try {
      await db.query(
        'UPDATE milestones SET title = $1, x = $2, y = $3, status = $4 WHERE id = $5 AND user_id = $6',
        [title, x, y, status, id, req.user.id]
      );
      res.json({ success: true });
    } catch (error) {
      console.error('Failed to update milestone:', error);
      res.status(500).json({ error: 'Failed to update milestone' });
    }
  });

  app.delete('/api/milestones/:id', requireAuth, async (req: any, res) => {
    const { id } = req.params;
    try {
      await db.query('DELETE FROM milestones WHERE id = $1 AND user_id = $2', [id, req.user.id]);
      res.json({ success: true });
    } catch (error) {
      console.error('Failed to delete milestone:', error);
      res.status(500).json({ error: 'Failed to delete milestone' });
    }
  });

  app.post('/api/milestones/edges', requireAuth, async (req: any, res) => {
    const { from_id, to_id } = req.body;
    if (!from_id || !to_id) return res.status(400).json({ error: 'from_id and to_id are required' });

    try {
      const result = await db.query(
        'INSERT INTO milestone_edges (user_id, from_id, to_id) VALUES ($1, $2, $3) RETURNING id',
        [req.user.id, from_id, to_id]
      );
      const id = result.lastInsertRowid || result.rows[0]?.id;
      res.json({ id, user_id: req.user.id, from_id, to_id });
    } catch (error) {
      console.error('Failed to create edge:', error);
      res.status(500).json({ error: 'Failed to create edge' });
    }
  });

  app.delete('/api/milestones/edges/:id', requireAuth, async (req: any, res) => {
    const { id } = req.params;
    try {
      await db.query('DELETE FROM milestone_edges WHERE id = $1 AND user_id = $2', [id, req.user.id]);
      res.json({ success: true });
    } catch (error) {
      console.error('Failed to delete edge:', error);
      res.status(500).json({ error: 'Failed to delete edge' });
    }
  });

  return app;
};
