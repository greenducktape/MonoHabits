import express from 'express';
import path from 'path';
import { fileURLToPath } from 'url';
import cookieParser from 'cookie-parser';
import jwt from 'jsonwebtoken';
import bcrypt from 'bcryptjs';
import { randomBytes } from 'crypto';
import { getDb } from './db.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

// Require JWT_SECRET in production
if (process.env.NODE_ENV === 'production' && !process.env.JWT_SECRET) {
  throw new Error('JWT_SECRET environment variable is required in production');
}
const JWT_SECRET = process.env.JWT_SECRET || 'super-secret-key-for-dev';

// Date utility
const todayStr = () => new Date().toISOString().split('T')[0];

// Simple in-memory rate limiter
const rateLimitStore = new Map<string, { count: number; resetAt: number }>();
const rateLimit = (maxRequests: number, windowMs: number) => (req: any, res: any, next: any) => {
  const ip = (req.ip || req.socket?.remoteAddress || 'unknown') as string;
  const key = `${req.path}:${ip}`;
  const now = Date.now();
  const entry = rateLimitStore.get(key);
  if (!entry || now > entry.resetAt) {
    rateLimitStore.set(key, { count: 1, resetAt: now + windowMs });
    return next();
  }
  entry.count++;
  if (entry.count > maxRequests) {
    return res.status(429).json({ error: 'Too many requests, please try again later' });
  }
  next();
};

