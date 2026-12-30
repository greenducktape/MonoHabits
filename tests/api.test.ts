// End-to-end API test on a throwaway SQLite database.
// Main guarantee: Today, the heatmap and day detail always report the same numbers.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import type { Server } from 'node:http';

let server: Server;
let base = '';
let token = '';

const call = async (method: string, p: string, body?: unknown, auth = true) => {
  const res = await fetch(base + p, {
    method,
    headers: { 'Content-Type': 'application/json', ...(auth && token ? { Authorization: `Bearer ${token}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  return { status: res.status, body: text ? JSON.parse(text) : null };
};

const todayCounts = async (date: string) => {
  const { body } = await call('GET', `/api/habits?date=${date}`);
  const counted = body.filter((h: any) => h.outcome === 'done' || h.outcome === 'missed');
  return { count: counted.filter((h: any) => h.outcome === 'done').length, total: counted.length };
};

const assertConsistent = async (date: string, expected: { count: number; total: number }) => {
  const t = await todayCounts(date);
  const stats = (await call('GET', '/api/stats')).body;
  const hm = stats.heatmap.find((d: any) => d.date === date);
  const detail = (await call('GET', `/api/completions/${date}`)).body;
  assert.deepEqual(t, expected, `Today ${date}`);
  assert.deepEqual({ count: hm?.count, total: hm?.total }, expected, `heatmap ${date}`);
  assert.deepEqual({ count: detail.done, total: detail.dayTotal }, expected, `day detail ${date}`);
};

before(async () => {
  process.chdir(mkdtempSync(path.join(tmpdir(), 'monohabits-test-')));
  delete process.env.POSTGRES_URL;
  const { createApp } = await import('../src/app.ts');
  const app = await createApp();
  await new Promise<void>(r => { server = app.listen(0, () => r()); });
  const addr = server.address();
  base = `http://127.0.0.1:${typeof addr === 'object' && addr ? addr.port : 0}`;
  const reg = await call('POST', '/api/auth/register', { email: 'qa@example.com', password: 'password123', client: 'ios' }, false);
  token = reg.body.token;
});

after(() => server?.close());

const ids: Record<string, number> = {};
// Dates: 2026-12-07 Monday … 2026-12-13 Sunday
const MON = '2026-12-07', TUE = '2026-12-08', WED = '2026-12-09';

test('create habits of every type', async () => {
  for (const [key, body] of Object.entries({
    read: { title: 'Read', goal: 20, unit: 'pages' },
    water: { title: 'Water' },
    gym: { title: 'Gym', frequency: 'weekly:1,3,5' },
    smoke: { title: 'Smoking', kind: 'avoid' },
    fastfood: { title: 'Fast food', kind: 'avoid', goal: 1, unit: 'times' },
  })) {
    const r = await call('POST', '/api/habits', body);
    assert.equal(r.status, 200, JSON.stringify(r.body));
    ids[key] = Number(r.body.id);
  }
  const created = (await call('GET', `/api/habits`)).body;
  assert.equal(created.length, 5);
  assert.equal(created.find((h: any) => h.title === 'Read').goal, 20);
  assert.equal(created.find((h: any) => h.title === 'Smoking').kind, 'avoid');
  assert.equal(created.find((h: any) => h.title === 'Fast food').goal, 1);
});

test('Monday: numeric partial, check, gym due, clean avoid, fast food within limit', async () => {
  // Habits are "created today"; logging on a past day moves each one's start back.
  await call('POST', `/api/habits/${ids.read}/value`, { date: MON, value: 12 });   // partial → missed
  await call('POST', `/api/habits/${ids.water}/toggle`, { date: MON });            // done
  await call('POST', `/api/habits/${ids.gym}/toggle`, { date: MON });              // done
  await call('POST', `/api/habits/${ids.smoke}/value`, { date: MON, value: 0 });   // clean (no record)
  await call('POST', `/api/habits/${ids.fastfood}/value`, { date: MON, value: 1 }); // within limit → done
  const read = (await call('GET', `/api/habits?date=${MON}`)).body.find((h: any) => h.id === ids.read);
  assert.equal(read.value, 12);
  assert.equal(read.status, 'partial');
  // read missed; water, gym, fastfood done; smoking has no record and started later → not counted yet
  await assertConsistent(MON, { count: 3, total: 4 });
});

test('Tuesday: gym not scheduled, smoking slipped, one skipped', async () => {
  await call('POST', `/api/habits/${ids.read}/value`, { date: TUE, value: 25 });  // done
  await call('POST', `/api/habits/${ids.smoke}/toggle`, { date: TUE });          // slipped
  await call('POST', `/api/habits/${ids.water}/skip`, { date: TUE });            // skipped
  // read done, smoking missed, fast food clean(done), water skipped, gym off
  await assertConsistent(TUE, { count: 2, total: 3 });
  const smoke = (await call('GET', `/api/habits?date=${TUE}`)).body.find((h: any) => h.id === ids.smoke);
  assert.equal(smoke.status, 'slipped');
  assert.equal(smoke.completed, false);
});

test('toggling twice undoes; numeric value 0 clears', async () => {
  await call('POST', `/api/habits/${ids.water}/toggle`, { date: WED });
  await call('POST', `/api/habits/${ids.water}/toggle`, { date: WED });
  await call('POST', `/api/habits/${ids.read}/value`, { date: WED, value: 3 });
  await call('POST', `/api/habits/${ids.read}/value`, { date: WED, value: 0 });
  const stats = (await call('GET', '/api/stats')).body;
  assert.equal(stats.heatmap.find((d: any) => d.date === WED), undefined, 'no records left on Wednesday');
});

test('changing a goal re-evaluates logged values', async () => {
  // Monday: read 12 pages with goal 20 = partial. Goal 10 → done.
  await call('PUT', `/api/habits/${ids.read}`, { title: 'Read', goal: 10 });
  await assertConsistent(MON, { count: 4, total: 4 });
  await call('PUT', `/api/habits/${ids.read}`, { title: 'Read', goal: 20 });
  await assertConsistent(MON, { count: 3, total: 4 });
});

test('renaming without goal/kind keeps them', async () => {
  await call('PUT', `/api/habits/${ids.fastfood}`, { title: 'Fast food 🍔' });
  const ff = (await call('GET', '/api/habits')).body.find((h: any) => h.id === ids.fastfood);
  assert.equal(ff.kind, 'avoid');
  assert.equal(ff.goal, 1);
  assert.equal(ff.unit, 'times');
});

test('archived habits leave Today, stay in history, and come back on restore', async () => {
  await call('DELETE', `/api/habits/${ids.gym}`);
  const today = (await call('GET', '/api/habits')).body;
  assert.equal(today.find((h: any) => h.id === ids.gym), undefined);
  const archived = (await call('GET', '/api/habits/archived')).body;
  assert.ok(archived.find((h: any) => Number(h.id) === ids.gym));
  // Monday still counts gym (it existed and was done)
  await assertConsistent(MON, { count: 3, total: 4 });
  await call('POST', `/api/habits/${ids.gym}/restore`);
  assert.ok((await call('GET', '/api/habits')).body.find((h: any) => h.id === ids.gym));
});

test('habits quiet for 30+ days are archived automatically; avoid habits never', async () => {
  const old = await call('POST', '/api/habits', { title: 'Old habit' });
  // "Old habit" was created today (no records) → not quiet. Water gets recent activity.
  await call('POST', `/api/import`, { data: [{ title: 'Water', date: '2026-12-12', status: 'completed' }] });
  // Importing a brand-new title backdates its creation to its oldest record → quiet.
  await call('POST', `/api/import`, { data: [{ title: 'Ancient habit', date: '2026-08-01', status: 'completed' }] });
  const list = (await call('GET', '/api/habits')).body.map((h: any) => h.title);
  assert.ok(!list.includes('Ancient habit'), 'auto-archived');
  assert.ok(list.includes('Old habit'), 'recently created → kept');
  assert.ok(list.includes('Smoking'), 'avoid habit kept');
  const archived = (await call('GET', '/api/habits/archived')).body.map((h: any) => h.title);
  assert.ok(archived.includes('Ancient habit'));
  // restoring revives it (not re-archived on the next load)
  const ancient = (await call('GET', '/api/habits/archived')).body.find((h: any) => h.title === 'Ancient habit');
  await call('POST', `/api/habits/${ancient.id}/restore`);
  assert.ok((await call('GET', '/api/habits')).body.find((h: any) => h.title === 'Ancient habit'));
  assert.ok(old.body.id);
});

test('validation: bad values and foreign habits are rejected', async () => {
  assert.equal((await call('POST', `/api/habits/${ids.read}/value`, { date: MON, value: -3 })).status, 400);
  assert.equal((await call('POST', `/api/habits/${ids.read}/value`, { date: MON, value: 'abc' })).status, 400);
  assert.equal((await call('POST', `/api/habits/999999/toggle`, { date: MON })).status, 404);
  assert.equal((await call('POST', '/api/habits', { title: '' })).status, 400);
});

test('export includes values', async () => {
  const res = await fetch(base + '/api/export', { headers: { Authorization: `Bearer ${token}` } });
  const csv = await res.text();
  assert.match(csv.split('\n')[0], /Habit Title,Date,Status,Value/);
  assert.ok(csv.includes(`"Read",${TUE},completed,25`));
});

test('per-habit history returns that habit only, and only your own', async () => {
  const h = (await call('GET', `/api/habits/${ids.read}/history`)).body;
  assert.ok(Array.isArray(h) && h.length >= 2);
  assert.deepEqual(h.find((x: any) => x.date === TUE), { date: TUE, status: 'completed', value: 25, variant: null });
  const other = await call('POST', '/api/auth/register', { email: 'other@example.com', password: 'password123' }, false);
  const saved = token; token = other.body.token;
  assert.equal((await call('GET', `/api/habits/${ids.read}/history`)).status, 404, "can't read someone else's habit");
  token = saved;
});

test('a deleted account cannot use its old token', async () => {
  const r = await call('POST', '/api/auth/register', { email: 'gone@example.com', password: 'password123' }, false);
  const saved = token; token = r.body.token;
  assert.equal((await call('GET', '/api/habits')).status, 200);
  assert.equal((await call('DELETE', '/api/auth/account', { password: 'password123' })).status, 200);
  assert.equal((await call('GET', '/api/habits')).status, 401);
  token = saved;
});

// Weekly goals, variants, friends' week and punches — on a fresh account so the
// consistency checks above are untouched. Week: 2026-12-14 Mon … 2026-12-20 Sun.
test('weekly goals: 3× sport per week, fast food max 1× per week', async () => {
  const saved = token;
  token = (await call('POST', '/api/auth/register', { email: 'weekly@example.com', password: 'password123' }, false)).body.token;
  const sport = (await call('POST', '/api/habits', { title: 'Sport', period: 'week', goal: 3, options: ['Running', 'Gym', 'Other', 'Gym'] })).body;
  const food = (await call('POST', '/api/habits', { title: 'Fast food', kind: 'avoid', period: 'week', goal: 1, frequency: 'weekly:7' })).body;
  const daily = (await call('POST', '/api/habits', { title: 'Water' })).body;
  assert.deepEqual(sport.options, ['Running', 'Gym', 'Other'], 'options de-duplicated');

  // Monday: sport (Gym) + water. Sport counts as a bonus, fast food does not count yet.
  await call('POST', `/api/habits/${sport.id}/toggle`, { date: '2026-12-14', variant: 'Gym' });
  await call('POST', `/api/habits/${daily.id}/toggle`, { date: '2026-12-14' });
  await call('POST', `/api/habits/${food.id}/toggle`, { date: '2026-12-14' });
  let mon = (await call('GET', '/api/habits?date=2026-12-14')).body;
  const s1 = mon.find((h: any) => h.id === sport.id), f1 = mon.find((h: any) => h.id === food.id);
  assert.equal(s1.outcome, 'done'); assert.equal(s1.variant, 'Gym'); assert.equal(s1.week_amount, 1); assert.equal(s1.week_done, false);
  assert.equal(f1.outcome, 'off', 'a slip mid-week is not a missed day');
  assert.equal(f1.week_amount, 1); assert.equal(f1.week_done, true, '1 ≤ max 1');
  await assertConsistent('2026-12-14', { count: 2, total: 2 });

  // Tuesday: no sport → not a miss. Wednesday: running. Tapping a different variant switches it.
  await call('POST', `/api/habits/${daily.id}/toggle`, { date: '2026-12-15' });
  await call('POST', `/api/habits/${sport.id}/toggle`, { date: '2026-12-16', variant: 'Running' });
  const sw = (await call('POST', `/api/habits/${sport.id}/toggle`, { date: '2026-12-16', variant: 'Other' })).body;
  assert.equal(sw.status, 'completed'); assert.equal(sw.variant, 'Other');
  await assertConsistent('2026-12-15', { count: 1, total: 1 });

  // Sunday judges the week: sport 2/3 → missed; fast food twice → missed.
  await call('POST', `/api/habits/${food.id}/toggle`, { date: '2026-12-18' });
  await call('POST', `/api/habits/${daily.id}/toggle`, { date: '2026-12-20' });
  let sun = (await call('GET', '/api/habits?date=2026-12-20')).body;
  assert.equal(sun.find((h: any) => h.id === sport.id).outcome, 'missed');
  assert.equal(sun.find((h: any) => h.id === food.id).outcome, 'missed');
  await assertConsistent('2026-12-20', { count: 1, total: 3 });

  // Third sport day on Saturday and fast food undone on Friday → both weeks good.
  await call('POST', `/api/habits/${sport.id}/toggle`, { date: '2026-12-19', variant: 'Running' });
  await call('POST', `/api/habits/${food.id}/toggle`, { date: '2026-12-18' });
  sun = (await call('GET', '/api/habits?date=2026-12-20')).body;
  assert.equal(sun.find((h: any) => h.id === sport.id).outcome, 'done');
  assert.equal(sun.find((h: any) => h.id === food.id).outcome, 'done');
  await assertConsistent('2026-12-20', { count: 3, total: 3 });

  const hist = (await call('GET', `/api/habits/${sport.id}/history`)).body;
  assert.deepEqual(hist.map((x: any) => x.variant), ['Gym', 'Other', 'Running']);
  ids.weeklySport = sport.id;
  (globalThis as any).weeklyToken = token;
  token = saved;
});

test('friends see each other\'s week; punches need 50 % of your own day', async () => {
  const saved = token;
  const weeklyToken = (globalThis as any).weeklyToken as string;
  // weekly@ invites the main test user.
  token = weeklyToken;
  const invite = (await call('POST', '/api/friends/invite')).body.token;
  token = saved;
  const accepted = (await call('POST', '/api/friends/accept', { token: invite })).body;
  const friendId = accepted.friend.id;

  const detail = (await call('GET', `/api/friends/${friendId}?date=2026-12-20`)).body;
  assert.equal(detail.week.days.length, 7);
  assert.equal(detail.week.days[6], '2026-12-20');
  const sportRow = detail.week.habits.find((h: any) => h.title === 'Sport');
  assert.deepEqual(sportRow.days, ['done', 'off', 'done', 'off', 'off', 'done', 'done']);

  // Main user on a day with nothing done → punch refused.
  const DAY = '2026-12-21';
  let r = await call('POST', `/api/friends/${friendId}/punch`, { message: 'couch', date: DAY });
  assert.equal(r.status, 403); assert.equal(r.body.code, 'not_earned');
  assert.equal((await call('POST', `/api/friends/${friendId}/punch`, { message: 'nope', date: DAY })).status, 400);

  // Do every daily habit that day → allowed once, then cooldown.
  const today = (await call('GET', `/api/habits?date=${DAY}`)).body.filter((h: any) => h.outcome === 'missed');
  for (const h of today) {
    if (h.unit || h.goal > 1) await call('POST', `/api/habits/${h.id}/value`, { date: DAY, value: h.goal });
    else await call('POST', `/api/habits/${h.id}/toggle`, { date: DAY });
  }
  r = await call('POST', `/api/friends/${friendId}/punch`, { message: 'couch', date: DAY });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  r = await call('POST', `/api/friends/${friendId}/punch`, { message: 'legend', date: DAY });
  assert.equal(r.status, 429); assert.equal(r.body.code, 'cooldown');

  // The friend sees it once in the app.
  token = weeklyToken;
  const inbox = (await call('GET', '/api/punches')).body;
  assert.equal(inbox.length, 1); assert.equal(inbox[0].message, 'couch'); assert.match(inbox[0].text, /👊/);
  assert.equal((await call('GET', '/api/punches')).body.length, 0, 'marked seen');
  assert.equal((await call('POST', '/api/devices', { token: 'not-hex' })).status, 400);
  assert.equal((await call('POST', '/api/devices', { token: 'ab'.repeat(32), env: 'development', lang: 'de' })).status, 200);
  token = saved;
});

test('report & block ends the friendship and stops re-friending', async () => {
  const saved = token;
  const weeklyToken = (globalThis as any).weeklyToken as string;
  token = weeklyToken;
  const invite = (await call('POST', '/api/friends/invite')).body.token;
  token = saved;
  const friendId = (await call('GET', '/api/friends')).body.find((f: any) => f.name === 'weekly').id;
  assert.equal((await call('POST', `/api/friends/${friendId}/block`, { report: true, reason: 'rude habit names' })).status, 200);
  assert.equal((await call('GET', '/api/friends')).body.length, 0);
  assert.equal((await call('POST', '/api/friends/accept', { token: invite })).status, 403, 'blocked users cannot re-friend');
  assert.equal((await call('POST', `/api/friends/${friendId}/punch`, { message: 'couch', date: '2026-12-21' })).status, 404);
});

test('login attempts are rate limited (shared store)', async () => {
  let last = 0;
  for (let i = 0; i < 12; i++) {
    last = (await call('POST', '/api/auth/login', { email: 'nobody@example.com', password: 'wrong-password' }, false)).status;
  }
  assert.equal(last, 429);
});
