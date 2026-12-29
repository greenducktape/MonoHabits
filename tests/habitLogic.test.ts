import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  summarizeDays, lifetimes, outcome, inactiveHabitIds, statusForValue, isScheduled, goalOf,
  type HabitRow, type RecordRow,
} from '../src/habitLogic.ts';

const day = (d: string) => d;

test('regression: Today 2/3 must match the week view (archived/other-day habits no longer inflate totals)', () => {
  // 3 current habits + 1 archived earlier in the month (tracked on Dec 1 only)
  const habits: HabitRow[] = [
    { id: 1, created_at: '2026-11-01' },
    { id: 2, created_at: '2026-11-01' },
    { id: 3, created_at: '2026-11-01' },
    { id: 4, created_at: '2026-11-01', archived: 1, archived_at: '2026-12-02' },
  ];
  const records: RecordRow[] = [
    { habit_id: 4, date: '2026-12-01', status: 'completed' },
    { habit_id: 1, date: '2026-12-10', status: 'completed' },
    { habit_id: 2, date: '2026-12-10', status: 'completed' },
  ];
  const dec10 = summarizeDays(habits, records).find(d => d.date === '2026-12-10')!;
  assert.deepEqual(dec10, { date: '2026-12-10', count: 2, total: 3 });
});

test('skipped habits do not count against the day', () => {
  const habits: HabitRow[] = [{ id: 1, created_at: '2026-01-01' }, { id: 2, created_at: '2026-01-01' }];
  const records: RecordRow[] = [
    { habit_id: 1, date: '2026-12-10', status: 'completed' },
    { habit_id: 2, date: '2026-12-10', status: 'skipped' },
  ];
  assert.deepEqual(summarizeDays(habits, records)[0], { date: '2026-12-10', count: 1, total: 1 });
});

test('weekly habits count only on their weekdays (unless logged anyway)', () => {
  // 2026-12-07 is a Monday, 2026-12-08 a Tuesday
  const habits: HabitRow[] = [{ id: 1, created_at: '2026-01-01' }, { id: 2, created_at: '2026-01-01', frequency: 'weekly:1,3,5' }];
  const records: RecordRow[] = [
    { habit_id: 1, date: '2026-12-07', status: 'completed' },
    { habit_id: 1, date: '2026-12-08', status: 'completed' },
  ];
  const [mon, tue] = summarizeDays(habits, records);
  assert.deepEqual(mon, { date: '2026-12-07', count: 1, total: 2 }); // gym due, not done
  assert.deepEqual(tue, { date: '2026-12-08', count: 1, total: 1 }); // gym off
  // gym done on a Tuesday anyway → counts as a bonus completion
  const bonus = summarizeDays(habits, [...records, { habit_id: 2, date: '2026-12-08', status: 'completed' }]);
  assert.deepEqual(bonus[1], { date: '2026-12-08', count: 2, total: 2 });
});

test('habits do not count before they existed', () => {
  const habits: HabitRow[] = [{ id: 1, created_at: '2026-01-01' }, { id: 2, created_at: '2026-12-20' }];
  const records: RecordRow[] = [{ habit_id: 1, date: '2026-12-10', status: 'completed' }];
  assert.deepEqual(summarizeDays(habits, records)[0], { date: '2026-12-10', count: 1, total: 1 });
});

test('logging a past day for a new habit moves its start back', () => {
  const habits: HabitRow[] = [{ id: 1, created_at: '2026-12-20' }];
  const lt = lifetimes(habits, [{ habit_id: 1, date: '2026-12-10', status: 'completed' }]);
  assert.equal(lt.get(1)!.start, '2026-12-10');
});