// Middleware to authenticate user
const requireAuth = (req: any, res: any, next: any) => {
  let token = req.cookies.auth_token;
  if (!token && req.headers.authorization?.startsWith('Bearer ')) {
    token = req.headers.authorization.split(' ')[1];
  }
  if (!token) return res.status(401).json({ error: 'Unauthorized' });
  try {
    req.user = jwt.verify(token, JWT_SECRET);
    next();
  } catch {
    res.status(401).json({ error: 'Invalid token' });
  }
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

// Whether a habit with this frequency is scheduled on a YYYY-MM-DD date.
const isDueOn = (frequency: unknown, date: string): boolean => {
  if (typeof frequency !== 'string' || !frequency.startsWith('weekly:')) return true;
  const dow = new Date(`${date}T00:00:00Z`).getUTCDay(); // 0 = Sun
  const iso = dow === 0 ? 7 : dow;
  return frequency.slice(7).split(',').map(Number).includes(iso);
};

// Weekly-scheduled habits per month, so unscheduled days can be taken out of
// the month's denominator.
const WEEKLY_HABITS_PER_MONTH_SQL = `SELECT DISTINCT SUBSTR(c.date, 1, 7) as month, c.habit_id, h.frequency
  FROM completions c JOIN habits h ON c.habit_id = h.id
  WHERE c.user_id = $1 AND h.frequency LIKE 'weekly:%'`;

const VALID_MILESTONE_STATUSES = new Set(['locked', 'active', 'completed']);

export const createApp = async () => {
  const app = express();
  const db = await getDb();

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

  app.post('/api/auth/reset-password', authRateLimit, async (req, res) => {
    const { email, recoveryCode, newPassword } = req.body;
    if (!email || !recoveryCode || !newPassword) {
      return res.status(400).json({ error: 'Email, recovery code, and new password are required' });
    }
    if (typeof newPassword !== 'string' || newPassword.length < 8) {
      return res.status(400).json({ error: 'Password must be at least 8 characters' });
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
      await db.query('DELETE FROM milestone_edges WHERE user_id = $1', [user.id]);
      await db.query('DELETE FROM milestones WHERE user_id = $1', [user.id]);
      await db.query('DELETE FROM completions WHERE user_id = $1', [user.id]);
      await db.query('DELETE FROM habits WHERE user_id = $1', [user.id]);
      await db.query('DELETE FROM users WHERE id = $1', [user.id]);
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

  app.get('/api/habits', requireAuth, async (req: any, res) => {
    try {
      const today = todayStr();
      // Clients send their *local* date. Allow up to one day ahead of UTC so
      // users east of UTC (e.g. Europe just after midnight) get their real "today".
      const tomorrowUtc = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString().split('T')[0];
      const rawDate = req.query.date as string | undefined;
      const targetDate = (rawDate && /^\d{4}-\d{2}-\d{2}$/.test(rawDate) && rawDate <= tomorrowUtc)
        ? rawDate
        : today;

      // Run all 4 queries in parallel
      const [habitsResult, maxDateResult, lastCompletionResult, completionsResult] = await Promise.all([
        db.query('SELECT * FROM habits WHERE archived = 0 AND user_id = $1 ORDER BY sort_order ASC, created_at DESC', [req.user.id]),
        db.query('SELECT MAX(date) as max_date FROM completions WHERE user_id = $1', [req.user.id]),
        db.query('SELECT habit_id, MAX(date) as last_date FROM completions WHERE user_id = $1 GROUP BY habit_id', [req.user.id]),
        db.query('SELECT habit_id, status FROM completions WHERE date = $1 AND user_id = $2', [targetDate, req.user.id]),
      ]);

      const maxDateStr = maxDateResult.rows[0]?.max_date;
      const lastCompletionMap = new Map(lastCompletionResult.rows.map((r: any) => [r.habit_id, r.last_date]));
      const completionsMap = new Map(completionsResult.rows.map((c: any) => [c.habit_id, c.status || 'completed']));

      let thresholdDateStr: string | null = null;
      if (maxDateStr) {
        const d = new Date(maxDateStr);
        d.setDate(d.getDate() - 30);
        thresholdDateStr = d.toISOString().split('T')[0];
      }

      // Habits untouched for 30+ days (relative to the latest activity) are
      // "inactive". By default they're hidden; ?include_inactive=1 returns them
      // flagged so clients can offer them instead of losing them silently.
      const includeInactive = req.query.include_inactive === '1';
      const isActive = (h: any) => {
        if (!thresholdDateStr) return true;
        const lastDate = lastCompletionMap.get(h.id);
        if (!lastDate) return true;
        return lastDate >= thresholdDateStr;
      };
      const habits = habitsResult.rows
        .filter((h: any) => includeInactive || isActive(h))
        .map((h: any) => ({
          ...h,
          completed: completionsMap.get(h.id) === 'completed',
          status: completionsMap.get(h.id) || null,
          ...(includeInactive ? { inactive: !isActive(h) } : {}),
        }));

      res.json(habits);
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
      `UPDATE habits SET archived = 0, archived_at = NULL WHERE id = $1 AND user_id = $2`,
      [id, req.user.id]
    );
    res.json({ success: true });
  });

  app.post('/api/habits', requireAuth, async (req: any, res) => {
    const title = typeof req.body.title === 'string' ? req.body.title.trim() : '';
    const frequency = normalizeFrequency(req.body.frequency);
    if (!title) return res.status(400).json({ error: 'Title is required' });
    if (title.length > 100) return res.status(400).json({ error: 'Title must be 100 characters or less' });

    try {
      // New habits go to the top of the list.
      const minResult = await db.query('SELECT MIN(sort_order) as min_order FROM habits WHERE user_id = $1', [req.user.id]);
      const sortOrder = Number(minResult.rows[0]?.min_order ?? 0) - 1;
      const result = await db.query(
        'INSERT INTO habits (user_id, title, frequency, sort_order) VALUES ($1, $2, $3, $4) RETURNING id',
        [req.user.id, title, frequency, sortOrder]
      );

      const newId = result.lastInsertRowid || result.rows[0]?.id;
      res.json({ id: newId, title, frequency, completed: false });
    } catch (error) {
      console.error('Database error during habit creation:', error);
      res.status(500).json({ error: 'Internal server error' });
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

    await db.query(
      'UPDATE habits SET title = $1, frequency = COALESCE($2, frequency) WHERE id = $3 AND user_id = $4',
      [title, frequency, id, req.user.id]
    );
    res.json({ success: true });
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

  app.post('/api/habits/:id/toggle', requireAuth, async (req: any, res) => {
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
      if (existing.status === 'completed') {
        await db.query('DELETE FROM completions WHERE id = $1 AND user_id = $2', [existing.id, req.user.id]);
        return res.json({ completed: false, status: null });
      } else {
        await db.query(
          'UPDATE completions SET status = $1 WHERE id = $2 AND user_id = $3',
          ['completed', existing.id, req.user.id]
        );
        return res.json({ completed: true, status: 'completed' });
      }
    }

    await db.query(
      'INSERT INTO completions (habit_id, user_id, date, status) VALUES ($1, $2, $3, $4)',
      [id, req.user.id, targetDate, 'completed']
    );
    res.json({ completed: true, status: 'completed' });
  });

  app.get('/api/stats', requireAuth, async (req: any, res) => {
    // Run all independent queries in parallel
    const [heatmapResult, habitsResult, lastCompletionResult, aggregatesResult, habitsPerMonthResult, weeklyResult] = await Promise.all([
      // Per-day completed count (heatmap data)
      db.query(
        `SELECT date,
           CAST(SUM(CASE WHEN status = 'completed' THEN 1 ELSE 0 END) AS INTEGER) as count,
           CAST(COUNT(*) AS INTEGER) as total
         FROM completions WHERE user_id = $1 GROUP BY date`,
        [req.user.id]
      ),
      // Non-archived habits (for current-month fallback denominator)
      db.query(
        'SELECT id, created_at FROM habits WHERE user_id = $1 AND archived = 0',
        [req.user.id]
      ),
      // Last completion date per habit (for active habit detection)
      db.query(
        'SELECT habit_id, MAX(date) as last_date FROM completions WHERE user_id = $1 GROUP BY habit_id',
        [req.user.id]
      ),
      // Aggregate stats in one query instead of three
      db.query(
        `SELECT
           MAX(date) as max_date,
           CAST(SUM(CASE WHEN status = 'completed' THEN 1 ELSE 0 END) AS INTEGER) as total_completed,
           CAST(COUNT(*) AS INTEGER) as total_records
         FROM completions WHERE user_id = $1`,
        [req.user.id]
      ),
      // Distinct habits tracked per calendar month — used as the denominator.
      // This is the ground truth: if 7 habits appeared in March, the denominator
      // for every March day is 7, regardless of what's archived or created when.
      db.query(
        `SELECT SUBSTR(date, 1, 7) as month, COUNT(DISTINCT habit_id) as count
         FROM completions WHERE user_id = $1 GROUP BY SUBSTR(date, 1, 7)`,
        [req.user.id]
      ),
      db.query(WEEKLY_HABITS_PER_MONTH_SQL, [req.user.id]),
    ]);

    const agg = aggregatesResult.rows[0] || {};
    const maxDateStr: string | null = agg.max_date || null;
    const totalCompleted = parseInt(agg.total_completed || '0');
    const totalRecords = parseInt(agg.total_records || '0');
    const lastCompletionMap = new Map(lastCompletionResult.rows.map((r: any) => [r.habit_id, r.last_date]));

    let thresholdDateStr: string | null = null;
    if (maxDateStr) {
      const d = new Date(maxDateStr);
      d.setDate(d.getDate() - 30);
      thresholdDateStr = d.toISOString().split('T')[0];
    }

    const activeHabitsCount = habitsResult.rows.filter((h: any) => {
      if (h.archived) return false;
      if (!thresholdDateStr) return true;
      const lastDate = lastCompletionMap.get(h.id);
      if (!lastDate) return true;
      return lastDate >= thresholdDateStr;
    }).length;

    // Fix heatmap denominator: total for a day = habits that existed on that date.
    // The completions table only records habits you explicitly touched, so using
    // COUNT(*) from completions gives total=completed on days you only marked some
    // habits, making every day look like 100%.
    // Build month → distinct-habit-count map from actual completions data.
    // Ground truth: if 7 habits appeared in March completions, denominator = 7
    // for every March day. Never falls back to the habits table count.
    const monthCountMap = new Map<string, number>(
      habitsPerMonthResult.rows.map((r: any) => [String(r.month), Number(r.count)])
    );

    // Fallback for months with zero completions (e.g. brand-new user)
    const activeHabitCount = habitsResult.rows.length || 1;

    // month → frequencies of weekly-scheduled habits tracked that month
    const weeklyByMonth = new Map<string, string[]>();
    for (const r of weeklyResult.rows) {
      const m = String(r.month);
      weeklyByMonth.set(m, [...(weeklyByMonth.get(m) ?? []), String(r.frequency)]);
    }

    const heatmapWithTotal = heatmapResult.rows.map((row: any) => {
      const date = String(row.date);
      const month = date.slice(0, 7);
      const count = Number(row.count);
      // Same month rule as before, minus weekly habits not scheduled on this weekday.
      const notDue = (weeklyByMonth.get(month) ?? []).filter(f => !isDueOn(f, date)).length;
      const total = Math.max((monthCountMap.get(month) || activeHabitCount) - notDue, count, 1);
      return { date: row.date, count, total };
    });

    const completionRate = totalRecords > 0 ? Math.round((totalCompleted / totalRecords) * 100) : 0;

    // Calculate current streak (only days with at least one completed habit)
    const datesWithCompletions = heatmapResult.rows
      .filter((r: any) => parseInt(r.count) > 0)
      .map((r: any) => r.date).sort().reverse();
    let currentStreak = 0;

    const now = new Date();
    const todayDateStr = now.toISOString().split('T')[0];
    const yesterday = new Date(now);
    yesterday.setDate(yesterday.getDate() - 1);
    const yesterdayDateStr = yesterday.toISOString().split('T')[0];

    let checkDate = new Date(now);
    let checkDateStr = todayDateStr;

    if (!datesWithCompletions.includes(todayDateStr) && datesWithCompletions.includes(yesterdayDateStr)) {
      checkDate = new Date(yesterday);
      checkDateStr = yesterdayDateStr;
    }

    while (datesWithCompletions.includes(checkDateStr)) {
      currentStreak++;
      checkDate.setDate(checkDate.getDate() - 1);
      checkDateStr = checkDate.toISOString().split('T')[0];
    }

    res.json({
      heatmap: heatmapWithTotal,
      totalHabits: activeHabitsCount,
      activeHabitsPerMonth: [],
      completionRate,
      currentStreak
    });
  });

  app.post('/api/reset', requireAuth, async (req: any, res) => {
    await db.query('DELETE FROM completions WHERE user_id = $1', [req.user.id]);
    await db.query('DELETE FROM habits WHERE user_id = $1', [req.user.id]);
    res.json({ success: true });
  });

  app.get('/api/export', requireAuth, async (req: any, res) => {
    try {
      const result = await db.query(
        `SELECT h.title, c.date, c.status
         FROM completions c
         JOIN habits h ON c.habit_id = h.id
         WHERE c.user_id = $1
         ORDER BY c.date DESC, h.title ASC`,
        [req.user.id]
      );

      const today = new Date().toISOString().slice(0, 10);
      const lines = ['Habit Title,Date,Status'];
      for (const row of result.rows) {
        const title = String(row.title).replace(/"/g, '""');
        lines.push(`"${title}",${row.date},${row.status}`);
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
      const month = date.slice(0, 7);
      const [dayResult, monthCountResult, weeklyResult] = await Promise.all([
        // Only habits actually logged on this date
        db.query(
          `SELECT h.title, c.status
           FROM completions c JOIN habits h ON c.habit_id = h.id
           WHERE c.date = $1 AND c.user_id = $2
           ORDER BY c.status DESC, h.title ASC`,
          [date, req.user.id]
        ),
        // How many distinct habits were tracked in this calendar month
        db.query(
          `SELECT COUNT(DISTINCT habit_id) as count FROM completions
           WHERE user_id = $1 AND SUBSTR(date, 1, 7) = $2`,
          [req.user.id, month]
        ),
        db.query(WEEKLY_HABITS_PER_MONTH_SQL, [req.user.id]),
      ]);
      const monthTotal = Number(monthCountResult.rows[0]?.count || 0);
      const notDue = weeklyResult.rows.filter((r: any) => String(r.month) === month && !isDueOn(r.frequency, date)).length;
      const done = dayResult.rows.filter((r: any) => r.status === 'completed').length;
      res.json({
        completions: dayResult.rows,
        monthTotal,
        // Denominator for this specific day (excludes habits not scheduled that weekday).
        dayTotal: Math.max(monthTotal - notDue, done),
      });
    } catch (err) {
      console.error('GET /api/completions/:date error:', err);
      res.status(500).json({ error: 'Failed to fetch completions' });
    }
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