test('avoid habits are done unless a slip is recorded', () => {
  const habits: HabitRow[] = [{ id: 1, created_at: '2026-01-01' }, { id: 2, created_at: '2026-01-01', kind: 'avoid' }];
  const clean = summarizeDays(habits, [{ habit_id: 1, date: '2026-12-10', status: 'completed' }]);
  assert.deepEqual(clean[0], { date: '2026-12-10', count: 2, total: 2 });
  const slipped = summarizeDays(habits, [
    { habit_id: 1, date: '2026-12-10', status: 'completed' },
    { habit_id: 2, date: '2026-12-10', status: 'slipped', value: 1 },
  ]);
  assert.deepEqual(slipped[0], { date: '2026-12-10', count: 1, total: 2 });
});

test('numeric goals: default goal 1 (one page counts), custom goals respected', () => {
  assert.equal(goalOf({}), 1);
  assert.equal(goalOf({ kind: 'avoid' }), 0);
  assert.equal(statusForValue({}, 1), 'completed');
  assert.equal(statusForValue({ goal: 20 }, 12), 'partial');
  assert.equal(statusForValue({ goal: 20 }, 20), 'completed');
  assert.equal(statusForValue({}, 0), null);
  assert.equal(statusForValue({ kind: 'avoid', goal: 2 }, 2), 'completed'); // within limit
  assert.equal(statusForValue({ kind: 'avoid', goal: 2 }, 3), 'slipped');
  assert.equal(statusForValue({ kind: 'avoid' }, 1), 'slipped');
});

test('partial progress is not done', () => {
  const h: HabitRow = { id: 1, created_at: '2026-01-01', goal: 20 };
  const lt = lifetimes([h], []);
  assert.equal(outcome(h, { habit_id: 1, date: '2026-12-10', status: 'partial', value: 5 }, '2026-12-10', lt.get(1)), 'missed');
});

test('archived habits stop counting after they were archived', () => {
  const habits: HabitRow[] = [{ id: 1, created_at: '2026-01-01' }, { id: 2, created_at: '2026-01-01', archived: 1, archived_at: '2026-12-05' }];
  const recs: RecordRow[] = [
    { habit_id: 2, date: '2026-12-04', status: 'completed' },
    { habit_id: 1, date: '2026-12-04', status: 'completed' },
    { habit_id: 1, date: '2026-12-10', status: 'completed' },
  ];
  const days = summarizeDays(habits, recs);
  assert.deepEqual(days.find(d => d.date === '2026-12-04'), { date: '2026-12-04', count: 2, total: 2 });
  assert.deepEqual(days.find(d => d.date === '2026-12-10'), { date: '2026-12-10', count: 1, total: 1 });
});

test('inactive = no activity for 30 days before latest activity; avoid habits never', () => {
  const habits: HabitRow[] = [
    { id: 1, created_at: '2026-01-01' },
    { id: 2, created_at: '2026-01-01' },
    { id: 3, created_at: '2026-01-01', kind: 'avoid' },
    { id: 4, created_at: '2026-01-01', revived_at: '2026-12-20' },
    { id: 5, created_at: '2026-12-25' },
  ];
  const recs: RecordRow[] = [
    { habit_id: 1, date: '2026-12-28', status: 'completed' },
    { habit_id: 2, date: '2026-10-01', status: 'completed' },
  ];
  assert.deepEqual(inactiveHabitIds(habits, recs), [2]);
});

test('Postgres Date objects and SQLite strings both work for created_at', () => {
  const lt = lifetimes([{ id: 1, created_at: new Date('2026-03-04T10:00:00Z') }, { id: 2, created_at: '2026-03-05 08:00:00' }], []);
  assert.equal(lt.get(1)!.start, '2026-03-04');
  assert.equal(lt.get(2)!.start, '2026-03-05');
});

test('isScheduled', () => {
  assert.equal(isScheduled('daily', day('2026-12-08')), true);
  assert.equal(isScheduled('weekly:1,3,5', '2026-12-08'), false); // Tue
  assert.equal(isScheduled('weekly:7', '2026-12-13'), true); // Sun
});
